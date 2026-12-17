// The data module's logic, run by Bun against the fake camera (no native build, no Mac app needed):
//   bun test tools/app-logic.test.ts
// It starts tools/fake-camera.ts on the app's address, reads and steps the camera's settings through
// app.ts's own `answer`, then stops the server and checks the offline answer.
import { afterAll, beforeAll, describe, expect, test } from 'bun:test';
import { answer } from '../app.ts';

const none = undefined as never;
const ask = (source: string, args: unknown[] = []) => answer(source as never, args as never, none, none, none) as Promise<any>;

let server: ReturnType<typeof Bun.spawn> | undefined;
beforeAll(async () => {
  server = Bun.spawn(['bun', 'tools/fake-camera.ts'], { cwd: import.meta.dir + '/..', stdout: 'ignore', stderr: 'ignore' });
  for (let i = 0; i < 50; i++) {
    try { await fetch('http://127.0.0.1:8080/api/server/status'); return; } catch { await Bun.sleep(100); }
  }
  throw new Error('the fake camera did not start');
});
afterAll(() => { server?.kill(); });

describe('loadCamera', () => {
  test('connects, claims the remote key and reads the settings in order', async () => {
    const cam = await ask('loadCamera');
    expect(cam.state).toBe('ready');
    expect(cam.model).toBe('ZV-E10M2');
    expect(cam.battery).toBe('84%');
    expect(cam.settings.map((s: any) => s.name)).toEqual([
      'exposure-program-mode', 'aperture', 'shutter-speed', 'iso', 'exposure-compensation',
      'white-balance', 'focus-mode', 'movie-recording-frame-rate', 'movie-stabilization',
    ]);
    const byName = Object.fromEntries(cam.settings.map((s: any) => [s.name, s]));
    expect(byName.aperture.label).toBe('f/5.6');
    expect(byName.aperture.writable).toBe(true);
    expect(byName['shutter-speed'].writable).toBe(false);
    expect(byName['shutter-speed'].hint).toBe('Turn the mode dial to M or S to set the shutter speed.');
    expect(byName['exposure-compensation'].label).toBe('0.0 EV');
  });
});

describe('stepSetting', () => {
  test('moves to the next and previous value the camera offers', async () => {
    expect(await ask('stepSetting', ['aperture', 1])).toEqual({ ok: true, error: '' });
    expect((await ask('loadCamera')).settings.find((s: any) => s.name === 'aperture').label).toBe('f/6.3');
    await ask('stepSetting', ['aperture', -1]);
    expect((await ask('loadCamera')).settings.find((s: any) => s.name === 'aperture').label).toBe('f/5.6');
  });

  test('refuses a change the mode does not allow, saying why', async () => {
    const r = await ask('stepSetting', ['shutter-speed', 1]);
    expect(r.ok).toBe(false);
    expect(r.error).toBe('The camera won’t change this in its current mode.');
  });

  test('says when the list ends', async () => {
    const r = await ask('stepSetting', ['white-balance', -1]);
    expect(r).toEqual({ ok: false, error: 'That’s the lowest value.' });
  });

  test('a mode change on the dial unlocks the shutter for the next read', async () => {
    await ask('stepSetting', ['exposure-program-mode', 1]); // A -> S
    const cam = await ask('loadCamera');
    const shutter = cam.settings.find((s: any) => s.name === 'shutter-speed');
    expect(shutter.writable).toBe(true);
    expect(await ask('stepSetting', ['exposure-program-mode', -1])).toEqual({ ok: true, error: '' });
  });
});

describe('when the camera server is not running', () => {
  test('answers offline, in words, without throwing', async () => {
    server?.kill();
    await Bun.sleep(300);
    const cam = await ask('loadCamera');
    expect(cam.state).toBe('offline');
    expect(cam.message).toBe('The camera server isn’t answering. Start CameraWebApp on this Mac, then try again.');
    expect(cam.settings).toEqual([]);
  });
});
