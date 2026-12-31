# iOS listing

Paste each block into the matching field on the **iOS** version page. Shared fields are in [../README.md](../README.md).

## Version
Must match the build you choose, e.g. build 2026.12.31 (26123101) needs:
```text
2026.12.31
```

## Screenshots
The pictures below show Demo mode. After a visual change, run `tools/store_shots.sh` to take them again. Take camera pictures on a LiDAR iPhone as well and put them first, as [../README.md](../README.md#taking-the-pictures) explains. Upload the rest in filename order.
- **iPhone with Dynamic Island (medium display):** `screenshots/iphone-6.3`, 1206 × 2622. Required.
- **iPhone with Dynamic Island (large display):** `screenshots/iphone-6.9`, 1320 × 2868. Optional, if you add that size in Media Manager.
- **iPad and Apple Watch:** leave empty. The app is made for iPhone and has no Watch app.
- **iPhone Duo:** leave empty for now, because the app hasn't been tested on it. From April 2027 Apple [requires these screenshots](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications/) for any app built with the iOS 27.1 SDK or later. In portrait they are 1398 × 2034 for the outer display and 2007 × 2853 for the inner one.

## Header and search results images
Optional. Leave them empty for the first version.

## Promotional text (170 characters; can change any time without review)
```text
Wave from 4 metres away and see it two seconds later. Live on iPhone Pro models with LiDAR, with a Demo mode for every other iPhone. Free, with no ads and no account.
```

## Description (4,000 characters)
```text
Slow Light shows your room as if light travelled at 2 metres a second. Wave from 4 metres away, and the wave appears on screen two seconds later.

WHICH IPHONES
The live camera effect needs an iPhone Pro or Pro Max with a LiDAR sensor (iPhone 12 Pro or later). Every other iPhone gets Demo mode: the same effect in a drawn room, without the camera.

HOW IT WORKS
Light takes time to reach you, and light from further away takes longer. The app measures how far away everything is and shows each part of the picture late by that much. A hand close to the iPhone lags a little. Someone across the room lags by seconds.

TRY IT
• Prop up your iPhone, stand 4 metres away and wave
• Set the speed of light between 1 and 20 metres a second, or back to real
• Send a pulse and watch a flash of light cross the room and return
• Turn on the delay map to see how old each part of the picture is, in seconds
• Record a clip and save it to Photos

GOOD TO KNOW
• The picture fills in from near to far at first, because the light has not arrived yet
• Everything beyond 5 metres is treated as 5 metres away
• Glass, mirrors and very dark surfaces may look wrong, because LiDAR cannot measure them well
• Clips have no sound
• The app shows a finite light delay and nothing else. It leaves out every other effect that such slow light would have

No ads. No in-app purchases. No account. Works entirely offline. The camera picture stays on your iPhone unless you save or share a clip.

Concept by AieatAssam.
```

## Keywords (100 bytes)
```text
lidar,camera,delay,depth,video,effect,time,lag,past,record,clip,room,speed,optics,experiment
```

## Support URL
```text
https://github.com/AieatAssam/slow-light/blob/main/store/SUPPORT.md
```

## Marketing URL
Leave empty.

## Copyright
```text
2026 AieatAssam
```

## What's New
Not asked for the first version. For updates, list what changed in plain words.

## App Review information
- **Sign-in required:** untick it. The app has no accounts.
- **Contact:** your own name, phone number and email. Only Apple sees these. Don't save them in this repo.
- **Notes:**
```text
Slow Light shows the live camera view with a finite light delay: the further away something is, the later it appears. It needs no account, sign-in, purchase or internet connection, and it collects no data.

The live camera effect needs an iPhone with a LiDAR sensor (iPhone 12 Pro or a later Pro model). On any other device, please use Demo mode. It runs the same effect in a drawn room and does not use the camera.

To reach Demo mode:
- On a device without LiDAR, the app opens on a screen titled "This iPhone has no depth camera". Tap "Try the demo".
- On a LiDAR iPhone, tap "Try the demo" on the first instructions. Later, tap the screen to show the controls and tap "Demo".
- If camera access is declined, the screen that follows also has "Try the demo".

To test the live view: prop up the iPhone, allow camera access, stand about 4 metres away and wave. The wave appears about two seconds later. The picture is dark for the first moments and fills in from near to far. That is the effect, not a fault.

A still room looks normal. Tap "Pulse" to see a flash cross the room, or tap "Delay map" to see how old each part of the picture is.

The app has no networking code. The camera picture is processed on the device and is not stored unless you record a clip. Photos access is add-only and is asked for the first time a recorded clip is saved. If it is declined, the clip stays in the app until the user deletes it or allows access, and the app offers it again each time it is opened. It can be shared from there. Clips have no sound, and the microphone is never used.
```

## Release
Choose **Manually release this version** for the first one, so you decide the moment it goes live.

## TestFlight test information
Beta description:
```text
Slow Light shows your camera view with a finite light delay, so things further away appear later. The live view needs an iPhone Pro with LiDAR. Other iPhones get Demo mode. It works offline and collects no data.
```
What to test:
```text
Please prop up your iPhone, wave from 4 metres away, try the speed slider, the pulse and the delay map, and record a clip. Tell us about anything that stutters, looks wrong or gets hot, and which iPhone you used.
```
