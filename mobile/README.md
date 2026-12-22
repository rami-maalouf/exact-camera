# Camera Deck for iPhone

## Direct camera control

The Sony ZV-E10 II (ZV-E10M2) supplies Wi-Fi. HDMI can keep carrying video to the Cam Link. The phone owns the remote session, so both Macs can be off. A shared Wi-Fi network is optional.

**Hardware check.** A user running version 1.0 (2) on an iPhone 16 Pro reported **Aperture verified** after connecting to the ZV-E10 II. This result covers aperture control and restoration. Video recording, simultaneous HDMI capture and sustained preview performance need separate checks on the intended setup.

An end-to-end pass requires the physical phone to read the actual camera's model and current aperture, move one supported aperture step, confirm the result by reading the camera, restore the original value and confirm it again. The camera must be idle. Recording is always a separate, intentional action. A network simulator can exercise the interface and the wire protocol but cannot establish this hardware result.

## First connection

1. Put the ZV-E10 II in Movie, select A or M and attach a lens with adjustable aperture. Stop recording and close other camera remotes, including Creators’ App. Keep HDMI connected if you want to see the changes on your capture card.
2. In **MENU > Network > Wi-Fi**, turn **Wi-Fi Connect** off for a direct session. Under **Network > Cnct./Remote Sht. > Remote Shoot Function**, turn **Remote Shooting** on. Choose **Wi-Fi Direct Info. > OK** and keep the name and password on the camera display.
3. In **iPhone Settings > Wi-Fi**, join that network using the displayed password. Stay connected even if iOS reports no internet. Open Camera Deck, tap **Connect Camera** and allow **Local Network**. The app uses the Wi-Fi gateway. If detection fails, open **Connection options** and enter the **Router** address from iOS Wi-Fi details.
4. Compare the live image, camera model, battery and current exposure to the physical camera. Tap **Check aperture control > Run Check**. Keep the camera idle and connected. The green check requires two camera readbacks. If interrupted, check the original aperture shown on the phone and restore it manually if necessary. The latest result stays available in **Camera settings** or in **Connection help** on the welcome screen.
5. Use the sliders, plus/minus buttons and mode picker. **Camera settings** includes white balance, focus mode, frame rate and stabilization when offered by the camera. **Presets** saves the active exposure values and white balance. A preset stops on the first unsupported change. Earlier changes can remain applied.
6. Use **Camera settings > Disconnect Camera** before leaving the network. During standby the app requests dial priority when the body offers it and releases its own claim on a normal disconnect. If the connection is lost, check the camera's dial priority and recording status. The app never replays a pending change after a reconnect.

Sony documents the [camera menu](https://helpguide.sony.net/ilc/2430/v1/en/contents/0903_pc_remote_function.html), [iPhone Wi-Fi Direct setup](https://helpguide.sony.net/promobile/mc/v1/en/contents/connecting_wi-fi_fx3.html) and [HDMI with independent control](https://helpguide.sony.net/promobile/mc/v1/en/contents/connecting_hdmi_uvc.html). For comparison, Sony lists [Monitor & Control support](https://helpguide.sony.net/promobile/mc/v1/en/contents/supported_camera.html) for this camera from firmware 1.02. That support describes Sony’s own app.

### If a control is unavailable

If the connection fails, confirm that the iPhone stayed on the camera's network and allow Local Network in iPhone Settings for Camera Deck. Close the camera menu after the connection is established. If another remote has control, disconnect it and tap **Enable remote controls** when the camera is idle.

For aperture, use A or M. For shutter speed, use S or M. In M, try **Auto** beside ISO to enable exposure compensation. The available choices come from the camera. After switching exposure modes, Camera Deck waits 500 ms before reading the new choices and sending the next adjustment. Changes within the same mode skip that delay.

If you switch apps, Camera Deck releases its session and tries to reconnect to the same body when you return. **Disconnect Camera** ends the session until you ask to connect again. A missing preview can be retried independently of the controls.

### Recording

The ZV-E10 II uses separate start and stop requests in this build. Each tap checks the current state, sends one request, then waits for a camera readback. The red **REC** badge follows the camera’s reported state in both viewfinder sizes. After a reconnect during a take, **Stop** stays available when the camera offers this command. Exposure controls can remain locked until standby.

Disconnecting never sends a stop request. If the link drops, verify recording on the camera itself. Before using remote recording for a shoot, make a short test clip and confirm that the camera starts, keeps recording, stops and saves the clip. The aperture check does not test recording or create media.

### When the camera asks for access authentication

Leave authentication enabled. Choose **Connection options** and turn on **Use access authentication**. For both devices on the same router choose **Shared Wi-Fi**, then enter the camera's address from **Network > Wi-Fi > Display Wi-Fi Info.**

Tap **Read camera fingerprint**. Compare the full fingerprint against **Network > Network Option > Access Authen. Info** on the camera before confirming. Enter the user and password on the phone. Authentication uses a verified SSH connection, with no fallback to an unverified key. The app does not persist the password. Wi-Fi Direct uses the camera's own Wi-Fi password in Settings and normally needs no separate sign-in.

## Native build

Use an Apple silicon Mac, Xcode, XcodeGen, Go 1.26 or later and a development team with a profile covering the phone. The iOS 17+ app is a separate SwiftUI target. It shares the Mac USB driver's setting validation and property decoder. Both video and control sockets run on the phone. The build includes [alpha2go v0.3.0](https://github.com/Knallli/alpha2go/tree/v0.3.0) and open source notices. It contains no Sony desktop libraries.

Run from the repository root.

```sh
mobile/scripts/test.sh
mobile/scripts/build.sh iphonesimulator
DECK_TEAM=YOUR_TEAM mobile/scripts/build.sh iphoneos
```

Set `DECK_DERIVED` to an absolute path for an external build directory. The default is `mobile/Generated/DerivedData`. Set `DECK_PROVISION=1` to let an authenticated Xcode update provisioning profiles. Install the signed `Build/Products/Release-iphoneos/CameraDeck.app` from that directory on a registered phone. Development builds expire with the signing profile or certificate.

For a local integration test, run `go run ./cmd/simcamera` from `mobile/Wire` on the Mac. Only the simulator build accepts loopback. In its connection options enter `127.0.0.1` for the simulated camera. The fixture labels its model “Sim” and sends a moving test pattern. It cannot verify a real lens. The test suite also decodes a [captured α6700 Wi-Fi property packet](https://github.com/Knallli/alpha2go/blob/v0.3.0/ptpip/testdata/a6700-9209.bin).

The phone stores presets and a random initiator ID locally. A check writes a small receipt to `Library/Application Support/CameraCheck.json` inside the app. The receipt excludes the serial number, network addresses, credentials and preview images. No camera files are read or imported.
