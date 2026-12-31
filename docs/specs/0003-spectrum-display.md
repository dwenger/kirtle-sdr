# Spec 3. Spectrum and waterfall display

**Status:** proposed. Merging this file approves it for building, after spec 2 is built.

Show what the radio hears, live: a spectrum line on top, and below it a waterfall of about the last half minute to minute, depending on the window's height. Clicking a signal tunes to it.

Read [AGENTS.md](../../AGENTS.md) first. Its rules apply here, above all: don't open or recall GPL radio code, including any other spectrum display. Everything you need is on this page. If something is missing or proves wrong, stop and say so instead of filling the gap.

**Build this after [spec 1](0001-fm-from-recordings.md) and spec 2 (live FM from Airspy radios), on top of both.** Spec 2 wasn't finished when this was written. Section 3 lists what this page expects from it. Check that list before you start, and stop if the code differs in a way that changes behavior here.

## 1. Scope

| In | Out, each needing its own spec |
|---|---|
| The Airspy Mini, R2 and HF+ Discovery, at the rate each `RadioStream` gives | Wider rates, other radios. A new rate needs one more row in section 4 |
| Spectrum line and waterfall across everything the radio sends | Zoom, pan, a second display |
| Frequency and level under the pointer, station marker, click to tune | Peak hold, averaging controls, finding stations, signal names |
| Adjustable level range, Fit Levels, Pause | Choice of colors, saved settings, saving a picture |
| VoiceOver, keyboard, Reduce Motion, light, dark and Increase Contrast | |

What was left out on purpose:

- **History across a change of station.** A new station moves the radio's center, so the waterfall starts again. That is simple, and it can never show an old signal at a wrong frequency.
- **Correcting the radio's own marks.** The HF+ has a spike at its center (spec 2). Show it. The user guide explains it.
- **A calibrated scale.** Levels are in dBFS, relative to the largest signal the radio can deliver. They aren't antenna power, and noise reads differently on each radio because each has its own bin width.

## 2. Approach

| Option | Verdict |
|---|---|
| **`MTKView`, one Metal render pass, one vertex and one fragment function** | **Chosen.** Apple recommends considering `MTKView` before a bare `CAMetalLayer` ([S1](#sources)) |
| SwiftUI `Canvas` or Swift Charts | Would redraw thousands of points, and a whole picture, on the CPU 30 times a second. [Decision 1](../adr/0001-swift-and-apple-frameworks.md) already chose Metal |
| SwiftUI's shader effects (`colorEffect`) | They change the color of an existing view, and take data and images as arguments. The waterfall's history would have to be passed in again for every frame |

**Use `MTLCommandQueue`, not the Metal 4 command types.** Both are current: Apple describes Metal 4 adoption as incremental, and `MTLCommandQueue` isn't deprecated ([S2](#sources)). This display makes one small draw call per frame, so it has no use for what Metal 4 adds, and would have to manage allocators, residency and drawable synchronization itself. The checks also run on GitHub's Mac, a virtual machine.

**That virtual machine is a risk.** An issue published in October 2026 measured its graphics device on GitHub's images for macOS 14, 15 and 26 ([S3](#sources)). It reports only the Mac2 and Common3 families: no Metal 3, no Metal 4 and no Apple family. On macOS 14 even a tiny allocation failed, and on macOS 26 one of PyTorch's shaders didn't compile. This display's shader is far simpler, but nobody has tried it there, or measured the `xcode-27` image. So section 14 finds out first.

**Every calculation that decides what is shown is plain Swift or is checked against plain Swift.** The shader only picks levels and colors, and test D11 compares each pixel with a version written in Swift.

## 3. What to add and change

| Path | Contents |
|---|---|
| `Sources/KirtleDSP/SpectrumAnalyzer.swift` | More sample rates, and dropping an unfinished frame (section 4) |
| `Sources/KirtleReceiver` | Runs the analyzer next to the FM receiver, and publishes `SpectrumUpdate` (section 5) |
| `Sources/KirtleUI/Display/` | The model, the history, the renderer and the views (sections 6 to 9) |
| `Sources/KirtleUI/Display/Spectrum.metal` | The two shader functions, in the Metal language version the compiler chooses by default for macOS 27. The only new file of code that isn't Swift |
| `Sources/KirtleUI/ReceiverView.swift` | Places the display above spec 2's controls |
| `Sources/KirtleUI/Localizable.xcstrings` | All text |
| `Package.swift` | `.process("Display/Spectrum.metal")` among `KirtleUI`'s resources |
| `Sources/ci/Policy.swift` | For `.metal` files: require the MPL 2.0 notice, and reject one outside `Sources/KirtleUI/Display`. Reject `import Metal` and `import MetalKit` outside that folder too, tests excepted |
| `Tests/KirtleDSPTests`, `KirtleReceiverTests`, `KirtleUITests`, `ciTests` | Section 11 |

No new target, dependency, entitlement, permission or stored data. `KirtleUI` is the only target that imports Metal and MetalKit.

**Assumed from spec 2, unfinished when this was written:**

- `KirtleReceiver` owns the converter and the FM receiver in one task off the main actor, and gets `RadioStream` and `RadioBlock` from the radio.
- `RadioStream` has `sampleRate` and `stationOffset`. The rates are 6,000,000 and 5,000,000 for the Mini and R2, whose samples are real, and 768,000 for the HF+, whose samples are complex.
- `RadioBlock.lostBefore` counts blocks lost before this one.
- An enum in `KirtleDSP` lists the four sample rates.
- The model in `KirtleUI` has a station in Hz, accepts 76.0 to 108.0 MHz in steps of 0.05 MHz, and restarts a playing radio when the station changes.

Names may differ. Use the real ones.

## 4. The analyzer at each rate

The window, transform, averaging and decibel conversion are those of [spec 1, section 6](0001-fm-from-recordings.md#6-the-spectrum). Only these numbers change. A frame always has 4,096 levels.

| Input rate | Samples | Transform size `N` | Transforms per frame | Levels kept | Bin width | Baseband frequency of level 2,048 | Frames per second |
|---|---|---|---|---|---|---|---|
| 2,400,000 | complex | 4,096 | 20 | all | 585.9375 Hz | 0 | 29.30 |
| 768,000 | complex | 4,096 | 6 | all | 187.5 Hz | 0 | 31.25 |
| 5,000,000 | real | 8,192 | 20 | the lower half | 610.3515625 Hz | −1,250,000 | 30.52 |
| 6,000,000 | real | 8,192 | 24 | the lower half | 732.421875 Hz | −1,500,000 | 30.52 |

**Never tie a rate to a radio.** Take the rate and offset from each `RadioStream`, because both may change between two starts of the same radio. A later spec may run the HF+ at 192,000. If that rate exists in the enum when you build this, add its row: complex, 4,096, 2 transforms per frame, all levels, 46.875 Hz, 0, and 23.44 frames per second. Its tuning values (section 8, Click to tune) come from the spec that adds the rate.

- Reorder each transform so that the lowest frequency comes first, then keep the first 4,096 values. Divide the power by `(Σ w[n])²` for that size of window.
- **Why the lower half.** The spectrum of real samples is mirrored around zero, so half of it is a copy. Spec 2 takes the station from minus one quarter of the rate. The lower half is therefore 3 or 2.5 MHz wide, has the station in its middle, and runs in the right direction. Showing the upper half would mirror the band.
- Spec 2 divides real samples by 1,024, so a full-scale tone reads 0 dBFS in the half that is kept.
- Add `sampleRate` to `SpectrumAnalyzer.init`, using spec 2's enum, with 2,400,000 as the default. Add `binWidth` and `centerOffset` (the seventh column). `SpectrumFrame` and every existing call and result stay the same. `SpectrumFrame.frequency(ofBin:)` is right only at 2,400,000: say so in its comment, and never use it for the display.
- Add `mutating func discardUnfinishedFrame()`. It drops the samples and transforms collected since the last finished frame. `firstSample` keeps counting the samples given to `process`, including dropped ones.

## 5. From the radio to the display

```swift
// KirtleReceiver
/// Which radio frequencies the 4,096 levels stand for.
public struct SpectrumAxis: Equatable, Sendable {
    /// The frequency at the middle of level 2,048, in Hz.
    public let center: Double
    public let binWidth: Double
}

public struct SpectrumUpdate: Sendable {
    /// Goes up by one each time the radio starts.
    public let session: Int
    public let axis: SpectrumAxis
    public let levels: [Float]
    /// Losses since the update before this one: one for each gap in the radio's
    /// samples, and one for each update that was dropped.
    public let missed: Int
}
```

`center = station + centerOffset − stationOffset`. For the Mini and R2 that is the station. For the HF+ it is about 200 kHz below the station, and the tuning error is already in `stationOffset`.

- The task that owns the FM receiver also owns the analyzer, and gives it the same converted samples. Audio comes first: process a block for sound, then for the spectrum.
- **One `AsyncStream` per session.** It keeps the newest 8 updates, and finishes when the session ends for any reason. If the main actor falls behind, old frames are dropped and the sound isn't affected.
- **The model iterates it, not a view.** A stream ends for good when the task reading it is cancelled, and SwiftUI cancels a view's `.task` when the view goes away. So the model starts one task per session, keeps it, and cancels it when the session ends. A view that goes away and comes back shows the current state of the model.
- The model accepts an update only from the session it is in. It ignores all others, and doesn't count them.
- When `lostBefore` isn't zero, call `discardUnfinishedFrame()` before processing the block. A transform across a gap would show a false burst over the whole band.
- `missed` counts losses, not frames. Each block whose `lostBefore` isn't zero is one gap and adds 1, however long it is and wherever it falls. Each update the stream drops also adds 1: `yield` returns it, so add 1 and that update's own `missed` to the next one. Losses after the last update of a session are never reported. If gaps come so often that no frame is ever finished, there are no updates, and the display says "Waiting for the radio…" (section 8).
- If the analyzer can't be created, keep playing, and tell the display why (section 10).

## 6. The history

**Four frames make one row of the waterfall.** Each of its 4,096 levels is the highest of the four frames, so a short signal isn't averaged away. At about 30.5 frames a second that is 7.6 rows a second. With a row one point tall, a waterfall 230 points high shows 30 seconds, and one 460 points high shows a minute. The spectrum line isn't combined: it always shows the newest frame.

Two shared `MTLBuffer`s, each allocated once per renderer:

| Buffer | Holds | Size |
|---|---|---|
| Waterfall | 1,056 rows of 4,096 `Float` levels, of which up to 1,024 are drawn | 17.3 MB |
| Line | 3 slots of 4,096 `Float` levels, one for each frame that may be unfinished | 49 KB |

Keep the bookkeeping in a plain struct without Metal, so it can be tested:

- Rows are numbered from 0 when the buffer is made, and the numbers never start over. Row `r` lives in slot `r mod 1056`.
- **The graphics chip may still be reading.** A frame that was drawn when row `n` was newest reads rows `n − 1023` to `n`. Row `r` overwrites row `r − 1056`. So write row `r` only if `r ≤ n + 32` for every unfinished frame. Otherwise drop the row and count it. 32 rows are about 4 seconds, so this happens only if drawing has stalled.
- When drawing, copy the newest levels into a line slot that no unfinished frame holds. The slot is free again when that frame finishes.
- The first update of a new session, or one with a different axis, replaces the picture and its axis together: no rows are visible until the next one is written, and a row that isn't complete is thrown away. The numbers keep going up, so the rule above still protects unfinished frames.
- Check an update before using it. Refuse one without exactly 4,096 levels, or with a center or bin width that isn't finite and above zero. Change a level that isn't finite to −200.

At most 3 frames may be unfinished. Count them on the main actor: up when a command buffer is committed, down when its completion handler has hopped back to the main actor. That handler runs on another thread, so it takes only the frame's number, its renderer's identity, and the error's domain and code with it.

## 7. Drawing

Create the view with `isPaused = true`, `enableSetNeedsDisplay = true`, `colorPixelFormat = .bgra8Unorm` and an sRGB `colorspace`. It then draws only when asked, not on a timer. Colors are sRGB values, written as they are.

Ask for a draw when an update arrives, and when the size, scale, level range or appearance changes. Don't ask while the window is fully covered (`occlusionState`), and ask once when it becomes visible again. Rows are recorded either way.

In `draw(in:)`: return if the size is zero, if 3 frames are unfinished, or if Reduce Motion holds the draw back (section 9). Do everything else before you read `currentRenderPassDescriptor` or `currentDrawable`, because the first also obtains a drawable. If either is nil, return. Present with `present(_:)`, then commit.

**A skipped draw is never lost.** Remember that one is owed. Draw again when a frame finishes, or 100 ms later if none is unfinished, until a draw succeeds. A draw that Reduce Motion holds back is owed too: make it when its half second is up, and let no retry come sooner. Keep at most one retry waiting, and none while the window is covered. A view of zero size owes nothing, because its next change of size asks for a draw. Without this, a change made while stopped or paused might never appear.

One triangle covers the view. The fragment function works in whole pixels from the top left. `W` is the width, `S` the height of the spectrum part, which is 35% of the view, rounded.

**Column.** Column `x` shows the highest level among bins `x·4096 / W` up to, but not including, the larger of `x·4096 / W + 1` and `(x + 1)·4096 / W`, all in whole-number division. The highest, not the average, so that a narrow signal never disappears in a small window.

**Shade.** `t = (level − floor) / (ceiling − floor)`, limited to 0...1.

**Waterfall**, from pixel row `S` down. Row height `h` is one point in pixels, at least 1. Row `(y − S) / h` counts back from the newest. Color: entry `t·255 + 0.5`, rounded down, of the palette. Rows that don't exist yet are background.

**Spectrum**, above `S`, from the line buffer. A column's height is `(1 − t)·(S − 1) + 0.5` pixels from the top. The line covers the span from that height to the midpoints toward both neighbors, plus half the line's width at each end, so it never breaks at a steep edge. The line is 1.5 points wide. Below it is the fill color, above it the background. At the edges, a missing neighbor counts as the column itself.

With no levels for the line yet, everything above `S` is background.

**Palette.** 256 colors, interpolated in a straight line between these nine sRGB colors, spaced evenly:

```
(5,8,28) (16,26,82) (18,58,128) (12,98,146) (20,136,140) (76,170,112) (168,196,84) (240,214,110) (255,248,220)
```

For entry `i`, the position among the nine is `i · 8 / 255`, counting from 0. Keep the results as `Float` from 0 to 1, not rounded to whole color values.

It is this project's own. Lightness rises at every step, also in a simulation of the three common kinds of color blindness, so brighter always means stronger. It is the same in light and dark appearance. Compute it once in Swift, for both the shader and the legend.

| | Background | Fill | Line |
|---|---|---|---|
| Light | `FFFFFF` | `CFE0F5` | `0B4F9E` |
| Dark | `101418` | `1E3A5C` | `8CC4FF` |
| Light, Increase Contrast | `FFFFFF` | `CFE0F5` | `000000` |
| Dark, Increase Contrast | `000000` | `1E3A5C` | `FFFFFF` |

**Shared layout.** Swift and the shader each declare the same struct of settings, because the project has no C headers. Put the three colors first as four-part vectors, then only 4-byte numbers, and end with named padding members, so that the Swift struct's `size` equals its `stride`. Test D10 compares the two through the pipeline's reflection. Pass the struct with `setFragmentBytes`, and the levels and palette as buffers.

**Shader file.** Load it with `makeDefaultLibrary(bundle: .module)`. Don't compile shaders from text while the app runs.

**What a throwaway prototype showed**, on an Apple M1 Pro with macOS 27.3.1, Xcode 27.3 and Swift 6.4.4: this drawing method with its two buffers, `MTLCommandQueue` and the analyzer build in Swift 6 mode with strict concurrency and warnings as errors. Offscreen pictures at the three sizes in D11 matched a Swift version, with no pixel more than 1 of 255 off, and Metal's validation reported nothing. With Xcode's Metal toolchain installed, a separate download of about 840 MB, both `swift test` and `xcodebuild` compiled the `.metal` file listed with `.process` into the target's resource bundle, and `makeDefaultLibrary(bundle: .module)` loaded it in the tests. **Untested: drawing on screen, loading the shader inside the signed app, changing line slots while frames are unfinished, and the pictures with no line or no rows.** The checks by hand cover the first two, D9 the third and D11 the last. `swift test` printed "missing creator for mutated node" about the bundle, without failing.

Don't check for a GPU family. The display needs nothing beyond basic drawing. Xcode 27.3 also rejects `MTLGPUFamily.mac2` in this package, because its compiler reports it as deprecated in macOS 27.0 and warnings are errors.

## 8. What people see

```
┌──────────────────────────────────────────────┐
│ −20 ┤           ╷                            │
│ −60 ┤      ╷   ╱╲        ╷                   │  spectrum
│−100 ┤~~~~~~~╲~╱  ╲~~~~~~~╲~~~~~~~            │
│     │ ░░░▒░░░▓███▓░░░░░▒▓▒░░░░░░             │
│     │ ░░░▒░░░▓███▓░░░░░▒▓▒░░░░░░             │  waterfall, newest on top
│     └────┬──────┬──────┬──────┬────          │
│        97.5   98.0   98.5   99.0  MHz        │
│ 98.7 MHz, −41 dBFS   [Fit Levels] [Levels] [Pause] │
├──────────────────────────────────────────────┤
│ Station, region, gain, Listen (spec 2)       │
└──────────────────────────────────────────────┘
```

Text, scales and markers are SwiftUI views around or over the Metal view. The shader draws none of them. One clear SwiftUI layer on top handles the pointer and clicks, with `onContinuousHover` and `SpatialTapGesture`. Nothing else over the display takes clicks, and the `MTKView` overrides no mouse method.

**Position.** For a view `w` points wide, position `x` stands for `center + (x / w · 4096 − 2048.5) · binWidth`. Use one function for the scale, the marker, the pointer and clicks, and its inverse for drawing.

- **Frequency scale.** Steps of 1, 2 or 5 times a power of ten Hz: the smallest that puts labels at least 90 points apart, or more if larger text needs it. Show MHz with just enough decimals for the step.
- **Level scale.** Lines every 10, 20 or 40 dB: the smallest that keeps labels from touching.
- **Station marker.** A line at the station, and lighter edges 100 kHz to each side. White with a dark outline, so that it shows on any color. It uses the picture's own axis. If the station is outside it, there is no marker.
- **Readout.** The frequency under the pointer, or under the keyboard cursor when the pointer is elsewhere, and the newest level in that column. Refresh it at most 4 times a second. Without either, show the station, without a level if it is outside the picture.
- **Click to tune.** Round the frequency to the nearest 100,000 Hz, a half upward, and set the station through the same model function as the text field. If the rounded frequency is outside 76.0 to 108.0 MHz, change nothing and say "Choose a frequency from 76.0 to 108.0 MHz." Keep the rounding, the limits with their unit, and the width of the station marker together as one value that the model supplies, because other bands will need others. The message and the steps of the keyboard and VoiceOver take their numbers from it too. This spec supplies only the FM values. While stopped, a click sets the station without starting the radio.
- **One tune at a time.** While the radio plays, a tune restarts it, and the next picture has a new center. From an accepted tune until the first update of the new session, or until it fails or stops, ignore clicks, Return and "Tune here". Also ignore clicks for [`NSEvent.doubleClickInterval`](https://developer.apple.com/documentation/appkit/nsevent/1528384-doubleclickinterval) after an accepted one, even if the new picture is already there. Otherwise the second half of a double-click would tune again from the wrong place. The model gets the interval and the clock from outside, so that tests can set both.
- **Pause** freezes the picture and drops the rows that arrive meanwhile. The sound continues. **Resume** carries on from there. A new session ends the pause.
- **Stop** leaves the last picture in place, so that it can be studied.
- **On a failure or a detach**, spec 2's own screens replace this one, and the picture is thrown away.
- The window is at least 640 by 600 points. The display takes the extra space.
- The V4 can't receive, so it has no display.

**Levels.** Start at −120 to −20 dBFS. After the first 30 frames from a newly attached radio, fit once, unless the person has already used a slider or Fit Levels since the app opened. **Fit Levels** fits again from the last 30 frames of the picture, or from as many as there are. The model keeps those frames, about 0.5 MB, because the waterfall's rows hold only the highest of four and would put the noise too high. It clears them whenever the picture is replaced or thrown away. While paused or stopped, those are the frozen ones. The range never moves by itself otherwise, not even after a change of station, because that would change what a color means.

To fit: average the frames in linear power, then convert to decibels. `floor` is 10 below the median, rounded down to a multiple of 5, and limited to −160...−40. `ceiling` is 10 above the maximum, rounded up to a multiple of 5, and limited to `floor + 40`...20. The median is value 2,048 of 4,096 in rising order, counting from 1. Allow 0.01 dB when rounding, so that a result a hair past a multiple of 5 counts as that multiple.

**Levels** opens a popover with two sliders in steps of 5 dB, and the palette as a legend with the two levels at its ends. Floor goes from −160 to −40, ceiling from −140 to 20. A slider stops 20 dB short of the other. A change applies to the whole waterfall at once, because the buffer holds levels, not colors.

Numbers follow the Mac's region. Nothing here is saved between launches ([decision 3](../adr/0003-privacy-and-data.md)).

| State | Picture, with its scale and marker | The display says | What works |
|---|---|---|---|
| Ready, nothing received yet | None: plain background | "Press Listen to see the signals around your station." | Levels |
| Started, first picture not here yet | None | A progress indicator and "Waiting for the radio…" | Levels |
| Started again or tuned, no update yet | The earlier one, with its own axis | "Waiting for the radio…" | Levels, Fit Levels, pointer |
| Receiving | Live | Nothing extra | Everything |
| Receiving, but no update for 2 seconds | The last one | "Waiting for the radio…" | Everything |
| Paused | Frozen | "Paused" | Everything, with Resume in place of Pause |
| Stopped with a picture | The last one | "Stopped" | Everything but Pause |
| Stopped before any picture | None | As for Ready | Levels |
| Can't draw | None | Section 10 | Spec 2's controls |

## 9. Accessibility

- The display is one element: label "Spectrum", value such as "98.5 megahertz, minus 41 dBFS". It is adjustable, in steps to the next multiple of 100 kHz, and has an action "Tune here". Limit the cursor to the visible range. Outside 76.0 to 108.0 MHz, "Tune here" does what a click there does.
- Change that value when the cursor moves, and otherwise at most every 5 seconds, so that VoiceOver doesn't talk without pause.
- With keyboard focus, the left and right arrows do the same, Return tunes, and Escape removes the cursor. Show the focus and the cursor.
- Add an `AXChartDescriptor` with frequency, level and one continuous series of 128 points, each the highest of 32 bins. Refresh its data at most every 5 seconds, and at once on Pause. VoiceOver can then read and play the spectrum.
- **Reduce Motion:** draw at most twice a second, retries included. Every row is still recorded.
- Pause serves anyone who finds the movement distracting.
- Nothing depends on color alone: the spectrum line and the readout show the same levels.
- Labels grow with the text size setting. Hide a label rather than let two overlap.

## 10. When something fails

**A display problem never stops the sound.** The display area shows a message with the reason, and **Try Again**. The controls below keep working.

**Try Again makes a new renderer**, with its own buffers, its own count of unfinished frames and its own count of errors. The history starts again. Completions from the old renderer may still arrive: ignore them by identity. Its buffers stay alive until its last command buffer ends, because a command buffer keeps what it uses.

| Failure | Message |
|---|---|
| No Metal device, no command queue, or no memory for a buffer | "The Mac's graphics aren't available to the app. Close other apps, then try again." |
| The shader library or a function in it is missing from the resource bundle, or the pipeline can't be made | "Part of the app is missing or damaged. Install it again." |
| The analyzer can't be created | "The spectrum can't be calculated. Stop, then listen again." Try Again isn't shown |
| Three frames in a row end with an error | "The Mac's graphics stopped responding. Try again." |

Put the failures in one enum with a step and a detail, like `USBFailure`. The detail shows only the error's domain and code, because a description may contain a path. A single failed frame is counted and drawn again.

Show "Some of the picture was lost." for 5 seconds after an update with `missed` above zero, an update that section 6 refuses, or a row it drops.

Never crash on anything a radio or the graphics system does, and never force-unwrap a Metal object. One case is outside the app's control: if the whole resource bundle is missing, the `Bundle.module` that SwiftPM generates stops the app. The app's signature covers that bundle, so only a damaged copy could lack it.

## 11. Proof

Swift Testing, no radio. Signals are generated in code. Write each test before the code it covers.

| # | Test | Pass |
|---|---|---|
| D1 | At each rate, a tone of −6.02 dBFS in levels 1,536, 2,048 and 2,560, at the frequencies the table in section 4 gives. For real samples that is an amplitude of 1.0 | The peak is in that level at −6.02 dB within 0.05, and its neighbors are 6.02 lower within 0.05 |
| D2 | A real signal quantized as the Mini sends it, full scale, at exactly one quarter of the rate, with a phase of 1 radian. Then one 50 bins lower, which is a station above the tuned one, because the radio's spectrum is inverted | Level 2,048 at 0.00 dBFS within 0.05. Then level 2,098 |
| D3 | Noise alone at each rate, as in spec 1's T15, standard deviation 0.1, on I and Q or on the real samples only | Mean power −51.35 dB for complex and −57.37 for real, within 0.3 |
| D4 | Every existing spectrum test and tool test | Unchanged |
| D5 | Different ways of splitting the input at each rate. Then `discardUnfinishedFrame()` after half a frame and again right away | The same frames, with levels above −100 dB within 0.01. After a discard, the next frame equals that of a fresh analyzer, with the right `firstSample` |
| D6 | The axis for a Mini at 98.5 MHz, for an R2, and for an HF+ with a tuning error of +37 Hz | Centers 98,500,000, 98,500,000 and 98,299,963 |
| D7 | `KirtleReceiver` with a scripted radio of each family: a tone, a lost block, a gap exactly between two frames, a gap longer than a frame, a main actor that stops reading and then resumes for at least one more update, an analyzer that can't be created, every second block lost, and a stop | Updates with the right axis and session. No frame spans a gap. Each gap counts once. The `missed` of all delivered updates adds up to the gaps and dropped updates before the last delivered one. With every second block lost, for the Mini and the HF+, no update arrives. The stream finishes. The audio is identical to a run without the display in every case |
| D8 | The history: 0, 1, 3, 4, 4,096, 4,224 and 20,000 frames, a new session after 2 frames of a row, a new axis, refused updates, levels of infinity and NaN. A signal in only one of four frames | The right rows and slots. Each row is the highest of its four frames. The refusals are counted. Levels that aren't finite become −200 |
| D9 | The write rule, with unfinished frames at different rows, at `n + 32` and `n + 33`. Then 100,000 random steps of writing, starting a frame, finishing a frame and starting a session, checked against a list of what each frame reads | No row or line slot that an unfinished frame reads is ever overwritten |
| D10 | The settings struct in Swift against the pipeline's reflection | The same size, equal to Swift's `size` and `stride`, and the same offset for every member |
| D11 | Offscreen pictures of 640 × 480, 1,111 × 700 and 5,120 × 600 pixels against a plain Swift version of section 7, written in the test. The visible rows cross the end of the buffer. Include one bin 60 dB above its neighbors, fewer rows than fit, no rows, and rows but no line | No pixel differs by more than 1 of 255 in the first and last columns, rows `S − 1` and `S`, and the newest and oldest rows of the waterfall. Compare those separately. Elsewhere at most 10 pixels in a picture, because the two may round an edge differently |
| D12 | The palette | Entries 0 and 255 are the first and last color exactly. Entries 1, 31, 32, 128 and 254 match values worked out by hand within 0.001. Relative luminance rises at every step |
| D13 | The four sets of colors | The line has a contrast of at least 4.5 to 1 with both fill and background |
| D14 | Position to frequency and back, at three widths, for each radio | Within 0.001 Hz. Level 2,048 is centered at `2048.5 / 4096` of the width |
| D15 | Frequency steps for a view 640 points wide, for the Mini at 98.5 MHz and the HF+ centered at 98.3 MHz | 500 kHz, from 97.0 to 99.5. 200 kHz, from 98.0 to 98.6 |
| D16 | Fitting: noise around −93 dB with a peak at −32, noise alone, all −200, all −3, and 1 frame. Then a median of exactly −95 and a maximum of exactly −30, over 30 equal frames | −105 to −20. −105 to −65. −160 to −120. −40 to 10. No failure with one frame. −105 to −20 |
| D17 | The level sliders at every limit and against each other | Never closer than 20 dB, and never outside the limits |
| D18 | The model: click while playing and stopped, outside the band, at 75.94, 75.95, 98.55, 108.04 and 108.05 MHz, keyboard, pause, resume, stop, a new session while paused. A double-click while playing, with the new session's first update before the second click and after it, and one while stopped. A click just after the double-click interval. Every row of the state table. The automatic fit, before and after a slider was moved, and after a change of station | As section 8 says: refused, 76.0, 98.6, 108.0 and refused. A double-click makes one change of station. The later click tunes from the new picture. The automatic fit happens at most once for each attached radio, and never after the person has set the levels |
| D19 | Each failure in section 10, one failed frame, then three in a row, then Try Again, then a late completion and a late error from the old renderer, all through a replaceable renderer | The right message. The late ones change nothing. The radio keeps playing. No path in the detail |
| D20 | Drawing rules, with a test clock: covered window, uncovered, Reduce Motion, 3 unfinished frames, no drawable while stopped with none unfinished, also with Reduce Motion on, two changes 100 ms apart while stopped with Reduce Motion on, zero size | No draws while covered, one after. With Reduce Motion never more than 2 a second, and the second change appears within half a second. None above 3, and one after a frame finishes. Otherwise a retry after 100 ms, until one succeeds. No retries at zero size |
| D21 | Accessibility value, steps, and the chart's 128 points | The right text and numbers, in `en_US` and `de_DE` |
| D22 | The policy: a `.metal` file with and without the notice, and one outside the display folder. `import Metal` and `import MetalKit` inside it, outside it and in a test | Only the first `.metal` file is allowed. The import outside is refused |
| D23 | How much time the waterfall shows, 460 points tall, at each rate | 60.3 s at 5,000,000 and 6,000,000, 58.9 s at 768,000 and 62.8 s at 2,400,000, within 0.1 |
| D24 | The model and the stream: updates from the last session after a stop and after a new start, the view gone and back, a radio stopped and started ten times | Late updates change nothing. The display is live again each time. No task is left over |

**D10 and D11 need a graphics device.** If the CI machine has none, the tests must fail and say so. Don't skip them. Stop and tell the owner, who decides.

**By hand, on a Mac**, with a scripted radio in a debug build: the display moves smoothly for 10 minutes. Resize it, cover it, change appearance, change displays. Use it with VoiceOver, with the keyboard alone, with larger text, Increase Contrast and Reduce Motion. Then repeat with Metal's API Validation and Shader Validation on, and no message appears.

**With a real radio**, added to spec 2's hardware check: a strong local station appears at its marked frequency, a station above it in frequency appears to its right, and clicking that one plays it. Until this has passed for a radio, the documents say the display is untested with it.

## 12. Speed

Measure in a release build on the maintainer's Mac, never as a test in `swift run ci`. Record the Mac's chip and the results in the decision.

| What | Budget |
|---|---|
| The analyzer alone, at 6,000,000 samples a second, one thread | At least 20 times real time |
| Conversion, FM receiver and analyzer together, 60 seconds of samples from the Mini, one thread | At least 5 times real time |
| Drawing one frame of 5,120 × 2,880 pixels, time on the graphics chip | At most 8 ms at the median of 60, about a quarter of the time between frames |
| Main actor work for one row and one draw | At most 1 ms at the median |

These are design budgets. If one is missed, stop and report the time per step. Don't add threads or change the design on your own.

The prototype on an M1 Pro reached 93 times real time for the analyzer at 6,000,000 samples a second. The graphics chip took 0.7 ms for 1,280 × 1,120 pixels, 2.0 ms for 3,024 × 1,964, and 4.6 ms for 5,120 × 2,880. Copying one row took less than a thousandth of a millisecond. Work on the main actor for a whole draw wasn't measured.

## 13. Security and privacy

- Levels come from a radio, so treat them as untrusted: section 6 checks count and values, and every slot is reduced to the buffer's size before use. Never compute an address from a number the radio sent.
- Keep unsafe pointers inside the one function that writes a row, which checks the length and slot first.
- What someone listens to is private. The picture stays in memory, is never logged or saved, and disappears when the app quits.
- No network, entitlement, file access or change to the privacy manifest.

## 14. Order of work

Write the failing tests first at each step, and run `swift run ci` at the end of each.

1. **The risk first.** The policy, the shader, D10, D22 and the smallest picture of D11. Confirm that `swift test` and `xcodebuild` both compile the shader. Then ask the owner for a yes to push this step as a draft pull request, to see whether GitHub's machine can run it. Don't build the views before that is known. If it can't, stop: the owner decides.
2. The analyzer: D1 to D5.
3. The receiver: D6 and D7.
4. History and drawing: D8 to D13.
5. The views and the model: D14 to D21, D23 and D24.
6. The checks by hand, then speed.
7. Documents.

## 15. Documents

- A new decision with the next free number: Metal through `MTKView`, `MTLCommandQueue` instead of Metal 4 and why, one shader file, and the measured speeds.
- [Decision 1](../adr/0001-swift-and-apple-frameworks.md): remove "There is no Metal code yet."
- `AGENTS.md`: Metal stays in `Sources/KirtleUI/Display`, and `.metal` files start with the MPL 2.0 notice too.
- `docs/RUNBOOK.md`: installing Xcode's Metal toolchain, how to turn on Metal validation, the checks by hand, and the hardware check.
- The user guide: reading the display, what dBFS means here, the HF+ spike, tuning by click and keyboard, Fit Levels, Pause.
- `README.md`, `SECURITY.md` and `CHANGELOG.md`.

## 16. Done when

- [ ] Every test passes, `swift run ci` ends with `All checks passed.` on a Mac, and the **ci** check passes on GitHub.
- [ ] The checks by hand pass, and the speeds are recorded.
- [ ] The documents match the code.
- [ ] The pull request says what wasn't tested. Real radios are the likely part.

## Sources

Checked on 2026-12-30.

| | Source | Used for |
|---|---|---|
| S1 | Apple: [MTKView](https://developer.apple.com/documentation/metalkit/mtkview), [enableSetNeedsDisplay](https://developer.apple.com/documentation/metalkit/mtkview/enablesetneedsdisplay), [currentDrawable](https://developer.apple.com/documentation/metalkit/mtkview/currentdrawable), [CAMetalLayer](https://developer.apple.com/documentation/quartzcore/cametallayer), [setFragmentBytes](https://developer.apple.com/documentation/metal/mtlrendercommandencoder/setfragmentbytes(_:length:index:)) | The view, drawing on request, drawables |
| S2 | Apple: [Understanding the Metal 4 core API](https://developer.apple.com/documentation/metal/understanding-the-metal-4-core-api), [MTLCommandQueue](https://developer.apple.com/documentation/metal/mtlcommandqueue), [Synchronizing CPU and GPU work](https://developer.apple.com/documentation/metal/synchronizing-cpu-and-gpu-work) | Which command types, and at most 3 unfinished frames |
| S3 | [PyTorch issue 202529](https://github.com/pytorch/pytorch/issues/202529), and GitHub's [Xcode installation script](https://github.com/actions/runner-images/blob/main/images/macos/scripts/helpers/Xcode.Installer.psm1) | What GitHub's virtual Macs support, on its images for macOS 14, 15 and 26. The script installs the Metal toolchain with each Xcode from version 26 on |
| S4 | WWDC 2026: [Refine accessibility for custom controls](https://developer.apple.com/videos/play/wwdc2026/220/), [Modernize your AppKit app](https://developer.apple.com/videos/play/wwdc2026/289/), [Compose advanced graphics effects with SwiftUI](https://developer.apple.com/videos/play/wwdc2026/322/), [Find and fix performance issues in your Metal games](https://developer.apple.com/videos/play/wwdc2026/388/) | Adjustable controls and actions, gestures instead of mouse overrides, shader effects, measuring. No session in the WWDC 2026 list has a title about new Metal drawing for apps |
| S5 | Apple's Human Interface Guidelines: [Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility), [Charting data](https://developer.apple.com/design/human-interface-guidelines/charting-data), [Motion](https://developer.apple.com/design/human-interface-guidelines/motion), and [accessibilityChartDescriptor](https://developer.apple.com/documentation/swiftui/view/accessibilitychartdescriptor(_:)) | Section 9 |
| S6 | A throwaway model of sections 4, 7 and 8 in another language, in double precision, and the Swift prototype in section 7. Neither is in the repository | The expected values in D1 to D3 and D12 to D16. The prototype agreed on D1, D10 and D11 |

Design choices with no outside source: the frame rates, four frames to a row, the size of the history, the 35% split, the palette, the level rules, rounding clicks to 100 kHz, and the budgets.
