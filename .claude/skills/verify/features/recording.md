# Recording

**Record** makes a silent video of the picture and saves it to Photos. If Photos refuses it, the app keeps the clip and offers other ways out.

## Sub-features

- `record-save` records, asks for Photos access once and saves.
- `record-refused` keeps a refused clip, also across a launch, and offers it again on returning to the app.
- `record-retry` tries again when Photos failed.
- `record-cut-off` saves the part of a clip that was written before the app ended.
- `record-delete` deletes the kept clip.

## How to get to it (user POV)

- Tap **Record**, and tap the running time to stop.
- After a refusal, the panel "Your clip is not in Photos yet" has **Share the clip**, **Open Settings**, **Keep it for later** and **Delete the clip**. When Photos failed, **Try again** takes the place of **Open Settings**.

## Driving it with drive.sh

Preconditions: the build is current.

- **Save.** Run `drive.sh test ControlsTests/testAClipIsRecordedAndSavedToPhotos`. `recording.png` shows the running time and `saved.png` says "Saved to Photos". `drive.sh files` lists no dated clip, because the app deletes its copy after saving.
- **Refuse.** Run `drive.sh test ControlsTests/testAClipPhotosRefusedIsKeptAcrossALaunch`. `photos-denied.png` shows the panel. The second launch finds the clip again, and **Delete the clip** removes it.
- **Come back.** Run `drive.sh test ControlsTests/testAKeptClipIsOfferedAgainOnReturn`. `offered-again.png` shows the panel after a visit to the Home Screen.
- **Try again.** Run `drive.sh test ControlsTests/testAClipPhotosFailedToSaveCanBeTriedAgain`. `photos-failed.png` shows the button, and the second try saves.
- **Cut off.** Run `drive.sh test ControlsTests/testAClipCutOffByTheEndOfTheAppReachesPhotos`. `cut-off-clip-saved.png` says "Saved to Photos" right after the second launch.

## Gotchas

- The save test answers the real Photos question and leaves a clip in the simulator's Photos.
- `-photos denied` refuses inside the app. The real refusal, where iOS closes the app after a change in Settings, needs a phone.
- A clip has the shape of the screen: 884 x 1920 on an iPhone 17.
- `drive.sh files` lists a clip that is being recorded, or was cut off, as "Unfinished" and its start time.
- A refused clip from an earlier run brings the panel up at launch. `-fresh YES` deletes it.
