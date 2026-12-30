# Spec 1. Broadcast FM audio and spectrum from a recording

**Status:** proposed. Merging this file approves it for building.

Build a Swift library that turns raw samples from an RTL-SDR dongle into mono FM audio and spectrum data, and a small command line tool that runs it on a recording. No dongle, USB code, network or app change is involved.

Read [AGENTS.md](../../AGENTS.md) first. Its rules apply here, above all: don't open or recall GPL radio code, including any other FM receiver. Everything you need is on this page. If something is missing or proves wrong, stop and say so instead of filling the gap.

## 1. Scope

| In | Out, each needing its own spec |
|---|---|
| Raw 8-bit recordings at 2,400,000 samples per second | Other sample rates and file formats, such as SigMF |
| One FM station at a chosen offset from the center of the recording | Finding stations automatically |
| Mono audio at 48,000 samples per second, saved as WAV | Stereo, RDS, live playback, squelch, volume |
| Spectrum frames as numbers | Drawing them, with Metal |
| A library and a developer tool | Any change to `App/`, `KirtleUI` or `KirtleUSB` |

Why these limits:

- **Mono first.** Every station's signal carries the mono sum, and a mono receiver only has to remove the rest. Stereo builds on the same first four stages.
- **One sample rate.** 2,400,000 divides by whole numbers down to 48,000 (10, then 5), so no resampler is needed. RTL-SDR Blog gives 2.56 million as the highest rate that doesn't drop samples ([S5](#sources)), so 2.4 million is within what the dongle can deliver.
- **A tool, not the app.** Opening a file in the sandboxed app needs a new entitlement, and that needs a separate decision.

## 2. Approach

| Option | Verdict |
|---|---|
| **Accelerate (vDSP) for the filters, conversion and Fourier transform, plain Swift for the rest** | **Chosen.** It is Apple's own framework, adds no dependency and is called from Swift |
| Plain Swift throughout | The fallback for any vDSP call that fails its test here |
| Metal compute | Ruled out. [Decision 1](../adr/0001-swift-and-apple-frameworks.md) limits Metal to the display |

A throwaway prototype of sections 4 to 6, spectrum included, ran about 40 times faster than real time on an Apple M1 Pro with macOS 27.3.1 and Swift 6.4.4. It didn't read or write files. [Section 9](#9-speed) says how to measure the finished tool.

## 3. What to add

| Path | Contents |
|---|---|
| `Sources/KirtleDSP` | The library. Imports Accelerate only. No files, printing, clock or global state |
| `Sources/KirtleTestSignals` | Generates test recordings. Imports nothing but Foundation. Doesn't depend on `KirtleDSP`, so that the two can't share a mistake |
| `Sources/KirtleDecode` | Everything the tool does, as a library that tests can import. Depends on the two above. Has its own `Localizable.xcstrings`, declared as a resource like the one in `KirtleUI` |
| `Sources/kirtle-decode` | The executable. Only passes the arguments to `KirtleDecode` and exits with the code it returns. Shows no text of its own |
| `Tests/KirtleDSPTests`, `Tests/KirtleDecodeTests` | Swift Testing |

Give each target the `strict` settings in `Package.swift`. Add no product: the app doesn't use these yet. Don't make `KirtleUI` or `KirtleUSB` depend on them.

## 4. Input format

- The file has no header. Each sample is two unsigned bytes, I then Q. SigMF calls this `cu8` ([S4](#sources)).
- Convert each byte `b` to `(b − 127.5) / 127.5`. This maps 0...255 onto −1...+1 evenly. It is this project's definition: the sources we may use describe the zero level only as about the middle of the range.
- A complex tone of amplitude 1 is **0 dBFS**.
- A positive frequency is one where Q lags I by a quarter cycle: `I = cos(2πft)`, `Q = sin(2πft)`.

No header means no way to detect a wrong format for certain. The tool rejects what it can (section 8) and reports measurements that show the rest.

## 5. The receiver

Six stages, in this order. `x[n] = 0` for `n < 0` everywhere. All arithmetic on samples is `Float`. Compute coefficients in `Double`, then convert them.

| # | Stage | Rate after it |
|---|---|---|
| 1 | Convert bytes to complex samples | 2,400,000 |
| 2 | Shift the station to 0 Hz | 2,400,000 |
| 3 | Channel filter, keep 1 in 10 | 240,000 |
| 4 | FM demodulation | 240,000 |
| 5 | De-emphasis | 240,000 |
| 6 | Audio filter, keep 1 in 5 | 48,000 |

### Stage 2: shift

`y[n] = x[n] · e^(−j2πk/2400000)`, where `k = (n · offset) mod 2400000`.

Keep `k` as an integer, carried from block to block. [`vForce.sincos`](https://developer.apple.com/documentation/accelerate/vforce) computes the sines and cosines for a block at once. This keeps the phase exact however long the recording is. `offset` is a whole number of Hz from −1,100,000 to +1,100,000, which keeps the whole 200 kHz channel inside the recording.

### Stages 3 and 6: filters

Both are linear-phase low-pass filters, designed at startup with a Kaiser window ([S7](#sources)). For `n = 0 ..< N`, with `c = (N − 1) / 2`:

```
h[n] = sinc(2·fc·(n − c) / fs) · I0(β·√(1 − ((n − c) / c)²)) / I0(β)
sinc(u) = sin(πu) / (πu), and sinc(0) = 1
I0(v) = Σ ((v/2)^i / i!)²  for i = 0, 1, 2, … until a term is below 1e-17 of the sum
```

Then divide every `h[n]` by their sum, so that the gain at 0 Hz is 1. Converting the results to `Float` rounds them a little, and test T2 sets the tolerance.

| | Channel filter | Audio filter |
|---|---|---|
| Input rate `fs` | 2,400,000 | 240,000 |
| Taps `N` | 321 | 321 |
| Cutoff `fc` | 120,000 | 17,000 |
| `β` | 7.85726 | 7.85726 |
| Keep 1 in `D` | 10 | 5 |
| Must pass | 0 to 100,000 Hz, within ±0.002 dB | 0 to 15,000 Hz, within ±0.002 dB |
| Must stop | from 140,000 Hz, by at least 79 dB | from 19,000 Hz, by at least 79 dB |
| Center tap, for checking | 0.1000027 | 0.1416658 |

Why these edges: after keeping 1 in 10, 140 kHz is the lowest frequency above the pass band that folds into the 100 kHz we keep. The audio filter must remove the 19 kHz stereo pilot tone and everything above it, and keep audio up to 15 kHz.

Output `m` of a filter that keeps 1 in `D` is:

```
y[m] = Σ h[k] · x[D·m + D − 1 − k]   for k = 0 ..< N
```

Each output therefore appears as soon as its `D` inputs have arrived. The taps are symmetric, so [`vDSP_desamp`](https://developer.apple.com/documentation/accelerate/vdsp_desamp) or [`vDSP.downsample`](https://developer.apple.com/documentation/accelerate/vdsp/downsample(_:decimationfactor:filter:result:)-1g4a), which don't reverse the filter, give the same result. Keep the last `N − 1` inputs, plus any not yet used, between blocks. Apple documents that `vDSP_desamp` reads `D·(outputs − 1) + N` inputs, so check that many exist before each call. Filter I and Q separately.

### Stage 4: FM demodulation

`d[m] = arg(y[m] · conj(y[m − 1])) · 240000 / (2π · 75000)`

`arg` is the angle, greater than −π and at most +π. A deviation of +75 kHz, the maximum in the standard ([S1](#sources)), gives +1.0.

Where `y[m] · conj(y[m − 1])` is exactly zero, set `d[m]` to 0. Its angle has no meaning, and a signed zero could otherwise give ±π.

Where the product has a negative real part and an imaginary part of zero, set `d[m]` to +1.6, whichever sign that zero has. `vDSP_zvphas` can return −π there.

Also set `d[0]` to `d[32]` to 0. Counting from 0, `y[32]` is the first channel sample whose filter is full of real input, so `d[33]` is the first value computed from two such samples. Before that the phase can jump by half a turn, which would be heard as a click.

[`vDSP_zvcmul`](https://developer.apple.com/documentation/accelerate/vdsp_zvcmul) and [`vDSP_zvphas`](https://developer.apple.com/documentation/accelerate/vdsp_zvphas) suit this stage. `vDSP_zvcmul` conjugates its first operand, so pass `y[m − 1]` first. Test T4 catches a wrong sign.

### Stage 5: de-emphasis

Stations boost high audio frequencies, and the receiver undoes it. The time constant `τ` is 75 µs in the United States and 50 µs in Europe ([S1](#sources)). There is no safe default, so the caller always chooses.

```
K = 2 · 240000 · τ
y[m] = (x[m] + x[m − 1] + (K − 1) · y[m − 1]) / (1 + K)
```

This is the bilinear transform of a single RC filter. Write it as a plain Swift loop. It runs at 240 kHz because the transform's error at 15 kHz is only 0.1 dB there, and would be far larger at 48 kHz.

### Output

- `Float` audio, where ±1.0 is 75 kHz of deviation. The library doesn't clip, because noise and overmodulation can exceed it.
- `n` input samples give exactly `n / 50` audio samples, rounded down.
- The two filters together delay the audio by 0.733 ms (160 / 2,400,000 + 160 / 240,000 seconds). Demodulation, de-emphasis and the choice of which samples to keep shift the exact timing a little more, by an amount that depends on frequency. Don't compensate for any of it, and don't treat 0.733 ms as an exact alignment.

## 6. The spectrum

- Take 4,096 samples from stage 1, with no overlap, and multiply by the Hann window `w[n] = 0.5 − 0.5·cos(2πn / 4096)`.
- Take the forward Fourier transform with [`vDSP.DiscreteFourierTransform`](https://developer.apple.com/documentation/accelerate/vdsp/discretefouriertransform). Create it once and reuse it.
- Average the power `|X[k]|²` over 20 transforms ([S8](#sources)), then divide by `(Σ w[n])²`, so that a 0 dBFS tone in the middle of a bin reads 0 dB.
- Reorder so that bin 0 is the lowest frequency. Bin `b` is centered on `(b − 2048) · 2400000 / 4096` Hz from the recording's center.
- Convert to decibels with `10·log10(max(P, 1e-20))`, so that silence reads −200 dB and never infinity.

A frame covers 81,920 samples, which gives about 29.3 frames a second. Discard an incomplete frame at the end.

## 7. Library interface

This listing gives the public signatures, not source that compiles. Supply the bodies, stored state, getters and internal initializers yourself, and keep every public name, parameter, type and thrown error as shown. Everything else in the library is internal.

```swift
public enum Deemphasis: Sendable { case off, microseconds50, microseconds75 }

public enum SignalFailure: Error, Equatable, Sendable {
    case offsetOutOfRange(Int)
    case incompleteSample(byteCount: Int)
    case transformUnavailable
}

/// Complex samples with I and Q in separate arrays of equal length.
public struct IQBlock: Equatable, Sendable {
    public let i: [Float], q: [Float]
}

/// Stage 1. Throws `incompleteSample` for an odd byte count, before converting anything.
public struct SampleConverter: Sendable {
    public private(set) var sampleCount: Int
    /// Samples where I or Q is 0 or 255, which means the dongle's input was probably overloaded.
    public private(set) var saturatedCount: Int
    public init()
    public mutating func convert(_ bytes: Span<UInt8>) throws(SignalFailure) -> IQBlock
}

/// Stages 2 to 6. Noncopyable, because a copy would have its own history and drift from the original.
public struct FMReceiver: ~Copyable {
    public init(stationOffset: Int, deemphasis: Deemphasis) throws(SignalFailure)
    public mutating func process(_ block: IQBlock) -> [Float]
    public var measurements: FMMeasurements { get }
}

public struct FMMeasurements: Equatable, Sendable {
    /// Mean power after the channel filter, in dBFS and never below -200. Nil until 34 channel samples exist.
    public let channelPower: Float?
    /// How far the station is from the chosen offset, in Hz: the mean of `d` after the first 33, times 75,000.
    /// Nil until 34 channel samples exist, or if every one of those `d` values came from a zero product.
    public let carrierOffset: Float?
}

public struct SpectrumFrame: Equatable, Sendable {
    public let firstSample: Int
    /// 4,096 levels in dBFS, lowest frequency first.
    public let levels: [Float]
    public static func frequency(ofBin bin: Int) -> Double
}

public struct SpectrumAnalyzer: ~Copyable {
    public init() throws(SignalFailure)
    public mutating func process(_ block: IQBlock) -> [SpectrumFrame]
}
```

Rules:

- A block can be any length, including zero. Splitting a recording differently must not change the result (test T7).
- `FMReceiver` and `SpectrumAnalyzer` are for one task at a time. Don't mark them `Sendable`. A later live receiver will own them inside an actor.
- Accumulate measurements in `Double`. Leave out the first 33 channel samples, so the first measurement needs 34, which is 340 input samples. Convert the mean power with `10·log10(max(P, 1e-20))`, the same floor as the spectrum.
- A sample counts once as saturated, even if both I and Q are at a limit.
- No force unwraps, `try!`, `@unchecked Sendable` or `nonisolated(unsafe)`. Where vDSP needs a pointer, keep it inside one `withUnsafe…` closure and check every length first.

## 8. The tool

### Decode

Run on Mac, in the repository folder:

```sh
swift run -c release kirtle-decode decode recording.cu8 --offset 300000 --deemphasis 75 --output station.wav
```

All three options are required. `--deemphasis` accepts 50 or 75. The output name must end in `.wav`, in any letter case.

1. Check the arguments, then the input, then the output, before processing anything.
2. Open the input once, read-only and without blocking (`O_RDONLY | O_NONBLOCK | O_CLOEXEC`), so that a pipe can't make the tool wait. Take the file type and size from that descriptor with `fstat`, and the header check and all samples from the same descriptor. Never go back to the path, because the file there could have been replaced.
   - Read up to 480,000 bytes at a time, and process each block and write its audio before the next read, so memory use doesn't grow with the file. Stop at the size found at the start. Bytes added later are ignored.
   - A read that returns fewer bytes than asked is normal, so keep reading. Only a read that returns 0 bytes before that size means the file shrank. Retry a read that fails with `EINTR`.
   - A read can end in the middle of a sample. Hold the odd byte and put it in front of the next read, so the converter only ever gets whole samples. Leave a byte out, with the warning below, only when it is the last one of a file with an odd size.
   - Collect the first 4 bytes, over several reads if needed, before checking the header. They are samples too, so decode them.
3. Write the WAV with [`AVAudioFile`](https://developer.apple.com/documentation/avfaudio/avaudiofile): 48,000 Hz, one channel, 16-bit signed little-endian integers, with a matching `pcmFormatInt16` interleaved processing format, so that it converts nothing. Convert samples yourself as `round(clamp(x, −1...1) · 32767)` and count the clamped ones.
4. Apple documents that `AVAudioFile` overwrites an existing file. So write to a file ending in `.wav` in a new [`itemReplacementDirectory`](https://developer.apple.com/documentation/foundation/filemanager/url(for:in:appropriatefor:create:)) for the output's volume, call [`close()`](https://developer.apple.com/documentation/avfaudio/avaudiofile/close()), then check it and publish it.

   `close()` reports no error, so check the file before it is published. Open it again with `AVAudioFile` and confirm the sample rate, channel count, 16-bit format and expected number of frames. Then read it to the end in blocks and confirm that every frame arrives. If anything differs, fail with exit code 74.
5. Publish with one call to `renamex_np` and the `RENAME_EXCL` flag, documented in the `rename(2)` manual page. It moves the file in one step and fails with `EEXIST` if the name is taken, even if another program took it a moment ago. So an incomplete file never appears under the final name, and an existing file is never replaced. Don't use `moveItem`. The check in step 1 only saves the person from waiting for a result that can't be saved. If the disk doesn't support the flag (`ENOTSUP`), fail with exit code 73 and suggest saving to another disk. Never fall back to a plain rename.
6. A successful publish is the point of no return: the output is complete and stays, whatever happens next.
7. Remove the temporary directory on success and on every handled failure. If removing it fails, add the warning "A temporary folder could not be removed." The exit code stays what it already was, 0 after a successful publish. If the person interrupts the tool, the folder may be left behind. An interruption before the publish leaves nothing under the final name, and one after it leaves the complete output.

Print progress to standard error as ten lines, `10%` to `100%`, each once and in order. A small file can pass several of them in one read, so print every one it passes. After the publish, print this report to standard output. Use the same number format whatever the Mac's region, with a point for decimals and a comma for thousands. Carrier and Spectrum frequencies are rounded to whole Hz and always have a sign, chosen after rounding: `+` for zero and above, and `-` below. A level that rounds to zero is `0.0`, never `-0.0`. The values here are examples:

```
Read       60.0 s (144,000,000 samples)
Wrote      station.wav, 60.0 s, 0 samples limited
Channel    -6.0 dBFS
Carrier    +12 Hz from the chosen offset
Overload   0.00% of samples
Spectrum   strongest at +300,000 Hz, -14.2 dBFS (average of 1,757 frames)
Speed      25.0x real time
```

The **Spectrum** line covers every complete frame. For each bin, convert its level back to linear power (`10^(level / 10)`), average that over the frames, and only then pick the strongest bin and convert it to decibels. If bins tie, take the lowest frequency. Keep one running sum of 4,096 `Double` values, not the frames themselves.

**Speed** is the length of the recording divided by the time taken. Measure the time with `ContinuousClock`, from just before the input is opened until the output is published. That includes reading, processing, the spectrum, writing and checking the WAV. It leaves out building, launching, cleaning up and printing the report.

A short recording can be too short to measure. Print these lines instead, and skip the carrier warning:

```
Channel    not measured
Carrier    not measured
Spectrum   not measured
```

Channel needs 340 samples (680 bytes) and Spectrum needs 81,920 samples (163,840 bytes). Carrier is also not measured when `carrierOffset` is nil because the channel is silent.

Print a warning, without failing, when:

- more than 0.1% of samples are saturated: "The recording is overloaded. Record it again with less gain."
- the carrier is more than 10,000 Hz from the offset: "The offset may be wrong, or there may be no station there."
- the file has an odd number of bytes: "The last sample is incomplete and was left out."

These thresholds are design choices, not standards.

### Generate

```sh
swift run -c release kirtle-decode generate test.cu8 --seconds 60 --offset 300000
```

Writes a synthetic recording to try the decoder on, as raw `cu8` bytes. The output name must end in `.cu8`, in any letter case. Steps 4 to 7 above apply to it too, with these differences for a raw file: write it with `write`, continuing after a partial write and retrying `EINTR`, treat a failed `write`, `fsync` or `close` as exit code 74, and confirm the size with `stat` instead of reopening it as audio. Both options are required: `--seconds` is a whole number from 1 to 600, and `--offset` has the same range as in decode. It makes the signal in blocks of at most 480,000 bytes and writes each before making the next, so memory use doesn't grow with the length. It prints the same ten progress lines, and ends with the **Wrote** line of the report, such as `Wrote      test.cu8, 60.0 s`. The signal is the stereo multiplex in section 10 with amplitude 0.5, no pre-emphasis and no noise. Its left and right channels both play an 800 Hz tone for one second, then 1,200 Hz for the next, repeating, at 0.5. Exactly: `L = R = 0.5·sin(2πft)` with `t = n / 2400000`, where `f` is 800 while the whole part of `t` is even and 1,200 while it is odd. Someone listening to the decoded file should hear two clean alternating tones, with no hiss, clicks or whistle.

### Failures

Every failure prints one line to standard error that says what happened and what to do, leaves no output file, and exits with one of these codes. Warnings go to standard error too.

| Exit code | When |
|---|---|
| 0 | Success, with or without warnings |
| 64 | A wrong, missing, repeated or unknown argument. After the one line, also print the usage |
| 65 | The input is empty, shorter than one audio sample (100 bytes), longer than 12 hours (207,360,000,000 bytes, which keeps the WAV under its 4 GB limit), or starts with `RIFF` or `RF64` ("This looks like a WAV file. The tool needs raw 8-bit samples.") |
| 66 | The input is missing, unreadable or not a regular file |
| 70 | The library can't start, which includes `transformUnavailable`, or it reports an error that the checks above should have prevented. Don't go on without the spectrum |
| 73 | The output already exists, its folder is missing or not writable, a temporary folder can't be made for it, or the disk doesn't support a safe publish |
| 74 | Reading or writing failed partway, including a file that shrank or a full disk, or the publish failed for a reason not listed under 73. When a call reports an error, include it as described below. When every call succeeded but a check failed, such as a file that shrank or a wrong length, there is no system error, so say which check failed and never print a leftover `errno` |

Never print a full path or a folder name, so that a pasted report doesn't reveal someone's folders. This rule wins over every other:

- Show only the last part of a file's name, in the report as well as in messages, and use one function for both. Replace control characters, including line breaks, with `?`, so that each message stays on one line.
- Describe a system error with `strerror` for an `errno` value, or with only the domain and code of an `NSError`. Never print `localizedDescription`, `userInfo` or an interpolated error, because those can contain a path.

Text people read goes in the tool's own `Localizable.xcstrings`, as `AGENTS.md` requires, in English only. Use the symbols that the build generates from it, as `KirtleUI` does, with `String(localized:)`. This is why the tool's code is in a library: in Swift 6.4.4, a test target can't build against an executable that uses those symbols. Format numbers first, then insert them into the text as strings, so that the region can't change them.

## 9. Speed

1. In a release build on the maintainer's Mac, generate a 60-second recording and decode it three times. Record the middle one of the three speeds it reports (section 8 defines the timing), and the Mac's chip.
2. The budget is **at least 10 times real time**, spectrum and file access included, on one thread. That leaves most of a core free for USB, drawing and sound once the receiver is live. The number is a design budget, not a measured result.
3. If it misses the budget, stop and report the time spent in each stage. Don't add threads or change the design on your own.
4. Write the result into a new decision, `docs/adr/0006-signal-processing.md`: Accelerate from Swift, why, and the measured speed.

Measure speed on a Mac only, never as a test in `swift run ci`. GitHub's runner is shared, so its speed varies. The whole CI job must finish within the workflow's 20-minute limit. If the new tests bring it close, say so, and leave the workflow alone.

## 10. Proof that it works

### Where test signals come from

Tests generate every signal in code, from a fixed seed. **Never commit a recording of real radio**, even a short one. A recording of a station contains its programs, which belong to other people. We looked for an openly licensed FM broadcast recording in this format and found none we could confirm.

Once the generated signals pass, the owner may also decode a recording made on their own Mac and listen to it. It stays off GitHub, and passing doesn't depend on it.

`KirtleTestSignals` works in `Double`:

- **FM:** `z[n] = A · e^(j(2π·75000·Σm/2400000 + 2π·offset·n/2400000))`, where `Σm` is the running sum of the modulating signal `m` up to `n`, and `m = 1` means 75 kHz of deviation.
- **Stereo multiplex** ([S1](#sources), [S2](#sources)): `m = 0.9·(M + S·sin(2π·38000t)) + 0.09·sin(2π·19000t) + 0.03·sin(2π·57000t)`, with `M = (L + R)/2` and `S = (L − R)/2`. The last term stands in for a data signal above the stereo band.
- **Noise:** Gaussian and independent on I and Q, from a seeded generator, added before the conversion to bytes. For a carrier of amplitude `A` and a carrier-to-noise ratio `R`, as a plain ratio in 200 kHz of total complex bandwidth, the standard deviation on each of I and Q is `σ = A·√(2400000 / (2 · 200000 · R))`. For T10 that is 0.0612372 at 20 dB and 0.0193649 at 30 dB.
- **Bytes:** `round(127.5·x + 127.5)`, limited to 0...255.

### Tests

Unless a row says otherwise: 0.5 seconds of signal, amplitude 0.5, offset +300,000 Hz, a 1,000 Hz tone at `m = 0.9`, de-emphasis off, converted to bytes, with the first 2,400 audio samples ignored. A test that runs the tool's decode uses `--deemphasis 75` instead, because the tool has no off setting, and expects T5's level for it. Fit a sine of the known frequency plus a constant by least squares. **Level** is the fitted amplitude, and **SINAD** is the tone's power over the power of everything left after the fit.

| # | Test | Pass | Model |
|---|---|---|---|
| T1 | All 256 byte values convert. Samples with I, Q, both or neither at 0 or 255 | Exact formula within 1e-6. Each saturated sample counts once | |
| T2 | Both filters' response, summed directly from the taps. Channel filter: every 100 Hz from 0 to 1,200,000, and every 10 Hz from 95,000 to 105,000 and from 135,000 to 145,000. Audio filter: every 10 Hz from 0 to 120,000 | The table in section 5. Symmetric. Sum is 1 within 1e-6 | −80.1 and −79.3 dB |
| T3 | Level at 1,000, 10,000 and 15,000 Hz, at offsets 0, +300,000, −250,000 and +1,000,000 | 0.9 within 0.1 dB. SINAD at least 70 dB | At most 0.06 dB off. 77.8 dB or better |
| T4 | Two separate recordings, each with a new receiver, at a steady deviation of +10,000 Hz and of −10,000 Hz | Audio +0.13333 and −0.13333, within 0.0005. `carrierOffset` +10,000 and −10,000 Hz, within 10 Hz. `channelPower` −6.02 dBFS within 0.05 | 0.13333 |
| T5 | De-emphasis 50 and 75 at 400, 1,000, 5,000, 10,000 and 15,000 Hz, `m = 0.3` | Within 0.25 dB of `−10·log10(1 + (2πfτ)²)` | At most 0.17 dB off |
| T6 | Stereo multiplex, tone of 0.9 on the left only | Level 0.405 within 0.1 dB. SINAD at least 60 dB | 0.405 and 71.2 dB |
| T7 | The same bytes in one block, in blocks of 2, of 9,998 and of random even sizes, with de-emphasis off, at 50 and at 75. Compare from the very first audio sample | Same count. Every audio sample within 1e-5, `channelPower` within 0.001 dB, `carrierOffset` within 0.1 Hz. The same number of spectrum frames, each with the same `firstSample`, and every level above −100 dB within 0.01 dB | |
| T8 | Stereo multiplex with `L = −R`, 3,000 Hz at 0.9 | Audio at most −70 dB RMS relative to 1.0 | −80.7 dB |
| T9 | A second station 200,000 Hz away and 20 dB stronger, amplitudes 0.05 and 0.5, its tone 2,500 Hz | Level 0.9 within 0.1 dB. SINAD at least 50 dB | 55.3 dB |
| T10 | Noise 20 and 30 dB below the carrier in 200 kHz, amplitude 0.25 | SINAD within 1 dB of theory, below | 44.7 and 54.7 dB. Theory 44.7 and 54.7 |
| T11 | An unmodulated carrier, from the first sample | Every audio sample from −0.001 to 0.001, so no click at the start | 0.00008 or less |
| T12 | Every byte 127 at offset 0, all-zero floats, and an empty block | Finite output everywhere. The first two give audio from −1e-6 to 1e-6. All-zero floats give a `channelPower` of −200 and a nil `carrierOffset` | |
| T13 | Whole inputs of 0, 1, 49, 50, 51, 99, 339 and 340 samples | `n / 50` audio samples, rounded down. Measurements are nil up to 339 and present at 340 | |
| T14 | Spectrum of a tone of amplitude 0.5, given as floats, in three runs: at −300,000, 0 and +300,000 Hz | Peak in bin 1,536, 2,048 and 2,560 at −6.02 dB within 0.05, neighbors 6.02 dB lower within 0.05. `frequency(ofBin:)` gives the tone's signed frequency for that bin, and exactly −1,200,000, −585.9375 and +585.9375 for bins 0, 2,047 and 2,049. Then 20 separate frames, each with the +300,000 Hz tone in only one of its 20 transforms, a different one each time, and zeros in the rest: peak −19.03 dB within 0.05 in every one. Then one input of three frames through one analyzer, the −300,000 Hz tone, zeros, and the +300,000 Hz tone: the first and last peak in bins 1,536 and 2,560 at −6.02 dB within 0.05, every level of the middle one is −200 dB, and `firstSample` is 0, 81,920 and 163,840 | −6.02, and 6.02 lower. −19.03 by arithmetic |
| T15 | Spectrum of noise alone, with no carrier: Gaussian, zero mean, standard deviation 0.1 on each of I and Q, given as floats | The mean over all bins of one frame, taken in linear power and then converted, is −51.35 dB within 0.2 | −51.37 |
| T16 | Spectrum of all-zero floats, with inputs of 81,919, 81,920 and 245,760 samples | 0, 1 and 3 frames. `firstSample` is 0, 81,920 and 163,840. Every level −200 dB | |
| T17 | Offsets 1,100,001 and −1,100,001, and an odd byte count | The matching `SignalFailure`. ±1,100,000 is accepted. After the odd byte count, the converter's two counts haven't changed | |
| T18 | The tool: a round trip through real files, reopened with `AVAudioFile` | 48,000 Hz, mono, 16-bit, right length, expected tone. Every sample in the file, from the first and with its sign, is within 1 step of the library's audio for the same bytes, converted in the test with step 3's formula. The ten progress lines in order on standard error, and the report on standard output. Apart from the speed, every value in the report is the one the library gives for the same bytes, rounded as shown in section 8. The report's numbers are the same under `en_US` and `de_DE`, leaving out the speed | |
| T19 | Conversion to 16 bits of −1.5, −1, −0.5, 0, 0.5, 1 and 1.5 | −32767, −32767, −16384, 0, 16384, 32767 and 32767, with 2 samples limited | |
| T20 | The tool: inputs of 100, 660, 680, 163,838 and 163,840 bytes | Exit code 0. Below 680 bytes, Channel and Carrier say `not measured` and there is no carrier warning. From 680 bytes, both have a value. Spectrum says `not measured` below 163,840 bytes and has a value from there | |
| T21 | The report's spectrum average, over two frames where bin A is at 0 and then −20 dB, bin B is at −2 dB in both, and every other bin is at −100 dB. Then the same without bin B, and a tie | B wins at −2.00 dB, although A has the highest single level. Without B, A wins at −2.97 dB. Both within 0.01. The lower frequency wins the tie | |
| T22 | The tool: each warning in section 8, just below and just above its limit, with the carrier off in both directions, and an odd byte count. Then the function that decides on warnings, given exactly 0.1% saturated, +10,000 Hz and −10,000 Hz | The right warning on standard error, or none. None at the exact limits. Exit code 0 | |
| T23 | The input during a decode: bytes added, the file cut short, and the path replaced by another file | Added bytes ignored. Exit code 74 for a cut file, with a message that says the file got shorter and shows no system error. The original file's audio after a replacement | |
| T24 | The output name taken after the first checks and before publishing | Exit code 73. The other file's contents unchanged | |
| T25 | Removing the temporary directory fails, after a publish and after a failure | The warning. The output stays, with code 0, or the original failure code stays | |
| T26 | The tool: every separate condition in every row of the failure table that a test can cause, for both commands. For the 12-hour limit, call the function that checks the size with 207,359,999,999, 207,360,000,000 and 207,360,000,001 bytes, without making such a file. For the short limit, use a file of 99 bytes. Call the function that reads the arguments with `--seconds` 1 and 600, and `--offset` −1100000 and 1100000. Hand `transformUnavailable` to the tool in place of a working spectrum, for exit code 70. Include a pipe as input, and these arguments: a missing, repeated or unknown option, a wrong file ending, `--deemphasis 60`, `--offset 1100001`, `--offset 1.5`, `--seconds 0` and `--seconds 601` | Right code and message, without waiting. Only the largest of the three sizes is refused. The four values at the limits are accepted. With several faults at once, the arguments are reported first, then the input, then the output. No output or temporary file left. An existing output is unchanged | |
| T27 | Failures, a successful decode and a successful `generate`, all inside a folder with a distinctive name. One failure and both successes have a line break in the output's file name | The folder's name appears in neither output stream. Each message is one line. The **Wrote** line shows only the file's name, with `?` for the line break | |
| T28 | Measurements over a change: 0.3 seconds of amplitude 0.5 at +10,000 Hz, then 0.2 seconds of amplitude 0.25 at −4,000 Hz, with continuous phase. Read them after the first part and after both. Repeat with blocks of 100,001 samples | First −6.02 dBFS and +10,000 Hz, then −7.57 dBFS and +4,400 Hz, within 0.05 dB and 20 Hz | −6.02 and 10,000.0, then −7.57 and 4,400.3 |
| T29 | An input of 1,000,001 bytes, delivered in full reads, and again in reads of random odd sizes up to 9,999 that start with 1, 3 and 99, so that the header and samples are split. Record the size of every read asked for | No read asks for more than 480,000 bytes, and none is asked for until any audio from the bytes already read is written. The converter receives exactly the original bytes in order, always in whole samples, and only the final odd byte is left out. The sample counts, warnings and exit code are identical. Audio differs by at most 1 step of the 16-bit scale, and measurements by at most T7's tolerances. Two more inputs, 200 bytes long and starting with `RIFF` and `RF64`, read as 1 byte, then 3, then the rest, give exit code 65 and no output | |
| T30 | The check of the temporary WAV, in separate runs: the file cut short after `close()`, a check that is told the wrong format or number of frames, a read that fails after the first block with frames still left, a read that ends early without an error, and a normal run | Exit code 74 for all but the last, with no output file or temporary folder left. The message names the failed check, and shows a system error only where a call reported one. In the normal run, the check has read every frame before the publish | |
| T31 | The tool: `generate` for 3 seconds at an offset of −250,000 Hz, then decoded by the library at that offset. Fit 0.05 to 0.95, 1.05 to 1.95 and 2.05 to 2.95 seconds separately. Then check the file's own bytes, below | Exit code 0 and exactly 14,400,000 bytes, every one within 1 of the test's own value and at least 99.9% of them equal. The ten progress lines, and `3.0 s` in the **Wrote** line. 800 Hz, 1,200 Hz, then 800 Hz again, each with a level of 0.45 within 0.1 dB and SINAD of at least 60 dB | 0.45, and 72.7 dB or better. 99.99% of bytes equal when the phase is summed in a different way |
| T32 | `generate` for 1 second in separate runs, recording the order and size of every block made and every write asked for: writes that accept only part of the data, a write interrupted by `EINTR`, a failure of each of `write`, `fsync` and `close`, a raw file cut short before the size check, and the output name taken before publishing | No block or write is larger than 480,000 bytes. A block is made only after the one before it is completely written, and none is made after a failed write. The first two give the same bytes as a normal run. Each failure and the short file give exit code 74. The message for the short file names the failed check and shows no system error. The taken name gives 73, with the other file unchanged. No run but the first two leaves an output file of its own, and none leaves a temporary folder | |
| T33 | Stage 2 alone, over 5,000,000 samples of 1 + 0j at an offset of 1,099,999 Hz, in blocks of 99,991 | Every output matches the formula, worked out separately in `Double` from the integer `k`, within 1e-6 | |
| T34 | The tool: one recording of a 10,000 Hz tone at `m = 0.3` and an offset of −250,000 Hz, decoded with `--deemphasis 50` and again with 75 | Levels in the two WAV files within 0.25 dB of T5's formula, which is 0.3 lowered by 10.36 dB and by 13.66 dB | 10.43 and 13.73 dB lower |
| T35 | The angle step of stage 4 on its own, given the products 1, j, −j, −1 + 0j and −1 − 0j, and zero with every combination of signs | 0, 0.8, −0.8, 1.6, 1.6 and 0, within 1e-6 | |
| T36 | An impulse of 1 at input index 0, then 999 zeros, through each filter on its own, in one block and in blocks of 7 | Output `m` is `h[D·m + D − 1]` while that index is below 321, then zero, within 1e-6. That is 32 values for the channel filter and 64 for the audio filter | Exact |
| T37 | The whole receiver against a plain `Double` version of section 5, written in the test from the formulas without Accelerate or `KirtleDSP`. 120,000 samples, at each de-emphasis setting, compared from the very first audio sample | 2,400 audio samples, each within 1e-5 | 0.0000003 or less |
| T38 | A decode in separate runs: a read interrupted by `EINTR`, a read that fails, a WAV write that fails, and a publish that fails with `ENOTSUP` and with `EIO` | The first gives the same WAV samples as a normal run. The others give exit codes 74, 74, 73 and 74, with no output file or temporary folder left | |
| T39 | The tool: a 1,000 Hz tone at `m = 1.2`, decoded with `--deemphasis 75` | The report's count of limited samples equals the number of the library's audio samples above 1 or below −1, and isn't zero | About 6,000 of 24,000 |
| T40 | The function that formats the report, given the values behind the example in section 8, then a carrier of −12, −0.2 and 0 Hz, and a channel level of −0.04 dBFS. The function that works out the speed, given 60 seconds of recording and 2.4 seconds taken | The example's text exactly, then `-12 Hz`, `+0 Hz`, `+0 Hz` and `0.0 dBFS`. 25.0 | |
| T41 | One spectrum frame of T15's noise against a plain `Double` version of section 6, written in the test from the formulas without Accelerate. Only bins 0, 1, 700, 2,047, 2,048, 2,049, 3,000 and 4,095, to keep it quick | Each level within 0.01 dB | 0.000002 dB |

T31 also proves that the generated file holds exactly the specified signal, including the parts the receiver is built to remove. In the test itself, without `KirtleTestSignals` or `KirtleDSP`, work out every byte in `Double` from the formulas in section 10, and compare it with the file.

T18, T21 to T26, T29 to T32 and T38 need the tool's steps to be separate internal functions, with internal hooks that tests can set for reading, for making a block of the raw file and writing, syncing and closing it, for writing the WAV and reading it back, for creating the spectrum analyzer, for the region, for the moments before checking and before publishing, for publishing, and for removing the temporary directory.

For T10, theory comes from the standard result that noise after FM demodulation rises with the square of frequency ([S6](#sources)). With carrier-to-noise ratio `R` as a plain ratio in 200 kHz, and `H` the audio filter's response:

```
signal = (0.9 · 75000)² / 2
noise  = ∫ f² · |H(f)|² df / (R · 200000)   for f from 0 to 24,000 Hz
SINAD  = 10·log10(signal / noise)
```

The **Model** column comes from a separate throwaway model of this page's formulas, in another language and in double precision. It isn't in the repository. It shows that the limits can be met. The Swift prototype in section 2 agreed with it on the checks it covered: parts of T3 to T5, T7, T11 and T14. The Swift code you write must still prove itself. If a test fails, find the cause. Never loosen a limit without the owner's approval.

### One new CI rule

Tracked files must not include recordings. In `Sources/ci`, reject any path whose file name contains a period and has, after its last period, exactly one of these extensions: `cu8`, `cs8`, `cs16`, `cf32`, `iq`, `sigmf`, `sigmf-data`, `wav`, `caf`, `aif`, `aiff`, `mp3`, `m4a` or `flac`, in any letter case. `checkPolicy()` skips files that aren't text before it calls `Policy.violations`, and it reads each file whole, so check the path first. For a rejected path, record the problem and go on to the next one without opening the file, because a recording can be larger than memory. Put this step in a function that takes the file reader as a parameter, and test that a rejected path never calls the reader. Reject every symbolic link in the same step, whatever its name, because it could lead to a recording. Reject a path too when any folder on the way to it, from the repository's root down, is a link: Git can still list a file after its folder was replaced by one. Look at the link itself, before the existing `fileExists` filter, which follows links and drops broken ones. Test a link named `fixture.txt` that points to a `.cu8` file, a broken link, and an ordinary file listed under a folder that is a link: all are rejected and none calls the reader. The repository has no links today. After the loop, `checkPolicy()` reads the entitlements file a second time, which would follow a link. Remove that read, and check the entitlements on the data the loop has already read. CI must still fail when that file is missing, rejected or invalid. Test each of those, with a link at that path for the rejected case, which must not call the reader. Also test that `a/B.WAV`, `.wav` and `x.sigmf-data` are rejected, and that `docs/mywav`, `wav/notes.md` and `iq.swift` are allowed. Add each extension to `.gitignore` in the form `*.wav`.

## 11. Security and privacy

- Treat a recording as untrusted. Sizes are checked before use, index arithmetic can't overflow within the 12-hour limit, and no byte value can cause a crash.
- Nothing is sent, logged or stored except the file the person names and the temporary folder it is built in. No entitlement, dependency or permission changes.
- The report contains measurements and a file name, never a path.

## 12. Order of work

Write the failing tests first at each step, and run `swift run ci` at the end of each.

1. The targets, the CI rule and `KirtleTestSignals`, tested by checking the FM formula against a hand-computed case.
2. Conversion, filters and shift: T1, T2, T33 and T36.
3. Demodulation, de-emphasis and the receiver: T3 to T13, T17, T28, T35 and T37, leaving out T7's spectrum part.
4. The spectrum: T14 to T16, T41 and the rest of T7.
5. The tool: T18 to T27, T29 to T32, T34 and T38 to T40.
6. Measure speed, then write decision 6.
7. Update `README.md` (what works), `AGENTS.md` (where things are), `docs/RUNBOOK.md` (how to use the tool), `SECURITY.md` (recordings are untrusted) and `CHANGELOG.md`.

## 13. Done when

- [ ] Every test above passes, `swift run ci` ends with `All checks passed.` on a Mac, and the **ci** check passes on GitHub.
- [ ] The measured speed meets the budget, or the owner has decided what to do.
- [ ] The owner has listened to a decoded `generate` file and heard two clean tones.
- [ ] The documents in step 7 match the code.
- [ ] The pull request says what wasn't tested. A real recording is the likely one.

## Sources

Checked on 2026-12-30 unless a row says otherwise.

| | Source | Used for |
|---|---|---|
| S1 | [ITU-R BS.450-4](https://www.itu.int/rec/R-REC-BS.450-4-201910-I/en) (2019), sections 1 and 2.2 | 75 kHz deviation, 50 and 75 µs, stereo multiplex |
| S2 | [47 CFR 73.310](https://www.law.cornell.edu/cfr/text/47/73.310) and [73.322](https://www.law.cornell.edu/cfr/text/47/73.322) | 100% modulation is 75 kHz, audio from 50 to 15,000 Hz, pilot at 19 kHz |
| S3 | Apple's pages linked above, and [What's new in Swift](https://developer.apple.com/videos/play/wwdc2026/262/) from WWDC 2026 | The calls to use. We found no WWDC 2026 session whose title names Accelerate or audio, in a listing we could read only in part |
| S4 | [SigMF specification](https://github.com/sigmf/SigMF/blob/sigmf-v1.x/sigmf-spec.md) | The name and layout of `cu8` |
| S5 | [About RTL-SDR](https://www.rtl-sdr.com/about-rtl-sdr/) and a description of [raw sample formats](https://www.sdrstore.eu/iq-samples-explained-iq-data-recording-formats-file-size/) | Sample rates, and that raw RTL-SDR samples are unsigned 8-bit |
| S6 | S. Haykin, *Communication Systems*, the chapter on noise in FM | T10. Not reopened. The model agrees with the formula |
| S7 | A. Oppenheim and R. Schafer, *Discrete-Time Signal Processing*, on the Kaiser window and the bilinear transform | Stages 3, 5 and 6. Not reopened. The model agrees with the results |
| S8 | P. Welch, "The use of fast Fourier transform for the estimation of power spectra" (1967) | Averaging in section 6. Not reopened |
