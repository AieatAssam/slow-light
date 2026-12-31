# Demo mode and first run

A person without a LiDAR iPhone, or without camera access, sees the light delay in a drawn room. A person with one gets three lines of instructions the first time.

## Sub-features

- `demo-unsupported` offers the demo on an iPhone without a depth camera.
- `demo-denied` offers the demo, and Settings, when camera access is refused.
- `demo-switch` changes between the demo and the camera from the control bar.
- `first-run` shows the instructions once, over the live picture.

## How to get to it (user POV)

- Tap **Try the demo** on "This iPhone has no depth camera", "Slow Light needs the camera", "The camera stopped" or the first instructions.
- Tap **Demo** in the control bar of the live view. **Camera** goes back.

- "The camera stopped" also has **Try again**. Leaving the app and coming back tries once too.

## Driving it with drive.sh

Preconditions: the build is current.

- **No depth camera.** Run `drive.sh test LaunchTests/testAnIPhoneWithoutDepthCameraOffersTheDemo`. `unsupported.png` shows the message, and `filling.png` shows the room filling from near to far with a countdown.
- **Camera refused.** Run `drive.sh test LaunchTests/testARefusedCameraOffersSettingsAndTheDemo`. The message has **Open Settings**, and **Camera** in the demo leads back to it.
- **First run and switching.** Run `drive.sh test LaunchTests/testTheInstructionsAreShownOnce`. `first-run.png` shows the three lines over the picture. The second launch goes straight to the controls.
- **By hand.** Run `drive.sh launch -source demo -controls pinned`, wait 4 seconds and run `drive.sh shot demo`. The caption says how far behind the far clock looks, and the hands of the two clocks differ by that much. One turn takes 8 seconds.

## Gotchas

- Without arguments the simulator always shows "This iPhone has no depth camera". That is right.
- The instructions appear for the camera only, never for the demo. Use `-capability lidar -camera granted -cameraFeed drawn -fresh YES`.
- The real camera question is a system alert. Only `testTheCameraQuestionLeadsToTheCameraOrTheDemo` answers it.
