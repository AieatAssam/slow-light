# Delay map

**Delay map** tints the picture by how late each part is, and shows a key in seconds.

## Sub-features

- `map-toggle` turns the tint and the key on and off.
- `map-key` follows the speed.

## How to get to it (user POV)

- Tap **Effects** in the control bar and switch **Delay map** on. **Done** brings the buttons back, and the tint stays.

## Driving it with drive.sh

Preconditions: the build is current.

- **Tint and key.** Run `drive.sh test ControlsTests/testTheDelayMapHasALegendInSeconds`. In `delay-map.png` the near clock is orange, the far wall is blue, and the key goes from "now" to "2.5 s late". At the real speed the key says there is no delay.

## Gotchas

- The key has one accessibility element. Its value is "Yellow is no delay, blue is 2.5 seconds late".
- The black television stays black. It gives no depth, as real black glass does.
