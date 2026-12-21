// compile the real exact module api and run a private copy of the test executable as its helper.
import { copyFileSync, mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { resolve } from 'node:path';

const app = resolve(import.meta.dir, '../..');
const exact = resolve(app, process.env.EXACT2 ?? '../exact2');
const { moduleSeam, composedModule } = await import(resolve(exact, 'host/apple/compose.mjs'));
const { writeDataKeys } = await import(resolve(exact, 'host/apple/data-keys.mjs'));
const work = mkdtempSync(resolve(tmpdir(), 'camera-deck-tests-'));
try {
  const contents = resolve(work, 'Camera Deck.app/Contents');
  mkdirSync(resolve(contents, 'MacOS'), { recursive: true });
  const binary = resolve(contents, 'MacOS/TransportTests');
  const withHelper = process.argv.includes('--with-test-helper');
  if (withHelper) {
    mkdirSync(resolve(contents, 'Resources/Sony'), { recursive: true });
    copyFileSync(resolve(app, '.exact/sony/tests/CameraDeckSonyTest'), resolve(contents, 'Resources/Sony/CameraDeckSony'));
  }
  const keys = resolve(work, 'Keys.swift');
  const composition = resolve(work, 'Composition.swift');
  writeDataKeys({ manifest: await Bun.file(resolve(app, 'app.json')).json() }, keys, 'macos');
  await Bun.write(composition, composedModule([], true));
  const build = Bun.spawnSync([
    'swiftc', '-parse-as-library', '-swift-version', '5', ...moduleSeam(resolve, exact),
    keys, composition, resolve(app, 'modules/apple/SonyCamera.swift'),
    resolve(import.meta.dir, 'TransportTests.swift'), '-o', binary,
  ], { stdout: 'inherit', stderr: 'inherit' });
  if (!build.success) throw new Error('Swift transport test build failed.');
  const tests = Bun.spawnSync([binary, work, ...(withHelper ? ['--with-test-helper'] : [])], {
    stdout: 'inherit', stderr: 'inherit',
  });
  if (!tests.success) throw new Error('Swift transport tests failed.');
} finally {
  rmSync(work, { recursive: true, force: true });
}
