import { afterEach, expect, test } from 'bun:test';
import { answer, grants } from '../app';
import type { Args, NativeModule, Result, Source } from '../app.contract.d.ts';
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
const connect = () => ask('connectCamera', [false]);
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
  expect(await ask('connectCamera', [true])).toEqual({ error: '' });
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
  for (const env of [{ installed: false, agent: false }, { installed: true, agent: true }]) {
    const blocked = { ...native, call: () => env };
    const result = await answer('connectCamera', [false], undefined as never, undefined as never, blocked);
    expect(result.error).not.toBe('');
  }
  expect(calls).toHaveLength(0);
});
