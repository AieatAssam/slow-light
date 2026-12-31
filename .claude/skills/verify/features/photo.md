# Photo

**Photo** saves the picture on the screen to Photos, without the controls. It works while recording and over a held moment.

## Sub-features

- `photo-save` blinks white, saves and says "Saved to Photos".
- `photo-frozen` photographs the held moment as it looks at that speed.
- `photo-timer` waits 3 or 10 seconds before a photo or a recording. The pressed button cancels.
- `photo-timer-sound` ticks with each number and plays a higher sound at the end, for whoever is in the picture.
- `photo-refused` keeps a refused photo, also across a launch, and offers to share it. During a recording the offer waits until it is over.

## How to get to it (user POV)

- Tap **Photo** in the control bar.
- Tap **Timer** first, one time for 3 seconds and two times for 10.

## Driving it with drive.sh

Preconditions: the build is current.

- **Save.** Run `drive.sh test ControlsTests/testAPhotoIsSavedToPhotosAlsoOfAHeldMoment`. `drive.sh files` lists no photo afterwards.
- **Refuse.** Run `drive.sh test ControlsTests/testARefusedPhotoWaitsUntilTheRecordingIsOver`. The clip is offered first and the photo after it. In `photo-kept-while-recording.png` the button that stops the recording is still there, and `photo-refused.png` shows the panel after the next launch.

- **Timer.** Run `drive.sh test ControlsTests/testTheSelfTimerCountsDownAndCanBeCancelled`. The unit suite `SelfTimerTests` counts the sounds.

## Gotchas

- The save test answers the real Photos question and leaves photos in the simulator's Photos.
- The blink lasts 0.4 seconds, so a kept picture seldom shows it.
- The simulator has no silent switch. Whether the timer obeys it, and can be heard from 4 metres, needs a phone.
