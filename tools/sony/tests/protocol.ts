import assert from 'node:assert/strict';
import { createInterface } from 'node:readline';
import { Readable } from 'node:stream';

// keep stdin open between requests to catch missing flushes and lost framing.
const binary = process.argv[2];
const child = Bun.spawn([binary], { stdin: 'pipe', stdout: 'pipe', stderr: 'pipe' });
const timeout = setTimeout(() => child.kill(), 10_000);
const lines = createInterface({ input: Readable.fromWeb(child.stdout) })[Symbol.asyncIterator]();
const logs = new Response(child.stderr).text();
async function send(request: object | string, success = true) {
  child.stdin.write((typeof request === 'string' ? request : JSON.stringify(request)) + '\n');
  await child.stdin.flush();
  const line = await lines.next();
  assert.equal(line.done, false, 'helper stopped answering');
  const reply = JSON.parse(line.value);
  assert.equal(reply.success, success, JSON.stringify(request));
  return reply;
}

try {
  const id = 'usb';
  const connect = { op: 'connect', id };
  const set = { op: 'set', id, name: 'aperture', value: '0x276' };
  for (const bad of ['', '{', '[]', '{"op":"list","op":"list"}', '{"op":"list"}{}', {}, connect]) {
    await send(bad, false);
  }
  const found = await send({ op: 'list' });
  assert.deepEqual(found.cameras, [{ id, model: 'ZV-E10M2', connected: false, connectionType: 'USB' }]);
  await send({ op: 'connect', id: 'wireless' }, false);
  await send(set, false);
  await send(connect);
  assert.equal((await send({ op: 'priority', id })).data.setting, 'camera-position');
  assert.equal((await send({ op: 'claim', id })).data.setting, 'pc-remote');
  assert.equal((await send({ op: 'priority', id })).data.setting, 'pc-remote');
  const snapshot = await send({ op: 'snapshot', id });
  assert.equal(snapshot.data.properties.aperture.current_formatted, 'f/5.6');
  assert.equal(snapshot.data.properties.iso.formatted.length, 70000);

  await send({ op: 'capture', id }, false);
  await send({ ...set, id: 'other' }, false);
  await send({ ...set, name: 'battery-remain' }, false);
  for (const value of [undefined, 1, '', '0x', '0xZ', '0x30garbage', '0x10000000000000000']) {
    await send({ ...set, value }, false);
  }
  const get = { op: 'get', id, name: 'aperture' };
  assert.equal((await send(get)).data.value, '0x230');
  assert.equal((await send({ ...set, value: '0xf' }, false)).message, 'locked');
  await send(set);
  assert.equal((await send(get)).data.value, '0x276');
  await send({ ...set, name: 'exposure-compensation', value: '0xfed4' });
  const start = performance.now();
  const result = await send({ ...set, value: '0xdead' }, false);
  assert.match(result.message, /did not confirm/);
  assert.ok(performance.now() - start >= 900);
  assert.ok(Number((await send(get)).data.reads) < 20, 'bounded polls');

  await send({ ...get, name: 'bad-response' }, false);
  assert.equal((await send({ ...get, name: 'exception' }, false)).message, 'camera\nerror');
  await send({ op: 'disconnect', id });
  await send(get, false);
  await send(connect);
  assert.equal((await send({ op: 'priority', id })).data.setting, 'camera-position');
  await send({ op: 'claim', id });
  await child.stdin.end();
  assert.equal((await lines.next()).done, true);
  assert.equal(await child.exited, 0);
  const log = await logs;
  assert.match(log, /sdk initialized/);
  assert.match(log, /sdk closed/);
  assert.deepEqual(log.match(/^connect .*$/gm), ['connect remote usb', 'connect remote usb']);
  assert.deepEqual(log.match(/^disconnect .*$/gm), ['disconnect usb', 'disconnect usb']);
  assert.deepEqual(log.match(/^priority .*$/gm), [
    'priority pc-remote', 'priority camera-position', 'priority pc-remote', 'priority camera-position',
  ]);
  assert.deepEqual(log.match(/^set .*$/gm), [
    'set aperture 0xf', 'set aperture 0x276', 'set exposure-compensation 0xfed4', 'set aperture 0xdead',
  ]);
} finally {
  clearTimeout(timeout);
  if (child.exitCode === null) child.kill();
}

for (const priority of ['pc-remote', 'unknown', 'camera-position']) {
  const commands = ['list', 'connect', 'claim', 'disconnect'].map(op => JSON.stringify({ op, id: 'usb' }));
  const probe = Bun.spawnSync([binary], {
    env: { ...process.env, TEST_PRIORITY: priority, TEST_PRIORITY_STUCK: '1' },
    stdin: Buffer.from(commands.join('\n') + '\n'),
  });
  assert.equal(probe.exitCode, 0);
  const replies = probe.stdout.toString().trim().split('\n').map(line => JSON.parse(line));
  assert.equal(replies[2].success, priority === 'pc-remote');
  const writes = probe.stderr.toString().match(/^priority .*$/gm) ?? [];
  assert.deepEqual(writes, priority === 'camera-position' ? ['priority pc-remote'] : []);
  assert.match(probe.stderr.toString(), /disconnect usb/);
}

const unavailable = Bun.spawnSync([binary], {
  env: { ...process.env, TEST_SDK_FAILED: '1' },
  stdin: Buffer.from('{"op":"list"}\n'),
});
assert.equal(unavailable.exitCode, 0);
assert.equal(JSON.parse(unavailable.stdout.toString()).success, false);
console.log('Sony helper protocol checks passed with the stand-in controller.');
