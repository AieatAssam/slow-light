# Pulse

**Pulse** sends a virtual flash from the phone. The flash lights things when its light has gone out and come back, so a person sees it cross the room.

## Sub-features

- `pulse-cross` lights near things first and the far wall last.
- `pulse-reach` says how far away the flash lights things.
- `pulse-reduce-motion` tints instead of flashing when Reduce Motion is on.

## How to get to it (user POV)

- Tap **Pulse** in the control bar. It is off at the real speed.

## Driving it with drive.sh

Preconditions: the build is current.

- **Cross the room.** Run `drive.sh test ControlsTests/testThePulseCrossesTheRoomAndEnds`. `pulse-1.png` to `pulse-3.png` are a second apart, and the light moves from the ball and the cat to the figure and the plant. **Pulse** is amber while it runs, and white after.
- **Reduce Motion.** Run `xcrun simctl spawn $SIMULATOR_UDID defaults write com.apple.Accessibility ReduceMotionEnabled -bool true`, and then the same test. The band is a dim tint and nothing turns white. Set it back to `false` afterwards.

## Gotchas

- At 2 m/s the flash is over in 5 seconds. The test uses 1 m/s to leave time for pictures.
- In the first seconds nothing in view is near enough to light up. The line above the bar says how far the flash has come.
