# Diaa Remote for iPhone and iPad

Open **DiaaRemote.xcodeproj** in Xcode 26. The project targets iOS and iPadOS 17 or later, including iPhone 11. It automatically includes the files under App and uses Swift 5 language mode. The app has no package or JIT dependency.

## Local build and checks

From this folder on the Mac run

```sh
bash check-mac.sh 2>&1 | tee check-mac.log
```

The script runs the Swift host suite with Python 3, validates the app plist and builds an unsigned Release device app. Set `DIAA_CHECK_SIMULATOR=1` if an iOS Simulator build would help diagnose a specific issue. Xcode and host build products stay under `build/`. GitHub Actions packages the unsigned Release build as an IPA artifact. Installation requires your own signing or sideloading setup. Bluetooth LE acceptance requires physical hardware.

## First connection

1. On the parked car, open DiaaTool → Remote. Enable the receiver and the chosen transport. Bluetooth LE is separate from classic Bluetooth.
2. Allow local network or Bluetooth access when requested. In LiveContainer, check the host's permissions as well. Select the car found through Bonjour or enter the address shown in the car's Remote tab.
3. For Wi-Fi, compare the **entire** SHA-256 certificate fingerprint with the Remote tab, ignoring colons and case. The preview link closes while you compare. After confirmation the client reconnects and checks the same car ID and certificate before sending a code. For BLE, tap **Pair new device** on the car first, scan, select the car, accept the system pairing prompt if shown and enter the six digits. From DiaaTool 5.93.3, BLE has 60 seconds to sign in.
4. Both links use the same saved identity. When the car and phone share a reachable local network, the app can switch from Bluetooth to Wi-Fi automatically. It checks the car ID and certificate, signs in with the saved key and waits for pending commands before switching. If the probe fails, Bluetooth stays connected. You can also select a nearby car or enter its address manually. A manual first Wi-Fi connection may ask you to verify the certificate. If a saved key is rejected, check the paired device on the car. Forget while connected revokes the device on the car. Offline removal affects only this phone or tablet.
5. The car's permissions govern which pages are available. Settings controls theme, automatic login, status strip, codec, pointer shortcuts, charging notices and session log sharing.

## Features

| Page | Wi-Fi | Bluetooth LE |
| --- | --- | --- |
| Control center and status | Grouped library, SVG icons, search, pins, state selection, sliders, steppers and live readings | Six items per page. Only the open panel receives updates. A command pauses unrelated transfers until the car replies or the request times out. |
| Screen | Live preview, tap to open full-screen controls, H.264 / HEVC, adaptive or fixed quality, ten touches, scroll, keyboard, navigation, media, volume and display power | Requires Wi-Fi |
| Cameras | Receiver-provided list with live views, two-finger zoom, pan, reset, quality controls and stream statistics | Hidden |
| Companion | Clipboard, bidirectional file transfer, APK staging, screen and camera capture, DVR imports, a local library and Files or Photos export | Clipboard and local library |
| Trips | Period and date filters, totals, loaded-page CSV, distance chart, interactive route map, notes, range, places, costs and recording settings | Same |
| Automations | Browse, search, create disabled drafts, duplicate, edit, compiler check, enable, completion, rearm and delete | Same |
| Diagnostics | The car's own answer, fault codes in plain words with their likely cause, next step and how they stand to earlier reads, control units, battery cells live, tyres, engine gauges and self-tests, the front motor and high voltage live, service, consumption and head unit. Read only | The answer and the fault codes, in short |
| Charging | Battery, limit, pause, resume, margin, one-time and daily windows, events and end notices | Live readings and notices only while viewing Battery |
| Logs | Activity pages, warning snapshot, local session, filters, copy, recording settings, confirmed snapshot clearing | Same |
| Maintenance | Confirm restart, car-side preflight and identity verification after reconnect | Same if receiver permits |

The editor uses the car's validation, including restrictions on shell and custom-command scripts. A slider commits on release. CSV includes the loaded, filtered rows. The chart covers up to 24 drives. Control and status changes are coalesced over 35 ms. Pairing credentials are saved in a protected file in app storage and excluded from backups. Pair again if you previously saved a car in the Keychain. The connection log is bounded and held in memory. Local notices need a live session. The app closes its connection in the background and attempts to restore it on return. There is no background monitoring service. Reconnection does not replay changes, restart commands or touch events.

Open **Companion** to send plain-text clipboard entries, pick files and APKs, and capture media. A queued clipboard entry is replaced by the next entry for the same target and survives disconnects while the sender's process is alive. The receiving Apple app applies it to the pasteboard on foreground connection. The head unit's **Remote → Companion** card sends clipboard text and files to paired devices. It also sets the receive folder, presents Android's APK approval and lets you select the DVR folder. On the tested BYD USB volume, select **Recorder** to include Normal and Event clips. Wi-Fi transfers run with bounded binary chunks and save received files inside Diaa Remote.

Copied locations reach the car clipboard immediately and offer to open Google Maps from a timed bubble. Set its duration with **Map prompt** under **Remote → Companion**. Use **Send as .txt** in Diaa Remote or **Send text file** on the car to save typed text as UTF-8 on the receiving device over Wi-Fi or BLE. The car uses its configured receive folder. Diaa Remote saves received text files in its app library.

## Validation and remaining acceptance

On Windows with Swift installed run `python Tests/host.py`. The test harness parses all Swift files, compiles the production wire, icon, route, queue and chart logic, and exercises the session with in-memory substitutes for Apple services. On Windows it substitutes a test value for CryptoKit. On macOS it compiles the production HMAC operation. Both hosts exercise the Bluetooth delegate and write queue against a simulated peripheral. The optional `python Tests/hello.py CAR_HOST` reads one unauthenticated TLS greeting.

Windows checks covered fragmented messages and media, invalid lengths, 20,000 deterministic wire and Annex B mutations, 5,000 SVG mutations, 1,000 varying-MTU queue runs, priority and capacity, permission gating, watch deduplication, update bursts, certificate substitution, BLE-first pairing, request routing and restart identity changes. Additional regressions cover late stream replies, interrupted writes, actual retry dispatch, missing restart identity, loss of the welcome packet after pairing, radio power cycles, pairing persistence and storage failure recovery, changed settings, 12 touch layouts and 126 SVG paths exported from the Android control library. Host tests also simulate duplicate connection callbacks, a hotspot change during an address lookup, delayed discovery, command completion during handoff and cancellation of idle monitors. These checks do not measure over-the-air Bluetooth throughput.

Before relying on the app, check the following on Apple hardware.

- Run the Mac build. Check both themes, narrow split view, keyboard, rotation, status strip and Dynamic Type.
- Confirm LiveContainer can supply local network, Bluetooth and notification access. Verify the saved identity survives reopening. Check incorrect codes, certificate mismatch, offline removal and revocation.
- On Wi-Fi, verify orientation, letterboxing, touch alignment, mouse, quality changes, decoder recovery and camera switching. Check camera pinch and pan, open and close the screen controls, then leave the Screen page and confirm the stream stops on the car.
- Disable Wi-Fi on the iPad, connect via BLE, confirm the screen offers a Wi-Fi connection, and load a large panel. Re-enable Wi-Fi and reconnect.
- Compare live figures, routes and schedules against the head unit. Check script validation on a disabled draft. Test interrupt and reconnect without repeating a command. Confirm changes on the car before retrying after a timeout.
- Restart and log clearing are real actions. Only exercise them when intentionally requested.
