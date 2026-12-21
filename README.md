# Camera Deck for Mac

Camera Deck is a compact setup panel for one Sony camera. Open the demo to try the nine settings without equipment. It starts in aperture priority at f/5.6. The separate USB build needs the Sony Camera Remote SDK. Its hardware path has **not yet been tested with a ZV-E10 II**.

## Choose the connection

| Goal | Connection |
| --- | --- |
| Set up a take | Connect the camera to the MacBook Pro with a USB-C data cable. Select **Remote Shoot (PC Remote)** on the camera. No second computer is required. |
| Use the camera as a USB webcam | Set movie exposure first, disconnect in Camera Deck, reconnect the cable and select **Live Stream (USB Streaming)**. Check the actual feed before going live. |
| Adjust exposure throughout a stream | Test clean HDMI into a capture device for OBS, keeping USB-C free for PC Remote. This combination still needs a trial on the intended rig. |
| Control from a phone today | Use Sony Monitor & Control with camera-hosted Wi-Fi. Disconnect it before controlling from the Mac. Camera Deck has no mobile client yet. |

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

The command prints the local ZIP path under `.exact/packages/`. The Mac development builds are for private testing. They are not notarized for distribution. Keep the SDK, extracted libraries and USB build local. No server command, port or network account is needed. The app starts a private helper when you click **Connect Camera**. It uses the upstream controller's SDK integration over standard input and output, with USB filtering. If the SDK transfers stills, the helper works in `~/Library/Application Support/Camera Deck/Captures`.

The app reads one snapshot per two-second refresh while connected. For a change, it rechecks the setting against the same camera session and uses the exact value offered. The helper waits for camera readback and never blindly repeats a write. After an unconfirmed change, check the camera before continuing. The current scope is setup. There is no live preview, movie record button, saved preset, Wi-Fi session or multi-camera control.

## Check the build

```sh
bun exact.mjs contract build app.contract --json
bun test tools/app-logic.test.ts
bun exact.mjs test mac
bun exact.mjs verify
bash tools/sony/test.sh .exact/alpha-sdk-api
bun tools/swift-tests/run.ts --with-test-helper
```

`test mac` drives the Mac UI in demo mode. Exact's `verify` exercises the shared view on the web, including largest text, light and dark appearances. Neither opens hardware. The protocol and Swift tests use the upstream JSON library and a substitute controller. They cover delayed confirmation, negative EV, malformed messages, a stopped helper, reconnect and quit. They do not establish Sony SDK compatibility or camera latency.

## First camera session

1. Note the firmware, lens, starting movie settings and available card space. Check the baseline in Sony's app, close it and unplug the phone. Open the USB build on the MacBook with the mini off.
2. Check every displayed value against the camera LCD. Use [Shoot Mode](https://helpguide.sony.net/ilc/2430/v1/en/contents/221h_shootingmode.html) to try A, S and M. Check locked controls and compare manual ISO with Auto ISO.
3. Change aperture one step, then three quick steps, and restore it. Drag through several stops, pause through a refresh, then release. Verify the camera changes only on release and stays put if you drag back to the starting value. Cross zero EV in both directions and try **Reset EV**. Check that the camera and app agree after each sequence. Change a value on the body and verify the panel follows. Measure tap-to-confirm time on the real body.
4. Verify white balance, focus, movie frame rate and stabilization against the options this lens and recording format allow. Check the image on the camera or an external monitor. Restore the original settings.
5. Unplug, reconnect, sleep and wake, then quit and confirm another app can take control. Check that no old tap is applied after reconnecting. Run a short local recording in the intended streaming configuration before a live session.
