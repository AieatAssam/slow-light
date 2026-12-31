# Photo

**Photo** saves the picture on the screen to Photos, without the controls. It works while recording and over a held moment.

## Sub-features

- `photo-save` blinks white, saves and says "Saved to Photos".
- `photo-frozen` photographs the held moment as it looks at that speed.
- `photo-refused` keeps a refused photo, also across a launch, and offers to share it. During a recording the offer waits until it is over.

## How to get to it (user POV)

- Tap **Photo** in the control bar.

## Driving it with drive.sh

Preconditions: the build is current.

- **Save.** Run `drive.sh test ControlsTests/testAPhotoIsSavedToPhotosAlsoOfAHeldMoment`. `drive.sh files` lists no photo afterwards.
- **Refuse.** Run `drive.sh test ControlsTests/testARefusedPhotoWaitsUntilTheRecordingIsOver`. In `photo-kept-while-recording.png` the button that stops the recording is still there, and `photo-refused.png` shows the panel after the next launch.

## Gotchas

- The save test answers the real Photos question and leaves photos in the simulator's Photos.
- The blink lasts 0.4 seconds, so a kept picture seldom shows it.
