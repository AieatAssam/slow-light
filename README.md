# Slow Light

Slow Light is a camera app for iPhone and iPad that shows the room as if light travelled at about 2 metres a second. Each part of the picture shows the past, and things further away appear later. Wave from 4 metres away and you see it two seconds later.

The live camera view needs a LiDAR sensor and iOS 17 or later: an iPhone Pro or Pro Max from the iPhone 12 Pro on, or an iPad Pro from 2020 on. Every other device gets Demo mode, which shows the same effect in a drawn room.

The app shows a finite light delay. You can add three light effects to it, which are simplified and exaggerated. It is not a relativity simulator: it leaves out aberration, length contraction and time dilation.

| Demo mode, 2 metres a second | Demo mode, a pulse crossing the room |
|---|---|
| ![The drawn room in Demo mode. The clock on the far wall shows an earlier time than the clock on the desk.](store/app-store/screenshots/iphone-6.3/01-room.jpg) | ![The drawn room in Demo mode. A flash lights the sofa and a waving figure, but not the wall behind them.](store/app-store/screenshots/iphone-6.3/02-pulse.jpg) |

Both pictures show Demo mode. The two clocks run in step, so the difference between them is the light delay.

## How to use

- **Start:** prop up the iPhone, stand 4 metres away and wave. The picture fills in from near to far as the light arrives.
- **Speed of light:** drag the slider between 1 and 20 metres a second, or to Real for no delay. Words beside it name something about as fast.
- **Pulse:** a still room looks normal. This button sends a flash from the phone so that you can watch it cross the room and return. Touch and hold a place on the picture to send the flash from there.
- **Effects:** opens four switches. All are off when the app starts.
  - **Delay map** tints the picture by age, with a legend in seconds.
  - **Red shift** shifts the colour of things towards red as they move away and towards blue as they come closer.
  - **Headlight** darkens things as they move away and brightens them as they come closer.
  - **Split colours** lets red light outrun blue, so what moves gets coloured edges.
- **Try this:** lists seven experiments. Choose one, and the app applies its settings and shows its instruction.
- **Freeze:** holds the moment. Change the speed or the effects to see the same moment in another way.
- **Photo:** saves the picture to Photos, also during a recording or over a frozen moment.
- **Record:** saves a clip to Photos, without sound.
- **Timer:** waits 3 or 10 seconds before a photo or a recording. The phone ticks each second and plays a higher sound at the end, unless it is on silent.
- **Kept files:** if you refuse access to Photos, the app keeps the photo or clip so that you can share it, keep it for later or delete it. If the app ends in the middle of a recording, it saves the part before that when you next open it.
- **Demo:** switches to the drawn room. **Camera** switches back.
- **1×, 2× and Front:** choose the camera. 2× shows the middle of the back camera's picture twice as large. The other lenses on the back have no depth sensor that matches their picture, so the app does not use them. The front camera shows a mirror image, and its depth is best within about 2 metres.
- **Move:** turn the iPhone slowly. Places whose light has not reached the new view stay dark.

Everything stays on your device. The app has no ads, purchases, accounts, analytics or network use.

## Download and install

There is no download yet, because the app has not been tested on an iPhone. Until then, build it [from source](#run-from-source). Releases will have an unsigned IPA for sideloading, which you sign before installation.

A separate release job builds a signed app for TestFlight when the Apple signing and App Store Connect credentials are configured.

## Run from source

You need a Mac with Xcode 27 and its Metal toolchain. If the toolchain is missing, install it:

```sh
xcodebuild -downloadComponent MetalToolchain
```

Open `SlowLight.xcodeproj`, choose an iPhone simulator and press Run. The simulator has no LiDAR sensor, so the app opens on a screen that says **This iPhone has no depth camera** (or iPad). Tap **Try the demo** there.

### Put it on your iPhone

1. Open `SlowLight.xcodeproj` in Xcode.
2. Under **Signing & Capabilities**, choose your team. Don't commit that change.
3. Plug in the iPhone, choose it at the top of the window and press Run.

To build a signed app from the command line instead, run `sh tools/ios_signed.sh`. It finds your team through the Apple Development certificate in your keychain. Add `--refresh` when the provisioning profile is missing or expired.

For an App Store build, run `sh tools/store_build.sh ios PROFILE` with the App Store provisioning profile, and the signing certificate in your keychain. You get `build/store/slowlight.ipa`.

## Releases

Every push to `main` runs the tests and builds the app, but publishes no download. To publish a release, push a version tag. Versions are `vYYYY.M.D.N`, where N restarts each day. After a TestFlight upload from `main`, the workflow tags the commit with its version, without a release. The `testflight` job needs these repository secrets: `APPLE_CERTS_P12`, `APPLE_CERTS_PASSWORD`, `APPLE_IOS_PROFILE`, `ASC_KEY_P8`, `ASC_KEY_ID` and `ASC_ISSUER_ID`. [store/README.md](store/README.md) says what goes in each, and holds everything for the App Store page.

`tools/bump_version.sh` writes the version into the Xcode project. The workflow runs it with the release version. Without a version, it uses today's date and the next N.

## Tests

`sh tools/verify.sh` runs the unit and UI tests in an iPhone simulator. It picks an installed one, or you can name one with `SIMULATOR_UDID`. It fails if either test target runs nothing. The UI tests include Apple's accessibility audit of each screen.

`tools/store_shots.sh` takes the App Store pictures in Demo mode, in simulators it creates and deletes.

[docs/DESIGN.md](docs/DESIGN.md) describes how the app works, and [docs/RATIONALE.md](docs/RATIONALE.md) explains why.

## Licence

Copyright 2026 AieatAssam. Free to use, change and share under the [Apache License 2.0](LICENSE).

## Credits

Concept by AieatAssam.
