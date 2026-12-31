# Slow Light verification map

Read this index, then use the matching feature file.

## Before you drive

- Set `SIMULATOR_UDID` to one iPhone simulator that nobody else is using.
- Run `.claude/skills/verify/drive.sh build`, then `launch`, then `doctor`. Every line of `doctor` must start with `ok`.
- `drive.sh` below means `.claude/skills/verify/drive.sh`, run from the project root.

## Proof

- Look at the pictures in `build/evidence/<class>-<method>/`.
- Name the feature ID and the test in your report.
- If a path cannot be reached, report the command you tried and what was missing. Do not count another path as proof of it.

## Features

- [Demo mode and first run](./demo-and-first-run.md): every way into the drawn room, and the first instructions.
- [Speed of light](./speed.md): the slider, the countdown and the real speed.
- [Pulse](./pulse.md): the flash that crosses the room.
- [Freeze](./freeze.md): a held moment, seen again at other speeds.
- [Effects](./effects.md): the panel, the red shift, the headlight and the split colours.
- [Delay map](./delay-map.md): the tint and its key.
- [Things to try](./experiments.md): a list of experiments with their settings and instructions.
- [Photo](./photo.md): a picture in Photos, and one that Photos refused.
- [Recording](./recording.md): saving a clip, and keeping one that Photos refused.
