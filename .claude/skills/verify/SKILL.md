---
name: verify
description: Drive the Slow Light iPhone app in the iOS Simulator and capture proof that a change works. Use after any change to its screens, controls, picture, recording or first run, and before you say such a change is done.
---

# Verify Slow Light

Slow Light is an iPhone app. A person touches its screen and nothing else, so proof is a picture of the screen plus the state behind it. The simulator has no LiDAR camera. Launch arguments, compiled into Debug builds only, put the drawn demo room or a stand-in camera in its place.

`drive.sh` in this folder does every step. Run it from the project root with one simulator named by UDID:

```sh
xcrun simctl list devices available
export SIMULATOR_UDID=<udid>
```

If `xcrun` says it cannot find `simctl`, also run `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`.

Use a simulator that no other agent is using. The app has one bundle ID, so two runs in one simulator replace each other's app and clips. Two runs in one checkout also share `build/dd`. Run one at a time.

## Launch

```sh
.claude/skills/verify/drive.sh build
.claude/skills/verify/drive.sh launch -source demo -controls pinned -fresh YES
```

`build` needs Xcode 27 with its Metal toolchain. `launch` boots the simulator if needed, installs the build and starts it. It works on an empty simulator, because the app has no accounts or seed data. The app is ready when the countdown "Light from 5 m arrives in ..." has gone, 2.5 seconds after the first frame.

| Argument | Effect |
|---|---|
| `-source demo` | Opens in the demo room |
| `-controls pinned` | Stops the controls from fading after 3 seconds. A number, as in `-controls 10`, makes them wait that many seconds |
| `-fresh YES` | Forgets the first run and deletes waiting clips and photos |
| `-effects redShift,headlight,splitColours` | Turns on any of the three light effects |
| `-freeze 1` | Stops time in the drawn room after so many seconds, for a check that needs it to stand still |
| `-capability lidar`, `-capability none` | Says whether the phone has a depth camera |
| `-camera granted`, `denied` or `undecided` | Stands in for the camera permission |
| `-cameraFeed drawn` | Lets the drawn room stand in for camera pictures |
| `-thermal serious`, `-thermal critical` | Stands in for a hot phone |
| `-photos denied` | Refuses access to Photos |
| `-photos failing` | Lets Photos fail the first time |

`SlowLight/App/SystemServices.swift` holds the full list.

## Doctor

```sh
.claude/skills/verify/drive.sh doctor
```

It changes nothing. It checks that the simulator is booted, that the build is newer than the source, that the installed app is that build, and that the app is running. It exits 1 and names the command to run when something is missing. Run it first when anything looks wrong.

## Drive

The UI tests are the driver. They tap and drag through XCUITest and find controls by accessibility label. Run one method or a whole class:

```sh
.claude/skills/verify/drive.sh test ControlsTests/testThePulseCrossesTheRoomAndEnds
```

The command launches the app itself, with the arguments in the test. It runs the last build, so run `build` after you edit a test or the app. For behaviour no test covers, add a method to the matching class in `SlowLightUITests/`. `AppTestCase` has the helpers: `launch`, `drag` for the speed slider, `hasValue` and `keepScreenshot`.

| Control | How a test finds it |
|---|---|
| Speed slider | identifier `speed`. Its value reads "2 metres per second, a brisk walk" |
| Buttons | `Pulse`, `Photo`, `Effects`, `Done`, `Record`, `Stop recording`, `Freeze`, `Unfreeze`, `Try this`, `Self-timer`, `Cancel`, `Demo`, `Camera`, `Start`, `Try the demo`, `Try again`, `Open Settings`, `Share the clip`, `Keep it for later`, `Delete the clip`, and the same for `the photo` |
| Switches in the Effects panel | `Delay map`, `Red shift`, `Headlight`, `Split colours`, as `app.switches`. `openEffects` and `flip` in `AppTestCase` use them |
| Countdown | static text `countdown`, only while the picture fills |
| Things to try | buttons in the panel that `Try this` opens, by title, such as `Race the light` |
| Instruction of an experiment | static text `experiment`, closed with `Close the instruction` |
| Number of the self-timer | static text `timer`. Its value is the seconds left |
| Words over a held moment | static text `frozen` |
| Delay map key | identifier `legend` |
| Picture | identifier `picture` |

To look around by hand, use `launch` and then `shot`.

[features/README.md](features/README.md) maps each feature to its tests.

## Evidence

Everything goes to `build/evidence/`, which Git ignores. `tools/verify.sh` leaves that folder alone.

- `test` leaves `build/evidence/<class>-<method>/` with every picture the test kept, plus the result bundle and the log.
- `shot NAME` saves `build/evidence/NAME.png`.
- `files` lists the clips and photos the app holds. Each stays there until it is in Photos or deleted.

Look at the pictures. A passing test proves that a button exists, not that the room looks right. For a change to a control, keep a picture before and after the tap. For recording, also check the side effect with `files`.

The launch arguments change what the app is told about the phone, not what it does. They do not prove ARKit, real depth, heat, frame rate or the real Photos refusal. Those need a phone.

## Clean up

```sh
.claude/skills/verify/drive.sh clean
```

It stops the app, and shuts the simulator down only if `drive.sh` booted it. It keeps `build/evidence/`.

## The whole suite

`SIMULATOR_UDID=<udid> sh tools/verify.sh` runs every unit and UI test. `tools/store_shots.sh` retakes the App Store pictures in simulators of its own.
