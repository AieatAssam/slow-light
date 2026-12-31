# Things to try

**Try this** opens a list of experiments. Choosing one applies its settings and leaves its instruction over the picture.

## Sub-features

- `experiments-list` scrolls, and closes with **Done** or with a choice.
- `experiments-choose` sets the speed, the effects and the delay map, and lets go of a held moment.
- `experiments-instruction` stays when the controls fade, until its cross is tapped.

## How to get to it (user POV)

- Tap **Try this** in the control bar, then a title.

## Driving it with drive.sh

Preconditions: the build is current.

- **Choose.** Run `drive.sh test ControlsTests/testAnExperimentSetsTheSceneAndItsInstructionStaysUntilDismissed`. `experiment.png` shows the instruction and the swinging ball in orange or blue.
- **Large text.** Run `drive.sh test AccessibilityTests/testTheExperiments` and look at `largest-text-experiments.png`.

## Gotchas

- The demo room shows other words than the camera does. Launch with `-cameraFeed drawn` to see those for the camera.
- An audit scrolls the list, so its own picture may not show the end of it.
