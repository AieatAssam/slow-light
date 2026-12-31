# Speed of light

The slider sets how fast light travels, between 1 and 20 metres a second, or real. A slower speed makes everything later.

## Sub-features

- `speed-range` reaches 1 m/s, 20 m/s and Real.
- `speed-countdown` counts down until light from 5 metres has arrived.
- `speed-real` shows the room with no delay and switches **Pulse** off.

## How to get to it (user POV)

- Drag the slider in the control bar. If the bar has faded, tap the picture first.
- With VoiceOver, swipe up or down on "Speed of light" for 1, 2, 3, 5, 10, 20 and Real.

## Driving it with drive.sh

Preconditions: the build is current.

- **Both ends.** Run `drive.sh test ControlsTests/testTheSpeedReachesBothEndsAndRealStopsThePulse`. Compare `speed-1.png`, `speed-20.png` and `speed-real.png`: the two clocks differ by about 4 seconds, 0.2 seconds and nothing.
- **Controls fade.** Run `drive.sh test ControlsTests/testTheControlsFadeAndATapBringsThemBack`.

## Gotchas

- A slow drag stops short by a varying amount. Read the slider's value; never assume where it landed.
- After a change to a slower speed the picture has dark parts until the countdown ends.
