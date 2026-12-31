# Checks on a real iPhone

The simulator has no camera, no LiDAR and no heat, so these need a phone with LiDAR: an iPhone Pro, 12 Pro or later. Use the oldest you have.
Do them in order. Stop at the first of checks 1 to 4 that fails, because the later ones depend on them.

## Set up

1. Open `SlowLight.xcodeproj`, choose the SlowLight scheme and your iPhone, and pick your team under Signing & Capabilities.
2. To use a switch, choose Product > Scheme > Edit Scheme, then Run > Arguments > Arguments Passed On Launch. Add one line for each switch,
   for example `-stats YES`. Untick a line to turn it off. They work only in a Debug build that Xcode starts, not from the Home Screen.

| Switch | What it does |
|---|---|
| `-stats YES` | Shows frames a second, dropped frames, memory, heat, tracking, exposure lock and the size of the stored colour, once a second |
| `-epsBase 0.1` | Metres of slack for depth noise. 0.1 is the normal value |
| `-epsGain 1.5` | Slack for the time between two frames. 1.5 is the normal value |
| `-smoothedDepth YES` | Uses ARKit's depth averaged over time |
| `-effects redShift,headlight,splitColours` | Turns on any of the three light effects at launch |
| `-fresh YES` | Shows the first run again, and deletes a photo or clip that waits to be saved |
| `-thermal critical` | Acts as if the phone were too hot |
| `-photos denied` | Acts as if Photos had been refused |

## Phase 1: the picture

Prop the phone up, upright. Use `-stats YES`.

1. **Orientation of the picture.** Look at a room with writing in it. It is upright and not mirrored.
2. **Orientation of the depth.** Tap Effects, switch on Delay map and tap Done. Hold a hand at the left edge, then at the top. The near colour appears where the hand is.
   If it appears elsewhere, depth is turned against colour. Stop there.
3. **The delay.** At 2.0 m/s, stand 4 m away and wave. The wave appears about 2 s later. Then hold a hand 0.5 m from the phone. It lags about
   0.25 s. A second person with a stopwatch, or a film of both with another phone, is accurate enough.
4. **Depth rate and range.** Read the stats line. It shows about 30 fps, and dropped frames hardly rise. This counts frames with
   depth, not whether each depth map is new. To judge that, wave quickly with Delay map on. The colour of the hand should move as smoothly as the hand. With Delay map on, walk away from the phone.
   Note the distance at which your colour stops being steady. The app expects 5 m.
5. **Slack (`eps`).** Wave at 1 m and at 3 m.
   Dark holes in a still surface mean too little slack. Try `-epsBase 0.15`, then `0.2`. A second faint hand, or a hand that shows too early, means too much. Try `0.05`.
   Then try `-epsGain 1` and `2`, and `-smoothedDepth YES`. Write down the best values. They belong in `HitTolerance` in `MarchPlan.swift`.

## Phase 2: the app

6. **Exposure lock.** With `-stats YES`, start the app and hold still. "exposure free" becomes "exposure locked" within a few seconds, and the picture fills again once.
   Start the app again over a dark desk, wait for "exposure locked", and prop the phone up facing a bright room. Within about 3 s it measures again,
   and the picture fills once more. Pan slowly for a minute. It must not measure again.
   While recording, turn to another part of the room and rest there. It measures again only after you stop.
   Then switch a lamp on. The picture gets brighter and stays so. Check again after 10 minutes. The brightness must not step or drift.
   `configurableCaptureDeviceForPrimaryCamera` is nil without an ultra-wide camera, so exposure is never locked there (some iPads).
7. **Interruption.** Let someone call you, or open Control Center, then go to the Home Screen and come back. The picture returns, fills from near to far, and exposure locks again.
   Then hold the speed slider halfway, and leave the app with another finger. When you come back the speed is where you held it, and the controls still fade.
8. **Pulse.** Tap Pulse in a dim room. A bright shell runs from near to far. At 2.0 m/s it reaches a wall 4 m away after 4 s.
9. **Recording.** Record 10 s and open Photos. The clip is upright, silent, smooth and 10 s long, and its edges are the edges of the screen.
10. **Recording while leaving.** Start recording, and after 5 s go to the Home Screen. Come back. The clip is in Photos, or the app offers to save it.
    Then record 10 s, press Stop in Xcode in the middle, and open the app from the Home Screen. All but the last second or so of the clip is saved or offered.
11. **Photos refused, then allowed.** Delete the app, install it again, record, and refuse Photos. The clip is kept, with Share, Open Settings, Keep it for later and Delete offered.
    Allow Photos in Settings. iOS may end the app. Open it, and the waiting clip is saved.
    If iOS does not end the app, the clip is saved when you come back to it.
12. **Camera refused, then allowed.** Delete and install again, and refuse the camera. The app offers the demo and Settings. Allow it, and the live view starts.
13. **Ten minutes.** With `-stats YES` and the phone unplugged, run at 1.0 m/s for 10 minutes, 2 of them recording. It stays near 30 fps, and memory stays under 400 MB.
14. **Heat.** Note what the stats line says about heat during check 13. When it says "serious", the line also says "colour half", and the picture gets softer. At "critical" the app pauses, says so, and comes back
    when the phone has cooled. `-thermal critical` shows that screen without the heat.

## Phase 3: in the hand

15. **Slow pan.** At 2.0 m/s, turn slowly over a still room, about 10 degrees a second, which is a quarter turn in 9 s.
    Nothing swims, and no edge is doubled. The side you turn towards comes with less delay, because its light has not arrived yet. Nothing goes black.
16. **Slow sideways step.** Move 0.1 m a second past a chair with a wall behind it. The chair has one outline. A thin line beside it may come with less delay.
    An outline a few pixels off, or a hair-thin line of the wrong background, is a known limit of the depth picture. A second chair edge is not.
    If edges are doubled in check 16 but not in 15, note the distance of the chair. If both are doubled, compare `-smoothedDepth YES`.
17. **Too fast.** Turn quickly. "Move more slowly to see the delay" appears, and goes away 1.5 s after you slow down.
    Then step sideways at about 0.2 m a second. It appears again.
    If it comes up in check 15 or 16, the limit in `TrackingGate.swift` is too low.
18. **Lost tracking.** Hold the phone in your hand and cover the camera for 2 s. "Hold steady while your iPhone finds its place" appears and the
    picture stands still. Uncover it. The picture fills again. Do it once with a pulse running, which ends, and once while recording, which goes on.
19. **A plain wall.** With `-stats YES`, prop the phone up before a blank wall so that the line says "tracking limited". The picture still fills, at about 30 fps,
    without the message, exposure locks, and a clip can be recorded. Wave in front of the wall. Now pick the phone up. The message appears until ARKit finds its place.
    If the picture stops while the phone stands still, for example when somebody walks past, raise `mostTurning` or `mostAcceleration` in `Stillness.swift`.
    Tap Record. The picture must not go dark. If it does, raise `mostAcceleration`.
    If it smears while you turn the phone very slowly at the wall, lower `mostTurning`.

## Phase 4: release

20. **VoiceOver.** Turn it on and swipe through every screen, the first run too. Each control says its name and value, swiping up and down on the
    speed changes it, and messages such as "Saved to Photos" are read out.
21. **Reduce Motion and larger text.** Turn on each in Settings. The pulse becomes a wide soft band. No text is cut off.
22. **Icon.** On the Home Screen, touch and hold, choose Edit > Customise, and look at Dark, Clear and Tinted. The icon stays readable.
23. **Name.** In App Store Connect, check that "Slow Light" is free.

## Phase 5: light effects, photos and the timer

Prop the phone up. Use `-stats YES`. Checks 24 to 28 need a second person.

24. **Still things keep their colour.** At 2.0 m/s switch on Red shift and Headlight. Look at an empty room, then at a person who stands still 1, 2, 3 and 4 m away.
    Neither may flicker or take on colour. Speeds under 0.12 m/s count as noise, and full colour starts at 0.24 m/s. If a still person is
    coloured, note the distance, compare `-smoothedDepth YES`, and raise `deadZone` in `Recession.swift` and `Recession.metal`.
25. **Red shift.** Ask the person to walk away from the phone and back, about 1 m a second. Do it with the slider at 1.0, 2.0 and 5.0 m/s. Their colours shift towards red on the way out and
    towards blue on the way back, and the colour is weaker at 5.0. It covers the whole body, without holes or a ring in the old colour. At 1.0 m/s somebody who
    comes closer as fast as the light is not seen until they arrive. That is right. A step sideways gives next to no colour.
26. **Headlight.** Repeat check 25 with only Headlight on. The person is darker on the way out and brighter on the way back. The face does not turn plain white.
27. **Split colours.** At 1.0, 2.0 and 5.0 m/s, ask the person to wave both arms 3 m away. The arms have coloured edges, wider with slower light. What stands still has none.
    Tap Pulse. The band of light is coloured, with red in front.
28. **Every experiment.** Tap Try this and do all seven with real people, exactly as each text says. Note every one whose text does not match what you see. In "Race the light" the
    flash catches the walker, and catches the runner only after they stop.
29. **Speed and heat with the most work.** Switch on all three light effects at 1.0 m/s. Record for 5 minutes and take a photo every 30 s. The line stays near 30 fps, dropped frames hardly
    rise, and memory stays under 400 MB. Note when the line says "serious". Play the clip. It has no jumps where the photos were taken.
30. **Touch and hold.** Hold a finger on a far corner. The phone taps back at once, and later a flash spreads from that corner. Turn the phone a little meanwhile. The flash
    stays at its place in the room. A short tap sends no flash.
31. **Freeze.** After 6 s of live picture tap Freeze, and drag the slider between 1.0 and 20 m/s for 10 s. The picture follows the finger without hitches. Switch each effect on and off.
    Then walk away with the phone. The held picture does not change. Tap Unfreeze. The picture fills again.
32. **Photo colour.** Photograph a scene with a strong red and a strong green thing. Compare the photo in Photos with the frozen picture on the same screen. The colours match.
    The photo is upright, has the edges of the screen and shows no controls.
33. **Photos refused.** Delete the app, install it again, take a photo and refuse Photos. The photo is kept, with Share, Open Settings, Keep it for later and Delete offered.
    Allow Photos in Settings and come back. The photo is saved. Then refuse again, and take a photo while recording. The offer waits until the recording ends.
34. **Timer sound.** Set the timer to 3 s, tap Photo and stand 4 m away. You hear three ticks and then a higher, longer sound as the photo is taken. Repeat with Record and with 10 s.
    Set the phone to silent and repeat. You hear nothing, and the photo is still taken. Set it back, play music and repeat. The music does not stop or get quieter.
    Note whether the ticks can be heard at half of the ringer volume. If not, change the pitch or length in `tools/sound/make_sounds.swift`.

## Cameras and iPad

35. **Each camera.** With `-stats YES`, tap 2×, Front and 1×. The picture fills again each time and holds about 30 fps. With Delay map on, a hand moving from 0.3 m to 1 m changes
    colour smoothly on all three. In the front camera your right hand is on the right of the picture, and touch and hold flashes at the place you touched.
36. **Turning with the front camera.** Turn the device slowly without moving it sideways. The wall behind you stays whole. Moving sideways smears near things; that is expected.
37. **iPad, all four ways round.** With each back and front camera, hold the iPad in each orientation. The picture is upright and fills the screen. Record in landscape, and turn the iPad
    while recording. The clip stays wide. Freeze, then turn. The frozen picture turns with the screen.
38. **iPad with other windows.** Make the window small and tall, then wide. The picture fills it without stretching, and the buttons can be reached.
