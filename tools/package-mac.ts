// package a private mac build. the normal exact build tree always remains hardware-free.
import { existsSync, mkdirSync, mkdtempSync } from 'node:fs';
import { resolve } from 'node:path';

const root = resolve(import.meta.dir, '..');
const [mode, checkout, extra] = process.argv.slice(2);
if (extra || !(mode === '--demo' && !checkout || mode === '--sony' && checkout)) {
  throw new Error('Run bun tools/package-mac.ts --demo or --sony /path/to/prepared/alpha-sdk-api');
}
function run(...command: string[]) {
  const process = Bun.spawnSync(command, { cwd: root, stdout: 'inherit', stderr: 'inherit' });
  if (!process.success) throw new Error(`${command[0]} failed (exit ${process.exitCode})`);
}

if (checkout) run('bash', 'tools/sony/build.sh', resolve(checkout));
run('bun', 'exact.mjs', 'mac');
const glob = new Bun.Glob('clients/*/com.ramimaalouf.cameradeck/macos/Camera Deck.app/Contents/Info.plist');
const builds = Array.from(glob.scanSync({ cwd: process.env.CARGO_TARGET_DIR || resolve(root, 'target'), absolute: true }));
if (builds.length !== 1) throw new Error('Expected exactly one Camera Deck build in the target folder.');
const source = resolve(builds[0], '../..');
if (existsSync(resolve(source, 'Contents/Resources/Sony'))) throw new Error('Unexpected helper in the base app.');
run('codesign', '--verify', '--deep', '--strict', source);
const packages = resolve(root, '.exact/packages');
mkdirSync(packages, { recursive: true });
const out = mkdtempSync(resolve(packages, checkout ? 'usb-' : 'demo-'));
const app = resolve(out, 'Camera Deck.app');
run('ditto', source, app);
if (checkout) {
  const sony = resolve(app, 'Contents/Resources/Sony');
  run('ditto', resolve(root, '.exact/sony/Sony'), sony);
  const helper = resolve(sony, 'CameraDeckSony');
  for (const file of [helper, ...new Bun.Glob('**/*.dylib').scanSync({ cwd: sony, absolute: true })]) {
    run('codesign', '--verify', '--strict', file);
  }
  // local use only. sign the assembled bundle after adding its private resources.
  run('codesign', '--force', '--sign', '-', '--preserve-metadata=entitlements,flags', app);
}
run('codesign', '--verify', '--deep', '--strict', app);
const archive = resolve(out, checkout ? 'Camera Deck USB.zip' : 'Camera Deck Demo.zip');
run('ditto', '-c', '-k', '--keepParent', app, archive);
console.log(archive);
