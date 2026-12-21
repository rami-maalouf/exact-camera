# Camera Deck USB helper for macOS

Camera Deck starts `CameraDeckSony` on demand. The app and helper exchange JSON over private pipes. The helper compiles the [Alpha camera controller](https://github.com/crsdk/alpha-sdk-api/blob/225ab52937caab0e5a881eb282d5311e6c2d4205/api/server/src/CameraWebController.cpp) directly, without a web server or a listening port. The MacBook Pro and camera can work independently of the Mac mini.

## Prepare the input

Use a Mac with the Xcode command line tools, Git, CMake 3.21 or later and Bun. The helper targets macOS 14.1 by default. Start in the Camera Deck repository. For a new local checkout, run the following once.

```sh
git clone https://github.com/crsdk/alpha-sdk-api.git .exact/alpha-sdk-api
git -C .exact/alpha-sdk-api checkout --detach 225ab52937caab0e5a881eb282d5311e6c2d4205
```

For a real camera, obtain the [macOS Camera Remote SDK from Sony](https://support.d-imaging.sony.co.jp/app/sdk/en/index.html) and review its [license](https://support.d-imaging.sony.co.jp/app/sdk/licenseagreement/en.html). Upstream targets SDK 2.02.00. If the checkout already contains the [prepared SDK, sample wrappers and OpenCV files](https://github.com/crsdk/alpha-sdk-api/blob/225ab52937caab0e5a881eb282d5311e6c2d4205/docs/SDK_SETUP.md), skip extraction. Otherwise run this interactive upstream installer yourself, substituting the path to your archive.

```sh
(
  cd .exact/alpha-sdk-api/cli
  bun install
  bun src/bin/crsdk.ts install --zip "/absolute/path/to/SonySDK.zip"
)
```

The upstream installer asks for license acceptance and prepares the libraries for local use, including ad hoc signing. Keep this checkout and all SDK artifacts private. Skip the upstream server build and start commands.

## Build

```sh
bash tools/sony/build.sh .exact/alpha-sdk-api
```

This reads the prepared checkout and checks its revision and tracked sources. By default it writes under `.exact/sony/`. A build-local copy of the controller checks the SDK transport during discovery and connection because upstream also estimates the transport from the camera ID. The copy leaves priority changes to Camera Deck, uses the camera's aperture data type, reads individual frame-rate bytes, ignores unreadable properties, and keeps Auto ISO separate from the instantaneous sensitivity. The build runs formatter checks for all nine settings with synthetic inputs.

To assemble a private app, run `bun tools/package-mac.ts --sony .exact/alpha-sdk-api` from the repository root. The packager uses a fresh destination to exclude the IP adapter and stale dependencies, compiles the alternative Apple USB helper with its own embedded bundle identifier, signs the package and checks the signatures. Build for the destination Mac's architecture. The helper expects a writable working directory for any captures the SDK transfers.

The optional **Try macOS USB** path uses [ImageCaptureCore](https://developer.apple.com/documentation/imagecapturecore/) and Sony remote protocol 3. It accepts Sony USB cameras only, declines thumbnail and metadata requests, and restricts writes to enabled choices in both reported lists. Unsupported descriptors can prevent a connection or hide a valid setting. References include the [Sony command support list](https://support.d-imaging.sony.co.jp/app/cameraremotecommand/en/index.html), [protocol notes](https://github.com/shingkai/sony-camera-ptp), [A6700 capture and transport observations](https://github.com/MarecekW/simple-camera-remote/blob/8bc4c505d420b04cf23dd818d1ed0b4277e39bdc/docs/HARDWARE_NOTES.md) and [Sony setting codes](https://github.com/jackulau/camctl/blob/fb2157dcef1d61ca0396e610156e955c1165d4a5/src/camctl/settings.py).

## Verify

The protocol check uses the pinned checkout's JsonCpp code and a stand-in controller. It needs neither the SDK nor a camera. The test executable stays in `.exact/sony/tests/` and cannot be installed by this target.

```sh
bash tools/sony/test.sh .exact/alpha-sdk-api
```

For a hardware check, disconnect any phone, put the Sony in Movie mode, plug it into the Mac with a USB-C data cable, and choose [Remote Shoot (PC Remote)](https://helpguide.sony.net/ilc/2430/v1/en/contents/0903_pc_remote_function.html). Open the packaged app. Verify the model, battery and exposure against the camera display. In Aperture Priority, step the aperture twice and back twice, then try a negative EV adjustment and restore it. Confirm the camera agrees after every change. Disconnect, reconnect, then quit with the camera connected and verify the camera is released. USB streaming uses a separate camera mode.

## Protocol

One JSON object in and one compact JSON object out per line, in order. Logs go to stderr. A failure includes `success: false` and a message. Only IDs from the most recent USB list can connect. All other camera operations require a connected ID. Closing stdin disconnects active sessions.

| Request | Result |
| --- | --- |
| `{"op":"list"}` | `cameras` with `id`, `model`, `connected` and `connectionType` |
| `{"op":"connect","id":"ID"}` | Remote mode session |
| `{"op":"priority","id":"ID"}` | Current priority in `data.setting` |
| `{"op":"claim","id":"ID"}` | Request and confirm `pc-remote` only if the camera has priority |
| `{"op":"snapshot","id":"ID"}` | All reported properties in `data.properties` |
| `{"op":"get","id":"ID","name":"aperture"}` | Current property, writability and options in `data` |
| `{"op":"set","id":"ID","name":"aperture","value":"0x230"}` | Submit one offered hex value and verify readback |
| `{"op":"disconnect","id":"ID"}` | Restore priority if changed, then release the session |

The app reads the available choices immediately before writing. The helper restricts writes to the nine settings in Camera Deck. It checks for confirmation for up to one second between SDK calls and never repeats the write. A timeout leaves the outcome uncertain. Refresh before making another adjustment.
