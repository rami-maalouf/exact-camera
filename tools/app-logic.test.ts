import { afterEach, expect, test } from 'bun:test';
import { answer, grants, overlay } from '../app';
import type { Args, NativeModule, Result, Source, Write } from '../app.contract.d.ts';
import { demoCamera, type Command, type Send } from '../demo';

let calls: Command[] = [];
let fake = demoCamera();
let intercept: Send = command => fake(command);
const native: NativeModule = {
  available: true,
  call: () => ({ installed: true, agent: false }),
  watch: () => {},
  later: async request => {
    const command = request as Command;
    calls.push(command);
    return intercept(command);
  },
};

const ask = async <S extends Source>(source: S, args: Args<S>): Promise<Result<S>> =>
  answer(source, args, undefined as never, undefined as never, native);
const read = () => ask('loadCamera', []);
const connect = () => ask('connectCamera', [false, false]);
const ops = () => calls.map(c => c.op);

async function open() {
  expect(await connect()).toEqual({ error: '' });
  const cam = await read();
  expect(cam.session).not.toBe('');
  return cam.session;
}

afterEach(async () => {
  intercept = command => fake(command);
  const { session } = await read();
  if (session) await ask('disconnectCamera', [session]);
  fake = demoCamera();
  calls = [];
});

test('no network grants, implicit connections or hardware in demo', async () => {
  expect(grants).toBe('');
  expect((await read()).session).toBe('');
  expect(await ask('connectCamera', [true, false])).toEqual({ error: '' });
  const cam = await read();
  expect(cam.demo).toBe(true);
  await ask('adjust', [cam.session, 'aperture', '+']);
  await ask('disconnectCamera', [cam.session]);
  expect(ops()).toEqual([]);
});

test('one discovery per session and one bulk read per refresh', async () => {
  await open();
  const cam = await read();
  expect(ops()).toEqual(['list', 'connect', 'priority', 'snapshot', 'snapshot']);
  expect(cam.exposure.map(s => s.label)).toEqual(['A', 'f/5.6', '1/60', '100', '0.0 EV']);
  expect(cam.video.map(s => s.label)).toEqual(['Auto', 'AF-C', '30p', 'Standard']);
  expect(cam.card).toBe('1h left');
});

test('macOS USB needs an explicit second attempt and selects its helper only at discovery', async () => {
  const both = { ...native, call: () => ({ installed: true, appleUSB: true, agent: false }) };
  const attempt = (apple: boolean) => answer('connectCamera', [false, apple], undefined as never, undefined as never, both);
  intercept = async cmd => cmd.op === 'list' && !cmd.driver ? { success: true, cameras: [] } : fake(cmd);
  expect((await attempt(false)).error).toContain('No camera found');
  expect(ops()).toEqual(['list']);
  expect((await attempt(true)).error).toBe('');
  const { session } = await read();
  expect((await attempt(false)).error).toContain('Disconnect');
  await ask('adjust', [session, 'aperture', '+']);
  expect(calls.filter(c => c.driver)).toEqual([{ ...calls[1], op: 'list', driver: 'apple' }]);
  expect(ops().filter(op => op === 'set')).toHaveLength(1);
});

test('claim once when needed and release after a failed claim', async () => {
  intercept = async cmd => {
    if (cmd.op === 'priority') return { success: true, data: { setting: 'camera-position' } };
    if (cmd.op === 'claim') return { success: false, message: 'Camera busy.' };
    return fake(cmd);
  };
  expect((await connect()).error).toBe('Camera busy.');
  expect(ops()).toEqual(['list', 'connect', 'priority', 'claim', 'disconnect']);
  expect((await read()).session).toBe('');
});

test('no camera, malformed replies and ambiguous or network devices never connect', async () => {
  const device = { id: 'one', model: 'ZV', connectionType: 'USB' };
  for (const cameras of [[], null, [device, device], [{}], [{ ...device, connectionType: 'Network' }]]) {
    intercept = async () => ({ success: true, cameras });
    expect((await connect()).error).not.toBe('');
  }
  expect(ops()).toEqual(Array(5).fill('list'));
});

test('retrieving settings fails closed on a malformed, disconnected or wrong camera response', async () => {
  for (const response of [{}, { success: true, data: {} }, { success: true, camera: { id: 'other' } }, { success: false, message: 'Cable unplugged' }]) {
    await open();
    intercept = async cmd => cmd.op === 'snapshot' ? response : fake(cmd);
    const failed = await read();
    expect(failed.message).not.toBe('');
    expect(failed.session).toBe('');
    expect(failed.exposure).toEqual([]);
    expect(ops().at(-1)).toBe('disconnect');
    intercept = cmd => fake(cmd);
  }
});

test('uses exact offered hex even when current EV is sign-extended', async () => {
  const token = await open();
  intercept = async cmd => cmd.op === 'get' ? {
    success: true, data: {
      value: '0xFFFFFFFFFFFFFED4', writable: 'true', formatted: '-0.3 EV',
      available_values: [{ value: '0xFED4', formatted: '-0.3 EV' }, { value: '0x0000', formatted: '0.0 EV' }],
    },
  } : { success: true };
  expect(await ask('adjust', [token, 'exposure-compensation', '+'])).toEqual({ error: '' });
  expect(calls.at(-1)).toMatchObject({ op: 'set', value: '0x0000' });
});

test('a camera listing stops in reverse still gets brighter when stepping right', async () => {
  const token = await open();
  intercept = async cmd => {
    const result = await fake(cmd);
    if (cmd.op === 'snapshot') {
      const { properties } = result.data as { properties: Record<string, { available_values: unknown[] }> };
      for (const key of ['exposure-compensation', 'iso', 'aperture']) properties[key].available_values.reverse();
    }
    if (cmd.op === 'get') {
      const row = result.data as { available_values: unknown[] };
      return { ...result, data: { ...row, available_values: [...row.available_values].reverse() } };
    }
    return result;
  };
  const rows = (await read()).exposure;
  expect(rows[4].choices[0].label).toBe('-2.0 EV');
  expect(rows[1].choices[0].label).toBe('f/3.5');
  expect(rows[3].choices[0].label).toBe('Auto');
  await ask('adjust', [token, 'exposure-compensation', '+']);
  expect((await read()).exposure[4].label).toBe('+0.3 EV');
});

test('the Sony helper uses the same display labels as the demo without changing IDs', async () => {
  await open();
  intercept = async cmd => {
    const result = await fake(cmd);
    if (cmd.op !== 'snapshot') return result;
    const { properties } = result.data as { properties: Record<string, unknown> };
    for (const [key, code, display] of [
      ['exposure-program-mode', '0x8051', 'Movie_A'], ['aperture', '0x230', 'F5.6'],
      ['iso', '0xffffff', 'ISO AUTO'], ['focus-mode', '0x3', 'AF_C'], ['white-balance', '0x0', 'AWB'],
    ]) {
      properties[key] = {
        current_hex_value: code, current_formatted: display, writable: true,
        available_values: [{ hex_value: code, formatted: display }, { hex_value: '0x1', formatted: 'Other' }],
      };
    }
    return result;
  };
  const { exposure, video } = await read();
  expect(exposure[0].label).toBe('Movie A');
  expect(exposure[1].choices).toContainEqual({ label: 'f/5.6', value: '0x230' });
  expect(exposure[3].label).toBe('Auto');
  expect(video[0].label).toBe('Auto');
  expect(video[1].label).toBe('AF-C');
});

test('disabled and stale values, unknown names and absent current values cannot write', async () => {
  const token = await open();
  for (const [name, target] of [['shutter-speed', '+'], ['white-balance', '-'], ['iso', '0xdead'], ['unknown', '+']]) {
    expect((await ask('adjust', [token, name, target])).error).not.toBe('');
  }
  intercept = async () => ({ success: true, data: { writable: true, value: '0x999', available_values: [null, { value: '0x1', formatted: '1' }] } });
  expect((await ask('adjust', [token, 'iso', '+'])).error).not.toBe('');
  expect(ops()).not.toContain('set');
});

test('a change on the body between refresh and tap wins', async () => {
  const token = await open();
  await fake({ op: 'set', name: 'exposure-program-mode', value: '0x3' });
  expect((await ask('adjust', [token, 'aperture', '+'])).error).not.toBe('');
  expect(ops()).not.toContain('set');
  expect((await read()).exposure[2].more).toBe(true);
});

test('a released stop uses its original camera value even after reordering or removal', async () => {
  const token = await open();
  const target = (await read()).exposure[1].choices[7];
  expect(target.label).toBe('f/8');
  let removed = false;
  intercept = async cmd => {
    const result = await fake(cmd);
    if (cmd.op !== 'get') return result;
    const data = result.data as { available_values: { value: string }[] };
    const offered = data.available_values.filter(c => !removed || c.value !== target.value);
    return { ...result, data: { ...data, available_values: offered.reverse() } };
  };
  expect(await ask('adjust', [token, 'aperture', target.value])).toEqual({ error: '' });
  expect(calls.at(-1)).toMatchObject({ op: 'set', value: target.value });
  expect(await ask('adjust', [token, 'aperture', target.value])).toEqual({ error: '' });
  await fake({ op: 'set', name: 'aperture', value: '0x15e' });
  removed = true;
  expect((await ask('adjust', [token, 'aperture', target.value])).error).toContain('no longer available');
  expect(ops().filter(op => op === 'set')).toHaveLength(1);
});

test('pending stops are shown until readback, without hiding a rejection or leaking to another session', async () => {
  const token = await open();
  const cam = await read();
  const offered = cam.exposure[1].choices;
  const drag = (index: number): Extract<Write, { source: 'adjust' }> => ({
    id: index, mutation: 'changed', source: 'adjust', args: [token, 'aperture', offered[index].value],
    answered: false, keep() { throw new Error('a preview must end on readback'); },
  });
  const shown = (...writes: Write[]) => (overlay('loadCamera', [], cam, writes) ?? cam).exposure[1];
  expect(shown(drag(7), drag(16))).toMatchObject({ label: 'f/22', less: true, more: false });
  expect(shown({ ...drag(0), reply: { error: '' } })).toMatchObject({ label: 'f/3.5', less: false, more: true });
  expect(shown({ ...drag(0), reply: { error: 'Refused' } })).toEqual(cam.exposure[1]);
  expect(shown({ ...drag(0), answered: true })).toEqual(cam.exposure[1]);
  expect(overlay('loadCamera', [], { ...cam, session: 'other' }, [drag(7)])).toBeUndefined();
  expect(cam.exposure[1].label).toBe('f/5.6');
  expect(ops()).not.toContain('set');
});

test('shortcuts require offered codes and preserve the camera’s exact encoding', async () => {
  await open();
  let hasAuto = true;
  intercept = async cmd => {
    const result = await fake(cmd);
    if (cmd.op !== 'snapshot') return result;
    type Property = { available_values: { hex_value: string; formatted: string }[] };
    const { properties } = result.data as { properties: Record<string, Property> };
    const options = properties.iso.available_values;
    if (hasAuto) options[0] = { hex_value: '0x00FFFFFF', formatted: 'ISO AUTO' };
    else options.shift();
    properties['exposure-compensation'].available_values[6].hex_value = '0x0000';
    return result;
  };
  const cam = await read();
  expect(cam.exposure[3].shortcut).toBe('0x00FFFFFF');
  expect(cam.exposure[4].shortcut).toBe('0x0000');
  hasAuto = false;
  expect((await read()).exposure[3].shortcut).toBe('');
});

test('a missing confirmation is visible and never resends the write', async () => {
  const token = await open();
  intercept = async cmd => cmd.op === 'set' ? { success: false, message: 'Not confirmed.' } : fake(cmd);
  expect((await ask('adjust', [token, 'aperture', '+'])).error).toBe('Not confirmed.');
  expect(ops().filter(op => op === 'set')).toHaveLength(1);
  expect((await read()).exposure[1].label).toBe('f/5.6');
});

test('disconnect and reconnect invalidate queued commands for the former session', async () => {
  const first = await open();
  await ask('disconnectCamera', [first]);
  const second = await open();
  expect(first).not.toBe(second);
  expect((await ask('adjust', [first, 'aperture', '+'])).error).not.toBe('');
  expect((await ask('disconnectCamera', [first])).error).not.toBe('');
  expect((await read()).session).toBe(second);
  expect(ops()).not.toContain('set');
});

test('losing the helper clears stale controls and allows a fresh connection', async () => {
  const token = await open();
  intercept = async () => { throw new Error('Helper stopped.'); };
  const failure = await read();
  expect(failure.message).toBe('Helper stopped.');
  expect(failure.session).toBe('');
  intercept = cmd => fake(cmd);
  expect(await open()).not.toBe(token);
});

test('unknown priority never prompts a blind takeover', async () => {
  intercept = async cmd => cmd.op === 'priority' ? { success: true, data: { setting: 'unknown' } } : fake(cmd);
  expect((await connect()).error).toContain('PC Remote');
  expect(ops()).toEqual(['list', 'connect', 'priority', 'disconnect']);
});

test('an installed helper and an explicit connection are both required', async () => {
  for (const env of [{ installed: false, agent: false }, { installed: true, appleUSB: true, agent: true }]) {
    const blocked = { ...native, call: () => env };
    const idle = await answer('loadCamera', [], undefined as never, undefined as never, blocked);
    expect(idle.installed).toBe(env.installed);
    for (const alternate of [true, false]) {
      const result = await answer('connectCamera', [false, alternate], undefined as never, undefined as never, blocked);
      expect(result.error).not.toBe('');
    }
  }
  expect(calls).toHaveLength(0);
});
