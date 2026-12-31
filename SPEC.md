# Slow Light: build spec

Live iPhone camera that shows the room as if light travelled at about 2 m/s. Each pixel shows the past, and further away means further back.

## 1. Rules

- Free. No ads, purchases, accounts, analytics or network calls.
- Swift 6, SwiftUI, ARKit, Metal. No third-party dependencies.
- iOS 17+, iPhone or iPad with LiDAR (Pro models). iPhones are held upright, iPads any way round. Others get Demo mode (section 7).
- Everything stays on device. Camera permission at launch, Photos add-only permission on first save.
- Describe it as "finite light delay". Three light effects can be added to the delay: red shift, headlight and split colours. They are off at launch, simplified and exaggerated. The app does not model aberration, length contraction or time dilation, so never call it a relativity simulator.

## 2. Core algorithm

Showing the frame from `depth_now / c` ago is wrong: it uses where things are now to decide when they were seen. Instead, follow each camera ray backwards in time. After looking back `t` seconds the ray has reached `c * t` metres. The first surface it meets is what the pixel shows.

```
dt  = 1 / fps
eps = 1.5 * c * dt + 0.1              // metres; tune on device
N   = round(dmax / (c * dt))

for k in 0...N:
    r = c * k * dt
    d = min(depth(k), dmax)           // RADIAL depth at this pixel, k frames ago
    if d <= r + 1e-6:
        before = min(depth(k - 1), dmax)
        same = k == 0 or abs(d - before) < 0.05 + 0.04 * min(d, before)
        // a surface seen ahead may be noisy; something else that was not there a slice ago is not
        if r - d > (eps if same else c * dt): return k - 1  // object swept past; its light is not on this ray
        return k                      // true hit
return N
```

The `k - 1` branch matters. Without it, objects that left long ago reappear as ghosts.

**Radial depth.** ARKit's `depthMap` is distance from the camera plane, not from the lens. Convert once on ingest: `radial = z * length(float3((u - cx) / fx, (v - cy) / fy, 1))`, with intrinsics scaled to depth-map resolution.

### Required unit tests

fps 30, dmax 5 m. Expected values come from running the algorithm above.

| Case | c (m/s) | k | Delay |
|---|---|---|---|
| Static wall at 4 m | 2 | 60 | 2.0 s |
| Static wall at 4 m | 20 | 6 | 0.2 s |
| Object at 1 m left 0.3 s ago, wall at 5 m | 2 | 15, object still visible | 0.5 s |
| Object at 1 m left 1.0 s ago, wall at 5 m | 2 | 29, shows wall | 0.97 s |
| Object at 1 m arrived 0.2 s ago, wall at 5 m | 2 | 75, shows wall | 2.5 s |
| Now at 3 m, receding at 1 m/s | 2 | 30 | 1.0 s |
| Now at 2 m, approaching at 1 m/s | 2 | 60 | 2.0 s |
| Now at 2 m, approaching at 1 m/s (as fast as light) | 1 | 150, not seen until it arrives | 5.0 s |

## 3. Pipeline

1. **Capture.** `ARWorldTrackingConfiguration` with `.sceneDepth`, gated by `supportsFrameSemantics`. Ingest at 30 fps. Compare `.smoothedSceneDepth` on device: less flicker, but it may smear moving edges.
2. **Copy, then release.** Blit into our own textures and drop the `ARFrame` at once. Holding frames stalls ARKit.
3. **History ring.** Colour 960x720, or 1920x1440 on iPads with 8 GB, as two texture arrays (Y `r8Unorm`, CbCr `rg8Unorm`). Radial depth 256x192 `r16Float`. Also timestamp, pose and intrinsics per slice.
4. **March.** Compute shader at depth resolution, about 7.5M steps per frame at worst. Output: slice index and source UV. Use real timestamps, not an assumed `dt`.
5. **Composite.** Full-resolution shader samples colour history at the marched slice. Upsample the index edge-aware; never average indices across an object boundary. Crossfade neighbouring slices on continuous surfaces to hide depth banding.
6. **Display.** `MTKView`, turned from sensor landscape to the screen's orientation, and mirrored for the front camera.

| c | Slices | Colour | Depth |
|---|---|---|---|
| 1 m/s | 152 | 158 MB | 15 MB |
| 2 m/s | 77 | 80 MB | 8 MB |

Allocate 152 slices once. Lock c to 1 m/s or faster.

## 4. Camera movement

- **Phase 1, propped up.** Compare the same pixel across slices. If the phone moves more than 2 cm or 1 degree, show "Prop me up" and restart the history.
- **Phase 3, handheld.** At each step take the world point `origin + direction * c * t`, project it into slice k's camera, and compare its radial distance *from that camera* with slice k's depth. If it falls outside that frame, there is no data: fade to dark, do not invent pixels.

## 5. Interface

One full-screen view, with controls that fade after 3 seconds.

- **Speed of light:** log slider, 1 to 20 m/s plus "Real". Default 2. Words beside it name something about as fast, such as "a brisk walk".
- **Pulse:** a static room looks normal, which reads as broken. This button sends a virtual flash from the phone. The shell lights surfaces at `2 * distance / c` (out and back), so the user sees it cross the room. Touching and holding a place on the picture sends the flash from there.
- **Photo:** the composited picture to Photos, also while recording or frozen.
- **Record:** composited video to Photos using `AVAssetWriter`. No audio.
- **Freeze:** holds the moment. The speed and the effects still change how it looks.
- **Effects:** a panel of switches.
  - **Delay map** tints pixels by age, with a legend in seconds.
  - **Red shift** shifts the colour of things towards red as they move away and towards blue as they come closer.
  - **Headlight** darkens things as they move away and brightens them as they come closer.
  - **Split colours** lets red outrun green and green outrun blue, so what moves gets coloured edges.
- **Try this:** a list of experiments. Choosing one applies its settings and shows its instruction.
- **Timer:** waits 3 or 10 seconds before a photo or a recording. It shows the seconds and ticks, because the person in the picture cannot see the screen. The sound obeys the silent switch.
- **While filling:** a small countdown until history reaches `dmax / c`.

First run, three lines: "Prop up your phone. Stand 4 metres away. Wave." Below: "You will see it two seconds later."

Lock exposure and white balance once settled, through `configurableCaptureDeviceForPrimaryCamera`. Otherwise old and new slices differ in brightness.

## 6. Limits

- Clamp depth at 5 m. Everything beyond is treated as 5 m away.
- Glass, mirrors and very dark surfaces give bad depth. Where confidence is low, use the median of nearby good samples.
- On `.serious` thermal state, halve colour resolution. On `.critical`, pause and say why.
- On interruption or backgrounding, clear the history.

## 7. Demo mode

A synthetic source renders colour and depth for a simple room with moving objects, through the same `FrameSource` protocol as ARKit. It serves the simulator, automated tests, iPhones without LiDAR and App Review.

## 8. Structure

```
SlowLight/
  App/         entry point, permissions
  Capture/     FrameSource, ARKitSource, SyntheticSource
  History/     HistoryRing
  Render/      March.metal, Recession.metal, Composite.metal, Renderer
  Reference/   CPU marcher and light effects in plain Swift
  Record/      VideoRecorder, PhotoWriter
  UI/
SlowLightTests/
```

The CPU marcher is the source of truth. The Metal version must match it within one slice on at least 99% of pixels in the synthetic scene.

## 9. Phases

Stop after each one for a check on a real phone.

1. **Proof.** CPU marcher and tests, synthetic source, Metal march, live ARKit view, propped up, c fixed at 2.
   *Done when* tests pass and a wave from 4 m appears about 2 s late, while a hand at 0.5 m lags about 0.25 s.
2. **App.** Slider, pulse, delay map, exposure lock, recording, first run.
   *Done when* it holds 30 fps for 10 minutes on the oldest test phone, with under 400 MB used.
3. **Handheld.** Reprojection as in section 4.
   *Done when* slow panning over a static room shows no swimming or doubled edges.
4. **Release.** Demo mode polish, VoiceOver labels, Reduce Motion, privacy manifest, icon, store page.

## 10. Check on a real phone

- Actual depth frame rate and usable range.
- Best `eps`: too low leaves holes, too high leaves ghosts.
- Whether exposure lock holds for a full session.
- That the name "Slow Light" is free on the App Store.

## Kick-off prompt

> Read SPEC.md. Build phase 1 only. Start with the CPU marcher and the section 2 tests, and get them passing before writing any Metal. Then the synthetic source, then the Metal version checked against the CPU one, then ARKit. Stop when phase 1 is ready for me to try on my phone, and list anything you could not verify without a device.
