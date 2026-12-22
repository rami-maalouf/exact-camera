# Camera Deck for iPhone and Mac

Camera Deck is a remote for the Sony ZV-E10 II. Use it to set exposure before a shoot or adjust the picture from your desk while HDMI carries video to a capture card. This repository contains two apps. The iPhone app has a live viewfinder, exposure sliders, presets and recording controls. The Mac app controls settings over USB. Each app talks directly to the camera.

[Camera Deck for iPhone](mobile/README.md) controls the Sony directly over Wi-Fi. In a user-run test of version 1.0 (2), an iPhone 16 Pro showed **Aperture verified** on the ZV-E10 II. The private Mac build uses USB with Sony's Camera Remote SDK or macOS ImageCaptureCore. Its USB controls still need a physical camera test.

## Build from source

Start with the [native iPhone build](mobile/README.md#native-build) for Wi-Fi control. For the Mac demo, put [Exact](https://github.com/rami-maalouf/exact2) in a sibling directory named `exact2` or set `EXACT2` to its path. The optional [Sony USB helper](tools/sony/README.md) requires a separate SDK download. This is an independent project. Sony does not provide support for it.

Keep SDK downloads, extracted files, signed apps and device logs in the ignored `.exact/` directory. Before sharing a bug report, remove camera credentials, network names, addresses, fingerprints and device identifiers. The sample sign-in in the [simulator instructions](mobile/README.md) only works with the local test camera.

## Connect the iPhone

For the IP address, open **MENU → Network → Wi-Fi → Display Wi-Fi Info.** on the Sony. For the fingerprint, user and camera password, open **MENU → Network → Network Option → Access Authen. Info**. Camera Deck shows these paths in setup and under **Connection help (?)**.

For a mounted camera, [set up Home Wi-Fi](mobile/README.md#home-wi-fi-for-a-mounted-camera) so the phone can stay online and remember the Sony. Away from home, use [Camera Wi-Fi](mobile/README.md#first-connection) without a router. Both routes work without a computer or USB cable. Once connected, the aperture, shutter, ISO and brightness controls show what the current camera mode allows. For a stream, leave HDMI on the Cam Link and check the image in OBS before going live. The aperture check does not verify HDMI or recording.

## Connect the MacBook

Disconnect the phone from the camera and quit other camera remote apps. Switch the camera to Movie and turn it on. Connect a USB-C data cable directly to the MacBook and choose **Remote Shoot (PC Remote)** on the Sony. If the camera skips the choice, set **Setup > USB > USB Connection Mode > Sel. When Connect** and reconnect. Allow the accessory if macOS prompts you.

Open the USB build and click **Connect Camera**. Compare the model and exposure with the camera display before changing anything. If the connection fails, check the cable and USB mode, then use **Try macOS USB** to try Apple's connection path. It speaks Sony's version 3 remote protocol. Each attempt uses one driver at a time. Neither driver retries writes on the other.

Click **Disconnect** before unplugging. If Camera Deck took control of the exposure dials, it requests the original priority back and checks for confirmation. If power or USB is interrupted, check the dials on the camera before continuing.

## Choose the connection

| Goal | Connection |
| --- | --- |
| Set up a take | Connect the camera to the MacBook Pro with a USB-C data cable. Select **Remote Shoot (PC Remote)** on the camera. No second computer is required. |
| Use the camera as a USB webcam | Set movie exposure first, disconnect in Camera Deck, reconnect the cable and select **Live Stream (USB Streaming)**. Check the actual feed before going live. |
| Adjust exposure throughout a stream | Send clean HDMI to the capture device for OBS. Choose one control path, either iPhone Wi-Fi or Mac USB. Test the combination on the intended rig before going live. |
| Control from an iPhone | Join the Sony's Wi-Fi, open [Camera Deck](mobile/README.md) and tap **Connect Camera**. Close other camera remotes before connecting. |

Sony documents [USB and Wi-Fi remote shooting](https://helpguide.sony.net/ilc/2430/v1/en/contents/0903_pc_remote_function.html), [HDMI with separate remote control](https://helpguide.sony.net/promobile/mc/v1/en/contents/connecting_hdmi_uvc.html), and the restrictions of [USB Streaming](https://helpguide.sony.net/ilc/2430/v1/en/contents/211h_usb_streaming.html). USB Streaming disables remote shooting, smartphone control, Bluetooth and Picture Profile. The stream has its own output resolution and frame rate. On-camera controls remain useful while streaming.

For a reference test, [Monitor & Control](https://www.sony.ca/en/electronics/support/articles/CCMC01000) supports the ZV-E10M2 with firmware 1.02 or later. Check **Menu > Setup > Setup Option > Version > Body**. See [Sony's list of supported controls](https://helpguide.sony.net/promobile/mc/v1/en/contents/supported_camera.html) and [Wi-Fi Direct instructions](https://helpguide.sony.net/promobile/mc/v1/en/contents/connecting_wi-fi_fx3.html). Sony's [Imaging Edge Desktop](https://support.d-imaging.sony.co.jp/app/imagingedge/en/devices/) is another Mac reference. Quit other camera apps before opening a remote session.

## Try the demo

Run these commands in this repository on an Apple silicon Mac with Bun, Xcode and Exact's native build prerequisites. The launcher expects a sibling `exact2` checkout or an `EXACT2` path.

```sh
bun exact.mjs mac --run
```

Choose **Open Demo**. Drag aperture, shutter speed, ISO or brightness to preview each available stop. Release to apply the selected value. The minus and plus buttons move one stop at a time. Click the value to pick a setting directly from the menu.

Try **M** in Shoot mode, then click **Use Auto** beside ISO to unlock brightness. Drag brightness away from zero and click **Reset EV** to return to neutral. A lock explains settings the camera controls in the current mode.

The simulation uses Sony's movie [exposure compensation limits](https://helpguide.sony.net/ilc/2430/v1/en/contents/0406B_exposure_compensation.html) and [focus modes](https://helpguide.sony.net/ilc/2430/v1/en/contents/0405C_focus_mode.html). Its lens, battery, card and option lists are examples. Exit Demo resets them.

## Make a private Mac build

```sh
bun tools/package-mac.ts --demo
```

For USB, first [prepare the pinned camera controller and Sony archive](tools/sony/README.md#prepare-the-input). Review Sony's license yourself. Then build the app and its helper in one step.

```sh
bun tools/package-mac.ts --sony .exact/alpha-sdk-api
```

The command prints the local ZIP path under `.exact/packages/` or the directory specified by `CAMERA_DECK_OUTPUT`. The Mac development builds are for private testing and are not notarized for distribution. Keep the SDK, extracted libraries and USB build private. The app starts a local helper only when asked to connect. Each helper uses private pipes. The Sony build omits the IP discovery adapter. If the SDK transfers stills, the working directory is `~/Library/Application Support/Camera Deck/Captures`.

The app reads one snapshot per two-second refresh while connected. For a change, it rechecks the setting against the same camera session and uses the exact value offered. The helper waits for camera readback and never blindly repeats a write. After an unconfirmed change, check the camera before continuing. The current scope is setup. There is no live preview, movie record button, saved preset, Wi-Fi session or multi-camera control.

## Check the build

```sh
bun exact.mjs contract build app.contract --json
bun test tools/app-logic.test.ts
bun exact.mjs test mac
bun exact.mjs verify
bash tools/sony/test.sh .exact/alpha-sdk-api
bun tools/swift-tests/run.ts --with-test-helper
bash tools/usb/test.sh
```

`test mac` drives the Mac UI in demo mode. Exact's `verify` exercises the shared view on the web, including largest text, light and dark appearances. Neither opens hardware. The protocol and Swift tests cover delayed confirmation, negative EV, malformed messages, driver switching, a stopped helper, reconnect and quit. The USB tests also send simulated binary responses through the property decoder and session. Packaging runs the actual SDK controller's formatters against synthetic property bytes. These tests do not establish camera latency or real device behavior.

## First Mac USB session

1. Note the firmware, lens, starting movie settings and available card space. Check the baseline in Sony's app, close it and unplug the phone. Open the USB build on the MacBook with the mini off.
2. Check every displayed value against the camera LCD. Use [Shoot Mode](https://helpguide.sony.net/ilc/2430/v1/en/contents/221h_shootingmode.html) to try A, S and M. Check locked controls and compare manual ISO with Auto ISO.
3. Change aperture one step, then three quick steps, and restore it. Drag through several stops, pause through a refresh, then release. Verify the camera changes only on release and stays put if you drag back to the starting value. Cross zero EV in both directions and try **Reset EV**. Check that the camera and app agree after each sequence. Change a value on the body and verify the panel follows. Measure tap-to-confirm time on the real body.
4. Verify white balance, focus, movie frame rate and stabilization against the options this lens and recording format allow. Check the image on the camera or an external monitor. Restore the original settings.
5. Unplug, reconnect, sleep and wake, then quit and confirm another app can take control. Check that no old tap is applied after reconnecting. Run a short local recording in the intended streaming configuration before a live session.
