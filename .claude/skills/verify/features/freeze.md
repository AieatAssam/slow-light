# Freeze

**Freeze** holds the moment. The slider and the effects still change how it looks, because the history behind it is held, not the picture.

## Sub-features

- `freeze-hold` stops the room and says so. No countdown shows, whatever the speed.
- `freeze-again` draws the held moment at another speed or with other effects.
- `freeze-off` is when it cannot be used: while the picture fills and while recording. **Pulse** and **Record** rest while frozen.

## How to get to it (user POV)

- Tap **Freeze** in the control bar. It becomes **Unfreeze**.

## Driving it with drive.sh

Preconditions: the build is current.

- **Hold and change.** Run `drive.sh test ControlsTests/testAFrozenMomentStaysWhileTheSpeedChanges`. `frozen-1.png` and `frozen-2-seconds-later.png` show the same clocks. In `frozen-slower.png` the far clock is earlier and the near one has hardly moved.

## Gotchas

- Going on starts from an empty history, so the picture fills again.
