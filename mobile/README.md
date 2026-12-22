# Camera Deck for iPhone

On first launch, tap **Continue** to open camera setup or resume automatic connection to your saved Sony. To see the introduction again, choose **Connection help (?) → About Camera Deck** or **Camera settings → About Camera Deck**.

## What you can do

Frame a shot with the live preview, then use the sliders to adjust aperture, shutter speed, ISO and brightness. Tap plus or minus to move one supported step. Save a preset for a recurring shoot. The Sony determines which controls are available in each mode. Recording starts only when you tap **Record**.

Tap any numbered step for the full Sony menu path. The IP address, fingerprint and sign-in screens show the paths automatically. Tap your saved camera under **Home Wi-Fi** to open **Manage Camera**.

The app opens in **Night**. Change to **Light** or follow **System** under **Connection help (?) → Appearance** or **Camera settings → Appearance**. To find the Sony menus again, open **Connection help (?) → Find it on your Sony**.

## Direct camera control

Camera Deck talks to the Sony ZV-E10 II (ZV-E10M2) over your existing network or the Sony’s own Wi-Fi. HDMI can keep carrying video to the Cam Link. Both Macs can be off for camera control.

**Hardware check.** A user running version 1.0 (2) on an iPhone 16 Pro reported **Aperture verified** after connecting to the ZV-E10 II. This result covers aperture control and restoration. Video recording, simultaneous HDMI capture and sustained preview performance need separate checks on the intended setup.

An end-to-end pass requires the physical phone to read the actual camera's model and current aperture, move one supported aperture step, confirm the result by reading the camera, restore the original value and confirm it again. The camera must be idle. Recording is always a separate, intentional action. A network simulator can exercise the interface and the wire protocol but cannot establish this hardware result.

## Home Wi-Fi for a mounted camera

Use **Home Wi-Fi** to keep the iPhone on its usual network. Before mounting the Sony, do this once while you can see its menus. The phone and camera need to be able to reach each other on the network. A guest network that isolates devices will prevent the connection.

1. On the Sony, choose **MENU → Network → Wi-Fi → Wi-Fi Connect → On**. Use **MENU → Network → Wi-Fi → Access Point Set.** to pick your home network from a list. The other option, [WPS Push](https://helpguide.sony.net/ilc/2430/v1/en/contents/0706_access_point_wps.html), requires a button on the router. Select the same Wi-Fi name as the iPhone, enter the home Wi-Fi password on the Sony and choose **OK**. Confirm **OK** again. Leave **IP Address Setting** on **Auto** and **Priority Connection** on **On**. The Sony [remembers the network and marks it with a crown](https://helpguide.sony.net/ilc/2430/v1/en/contents/0706_access_point_manual.html).
2. Choose **MENU → Network → Cnct./Remote Sht. → Remote Shoot Function → Remote Shooting → On**. Keep access authentication enabled. Find the [camera’s IP address](https://helpguide.sony.net/ilc/2430/v1/en/contents/0706_display_wireless_lan_info.html) in **MENU → Network → Wi-Fi → Display Wi-Fi Info.**
3. In Camera Deck, select **Home Wi-Fi > Set Up Home Wi-Fi**. Enter the address and tap **Read camera fingerprint**. Allow Local Network if prompted. Under **MENU → Network → Network Option → Access Authen. Info** on the Sony, check that the whole fingerprint matches. Only then tap **Matches my camera**. For **Camera Sign-In**, read the user and password from **MENU → Network → Network Option → Access Authen. Info** on the Sony and enter them on the iPhone. The app never asks for your router password.
4. Turn on **Remember this camera** and leave **Connect on open** on for automatic sign-in. Tap **Connect Camera**. With the Sony idle in Movie A or M, run **Check aperture control**. Disconnect, shut down the camera normally, turn it back on and wait for Wi-Fi. Relaunch the app and verify it reconnects before moving the camera out of reach.

These steps use Sony’s [connection through a Wi-Fi router](https://helpguide.sony.net/promobile/mc/v1/en/contents/connecting_access_point_fx3.html). The saved camera uses one IP address. If possible, reserve that address in the router’s DHCP settings to avoid having to check the display again. If it changes, use **Manage Camera > New IP address > Connect at New Address**. The new address replaces the old one only after the camera’s fingerprint, model and settings have been checked. A different fingerprint blocks the connection before any password is sent.

When enabled, a fresh launch tries the saved address on the local Wi-Fi subnet. There is no network scan or background polling. While connected, switching apps releases control and returning resumes the session. **Disconnect Camera** or **Cancel** keeps the app idle until you connect manually or relaunch. To keep one-tap sign-in without automatic connections, turn off **Connect on open** in **Manage Camera**.

### Power between shoots

The Sony has to be powered and awake to accept a shooting connection. Closing Camera Deck releases its session and leaves the camera’s power and network settings alone. Sony documents [Cnct. while Power OFF](https://helpguide.sony.net/ilc/2430/v1/en/contents/0703_connect_while_power_off.html) for image browsing and transfers. Leave it off if you only want shooting control. The [power save timer](https://helpguide.sony.net/ilc/2430/v1/en/contents/0601B_power_save_start_time.html) has exceptions, including power through the camera’s USB port, a TV or computer connection, streaming and recording. Test with the actual HDMI capture chain before depending on sleep.

A dummy battery supplies power through the battery compartment. A switched outlet can control the supply, but remote startup after power is restored is unverified on this setup. Keep a way to reach the camera’s switch. Stop recording, wait for card activity to finish and shut down normally before switching the supply off. [Sony’s DC-C1 instructions](https://www.sony.com/electronics/support/res/manuals/5062/ac4feb2b8a6c8f395e61c1aba05cfe14/50629810M.pdf) warn that losing power during shooting can corrupt files.

## First connection

1. Put the ZV-E10 II in Movie, select A or M and attach a lens with adjustable aperture. Stop recording and close other camera remotes, including Creators’ App. Keep HDMI connected if you want to see the changes on your capture card.
2. In **MENU > Network > Wi-Fi**, turn **Wi-Fi Connect** off for a direct session. Under **MENU → Network → Cnct./Remote Sht. → Remote Shoot Function**, turn **Remote Shooting** on. Choose **MENU → Network → Cnct./Remote Sht. → Remote Shoot Function → Wi-Fi Direct Info. → OK** and keep the name and password on the camera display.
3. In **iPhone Settings > Wi-Fi**, join that network using the displayed password. Stay connected even if iOS reports no internet. Open Camera Deck, tap **Connect Camera** and allow **Local Network**. The app uses the Wi-Fi gateway. If detection fails, open **Connection options** and enter the **Router** address from iOS Wi-Fi details.
4. Compare the live image, camera model, battery and current exposure to the physical camera. Tap **Check aperture control > Run Check**. Keep the camera idle and connected. The check requires two camera readbacks. If interrupted, check the original aperture shown on the phone and restore it manually if necessary. The latest result stays available in **Camera settings** or in **Connection help** on the welcome screen.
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

Leave authentication enabled. For a direct session, choose **Camera Wi-Fi > Connection options** and turn on **Use access authentication** if required. Wi-Fi Direct normally uses the camera’s Wi-Fi password in iPhone Settings. For both devices on the same router use **Home Wi-Fi**.

Tap **Read camera fingerprint**. Compare the full fingerprint against **MENU → Network → Network Option → Access Authen. Info** on the camera before confirming. Enter the user and password on the phone. Authentication uses a verified SSH connection, with no fallback to an unverified key. Sign-in is session-only by default. If you explicitly choose to remember a home camera, its verified fingerprint, address, model and sign-in are stored as one [device-only Keychain item](https://developer.apple.com/documentation/security/ksecattraccessiblewhenunlockedthisdeviceonly) after a successful connection. This item is accessible only while the iPhone is unlocked. **Manage Camera > Forget Camera** removes the item without deleting presets or check results.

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

For the Home Wi-Fi flow, run `go run ./cmd/simcamera -home` and use the same loopback address. Compare the printed fingerprint, then sign into this local test server with `fixture` and `camera-test`. Test both one-time and saved connections. Disconnect, relaunch and verify the automatic sign-in. Stop and restart the server to change its key. The app should show the fingerprint warning with zero authentication requests on the replacement server. Forget the test camera when finished.

The phone stores presets and a random initiator ID locally. A check writes a small receipt to `Library/Application Support/CameraCheck.json` inside the app. The receipt excludes the serial number, network addresses, credentials and preview images. No camera files are read or imported.
