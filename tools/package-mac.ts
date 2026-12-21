// package a private mac build. the normal exact build tree always remains hardware-free.
import { existsSync, mkdirSync, mkdtempSync } from 'node:fs';
import { resolve } from 'node:path';

const root = resolve(import.meta.dir, '..');
const [mode, checkout, extra] = process.argv.slice(2);
if (extra || !(mode === '--demo' && !checkout || mode === '--sony' && checkout)) {
  throw new Error('Run bun tools/package-mac.ts --demo or --sony /path/to/prepared/alpha-sdk-api');
}
function run(...command: string[]) {
  const result = Bun.spawnSync(command, { cwd: root, stdout: 'inherit', stderr: 'inherit' });
  if (!result.success) throw new Error(`${command[0]} failed (exit ${result.exitCode})`);
}

run('bun', 'exact.mjs', 'mac');
const glob = new Bun.Glob('clients/*/com.ramimaalouf.cameradeck/macos/Camera Deck.app/Contents/Info.plist');
const builds = Array.from(glob.scanSync({ cwd: process.env.CARGO_TARGET_DIR || resolve(root, 'target'), absolute: true }));
if (builds.length !== 1) throw new Error('Expected exactly one Camera Deck build in the target folder.');
const source = resolve(builds[0], '../..');
if (existsSync(resolve(source, 'Contents/Resources/Sony'))) throw new Error('Unexpected helper in the base app.');
run('codesign', '--verify', '--deep', '--strict', source);
const packages = resolve(root, process.env.CAMERA_DECK_OUTPUT || '.exact/packages');
mkdirSync(packages, { recursive: true });
const out = mkdtempSync(resolve(packages, checkout ? 'usb-' : 'demo-'));
const app = resolve(out, 'Camera Deck.app');
run('ditto', source, app);
if (checkout) {
  const sony = resolve(app, 'Contents/Resources/Sony');
  // install directly into a fresh bundle. cached adapter files can enable network discovery.
  run('bash', 'tools/sony/build.sh', resolve(checkout), sony);
  const apple = resolve(sony, 'CameraDeckUSB');
  run('xcrun', 'swiftc', '-swift-version', '5', '-warnings-as-errors', '-parse-as-library', '-O',
    '-target', `${process.arch === 'arm64' ? 'arm64' : 'x86_64'}-apple-macosx14.1`,
    '-framework', 'ImageCaptureCore', '-Xlinker', '-sectcreate', '-Xlinker', '__TEXT',
    '-Xlinker', '__info_plist', '-Xlinker', 'tools/usb/Info.plist',
    ...new Bun.Glob('tools/usb/*.swift').scanSync({ cwd: root }), '-o', apple);
  run('plutil', '-replace', 'NSCameraUsageDescription', '-string',
    'Camera Deck reads and adjusts the settings of your connected Sony camera.', resolve(app, 'Contents/Info.plist'));
  const info = Bun.spawnSync(['codesign', '-dvv', source]);
  const identity = info.stderr.toString().match(/^Authority=(.+)$/m)?.[1] || '-';
  for (const file of new Bun.Glob('**/*.dylib').scanSync({ cwd: sony, absolute: true })) {
    if (file.endsWith('/libCr_PTP_IP.dylib')) throw new Error('Unexpected network adapter in USB build.');
    // some universal libraries have a linker signature on arm64 and none on x86_64.
    // sign the copies in the private package, preserving any vendor signatures.
    const signature = Bun.spawnSync(['codesign', '-dvv', file]);
    if (!signature.success || signature.stderr.toString().includes('Signature=adhoc')) {
      run('codesign', '--force', '--sign', identity, file);
    }
    run('codesign', '--verify', '--strict', '--all-architectures', file);
  }
  for (const helper of [resolve(sony, 'CameraDeckSony'), apple]) {
    run('codesign', '--force', '--sign', identity, helper);
    run('codesign', '--verify', '--strict', helper);
  }
  run('codesign', '--force', '--sign', identity, '--preserve-metadata=entitlements,flags', app);
}
run('codesign', '--verify', '--deep', '--strict', app);
const archive = resolve(out, checkout ? 'Camera Deck USB.zip' : 'Camera Deck Demo.zip');
run('ditto', '-c', '-k', '--keepParent', app, archive);
console.log(archive);
