# Effects

**Effects** opens a panel in the place of the buttons. Its switches change what slow light does to the picture, and any of them can be on together.

## Sub-features

- `effects-panel` opens, scrolls at large text and closes with **Done**. The controls do not fade while it is open.
- `effects-look` changes the picture: red shift, headlight and split colours.
- `effects-real` rests the three light effects at the real speed and says why. They come back with a slower speed.

## How to get to it (user POV)

- Tap **Effects** in the control bar, then a switch. The button is amber while anything is on.

## Driving it with drive.sh

Preconditions: the build is current.

- **Choose and keep.** Run `drive.sh test ControlsTests/testTheEffectsStayOnThroughASpeedChangeAndRestAtTheRealSpeed`. In `effects-on.png` the swinging ball is orange or blue and what moves has coloured edges.
- **Large text.** Run `drive.sh test AccessibilityTests/testTheEffectsPanel` and look at `largest-text-effects.png`.

## Gotchas

- Tapping the words beside a switch does nothing in a test. `flip` taps the switch itself.
- Only the ball swings towards the phone and away. Everything else in the drawn room has next to no red shift.
