# Rationale

Items marked **checked** were run in a scratch prototype, not in the app. Everything else is design judgement.

## The two shapes

**A. Main-actor engine (chosen).** One `@MainActor` engine owns ring and renderer. One accepted frame makes one command buffer.
**B. Engine actor.** A custom actor whose serial executor is also the `ARSession` delegate queue; the UI sends it settings.

| Test | A | B |
|---|---|---|
| One owner per state | Yes | Yes, but drawable size and settings need mirrored copies |
| One way per task | Frame arrival is the only trigger | Needs a rule for who acquires the drawable |
| Callers know least | `AppModel` calls plain methods | Every call is async; order of settings and frames is a caller concern |
| Risk | A busy main thread delays a frame | `assumeIsolated` with a custom executor, non-Sendable `MTKView` and `ARFrame` |

A costs a small table build and encoding on main 30 times a second. That is acceptable only because per-pixel CPU work is banned there.
If device profiling shows UI hitches, `Engine` can become an actor behind the same methods. **Checked:** A's isolation patterns typecheck
in Swift 6 mode, including the `@MainActor ARSessionDelegate` conformance.

Also rejected: **a separate display loop at 60 fps** that marches whatever is newest. It doubles GPU work and heat, needs a ring safe against
concurrent ingest, and shows nothing new, since the image changes only when a slice arrives. Cost: the pulse moves at 30 fps.

## Slice table (`MarchPlan`)

- *Chosen:* one Double value read by both the CPU marcher and the upload. A timestamp or pose bug then cannot hide in one of them.
- *Each marcher computes its own ages and eps:* two definitions, and parity tests would compare different inputs.
- *Compute ages in the shader from Float timestamps:* ARKit's clock is uptime; after days, Float steps exceed a frame.
- Weakness: a bug in the plan itself affects both sides equally. The section 2 tests, literal-pseudocode test and analytic moving-camera test cover it.

## Horizon index N

- *Chosen:* first slice with `c*age >= dmax`. Works with jitter and drops. **Checked:** equal to the pseudocode at c = 1, 2, 3, 11, 20; one later at c = 7.
- *Spec's `round(dmax/(c*dt))`:* needs an assumed `dt`, which the spec itself forbids in section 3.
- *Nearest slice to dmax/c:* matches `round()`, but the last step can fall short of 5 m, so "open" pixels need a special case.

## One marcher with a probe

- *Chosen:* one loop; static and handheld differ only in the probe. Phase 3 changes a setting, not the shader.
- *Two marchers:* the static one would be dead after phase 3, and the two could drift apart.
- *Handheld by warping old slices to the current view:* 152 warps per frame, holes, and resampled depth.

## Open space, unknown and swept

- *Depth of 5 m as a real surface:* harmless when still. When the camera moves, a clamp shell travels with each old camera and yields false hits. So it means "nothing yet".
- *Unknown stored as 0:* passes `d <= r` at k = 0 and shows the present. *As 5 m:* claims empty space. *As NaN:* unsafe with fast math. So -1.
- *Swept returns k-1 always:* k-1 may be out of frame. The last known slice equals k-1 whenever k-1 is known.
- *Treating a point behind a surface as unknown in handheld:* one reading of the brief's "behind". Rejected because identity poses would then stop
  matching the static marcher. "Behind" here means behind the camera.
- *Low confidence with no good neighbours becomes unknown:* cleaner, but would blacken far walls. Keeping the raw value risks a wrong delay on glass. Revisit on device.

## A clear view, when the camera moves

- *A hit or swept surface must be seen by its slice, on our ray, and not beside a nearer outline (chosen):* one rule for both. With the next one it
  removed the wrong distances: 816 to 1,126 of about 40,000 pixels before, none after, on a flat blocker before a wall.
- *Also ask that a hit lies within a texel of our ray, unless the slice before saw the same surface ahead (chosen):* without it, drift alone
  is the same, but pan with drift gets worse: near edges 6.6% to 7.3% without a match, and 2.5% to 2.6% without one within 4 px.
- *Repair it in the composite:* tried three ways (the texel's own colour, pushing the lookup off the outline, darkening mismatches). Each
  left ragged specks or worse numbers, because the cause is in the march.
- Cost: about one more texel of dark beside near things while the phone drifts, and up to three more depth reads per hit.

## March output

- *Chosen:* k, outcome and distance in a shared buffer. Distance gives the pulse, crossfade and per-pixel source uv.
- *Spec's slice index and source uv:* uv at 256x192 stretched over the screen is blocky. **This is a deliberate departure from section 3, step 4.**
- *Textures instead of a buffer:* neither value may be filtered by hardware, and tests would need another blit.

## Upsampling

- *Chosen:* interpolate distance on continuous surfaces; one winner at edges, guided by the candidates' own past slices.
- *Joint bilateral on the current frame:* the usual choice, but the current image has no edge where a two-second-old hand is shown.
- *March at full resolution:* depth has no more detail, and cost rises about 14 times at 960x720.
- *Nearest texel only:* correct but blocky, with visible depth bands.
- Risk: similar colours on both sides of an edge give a weak guide; it then falls back to the nearest texel. Thresholds need tuning on a phone.

## Filling

- *Dark until known (chosen):* truthful, and near-to-far filling shows the idea by itself.
- *Show the oldest slice:* looks finished sooner but gives wrong delays, and jumps later.
- *Show the live image, dimmed:* mixes the present into a picture of the past.

## Orientation

- *Rotate at the end (chosen):* intrinsics, poses and depth keep ARKit's own frame.
- *Rotate at ingest:* intrinsics and poses must be rotated too, and any mistake looks like a parallax bug.
- *Rotation metadata in the video:* some players and editors ignore it.
- *Fit instead of fill:* shows the whole sensor with bars, against the spec's "one full-screen view". Fill crops the sides.

## Recording

- *Second composite into pooled buffers (chosen):* sharp at a fixed size; costs one more pass only while recording.
- *Copy the drawable:* needs `framebufferOnly = false`, ties the file to the screen size and holds drawables longer.
- *ReplayKit:* records controls, shows a system prompt, and the spec names `AVAssetWriter`.
- *Actor call per frame through `Task`:* start order is not guaranteed. A stream keeps order and has a bound.
- *Fragments of 1 s (chosen):* what the end of the app or a full disk leaves can be played, at the cost of a slightly larger file.
- *One index at the end:* smaller, but a file that is cut off cannot be played at all.
- *A video of 9:16:* the usual shape, but wider than the screen, so it showed people who were not in the picture.
- *Waiting for the writer:* never drops, but freezes the display. Dropping is right for a live view.

## App state

- *Stage plus a set of pauses (chosen):* overlapping causes are correct by construction.
- *One flat enum:* needs `thermalPausedThenInterrupted` style cases, or it resumes wrongly.
- *Separate booleans in views:* allows impossible mixes.
- *Filling as a stored state:* it depends on speed and span, so it would need events on every frame and slider move.
- *Recording inside the app machine:* multiplies cases. It is its own reducer and receives `stopRecording`.

## Synthetic scene

- *GPU ray tracer (chosen):* fast enough on main, and goes through the same textures as ARKit.
- *CPU renderer:* 690,000 colour pixels per frame, on the thread we protect.
- *Recorded clip:* real, but large, has no known truth, and cannot change speed or path.
- Weakness: the scene shares our camera conventions, so a convention error could cancel out. Ingest is therefore tested on hand-made textures, and
  ARKit's orientation still needs one look on a real phone.

## Parity test

- *Read back half-float depth (chosen):* isolates the march. *Analytic Double depth on the CPU side:* mixes in rounding and repair differences.
- *Slice index alone (the spec's rule):* kept, but blind to ghosts, because a missing swept branch moves the index by only one. So kind and distance are compared too.
- *One overall percentage:* a still room hides errors in the few moving pixels, so they are counted alone, with a negative control.
- *Image comparison:* cannot say which stage failed. Used only for composite.

## Arena synthesis

Three designs were drafted from one brief and agreed on the main shape: frame-driven, one shared plan, one reprojecting marcher, sensor
space until the last pass. C is the base because it had already checked its simulator and Swift 6 assumptions by running them.

- **From B:** the parallax rule (a surface in front of the ray point counts as swept only if it lies on our ray and the slice before saw
  empty space there), parity gated separately on swept pixels, and never writing the phase 1 motion rule. Where the notes above say
  "last known slice", this rule replaces it.
- **From A:** nothing was taken. Its engine actor keeps `nextDrawable` off the main thread and is the fallback if a phone shows hitches.
- **Cross-judge:** skipped. Both configured judges are the lead's own model family.
