# Spec 2. Live FM from Airspy radios

**Status:** ready to build.

Make the app receive broadcast FM, live and out loud, from an Airspy Mini, an Airspy R2 or an Airspy HF+ Discovery.

Read [AGENTS.md](../../AGENTS.md) first. Everything about the radios that you need is on this page, taken from the maker's own published code ([S1, S2](#sources)). Don't go looking for more, online or on disk, and don't fill a gap from memory. If something is missing or proves wrong, stop and say so.

**No Airspy radio was available when this was written.** Tests use a scripted radio. Nothing in the documents, the app or a commit may say that reception works until someone has tried it with the real thing.

## 1. Scope

| In | Out, each needing its own spec |
|---|---|
| Attach, open, identify, start and stop the three radios | Any other radio. The RTL-SDR Blog V4 stays as it is: it can be opened but can't receive |
| Broadcast FM from 76.0 to 108.0 MHz, mono | Other bands and modes, such as shortwave and AM, stereo, RDS |
| One sample rate per radio, chosen by the app | The wider rates. They only matter once there is a spectrum to look at |
| Station, region, gain, Listen and Stop, signal level, lost samples | Spectrum display, scanning, saved stations, recording |
| Keeping the bias tee off | Turning it on |

What was left out on purpose, and why it is safe to:

- **The maker's conversion filter for the Mini and R2.** Their radios send real samples. The receiver already shifts and filters, so it can take the station straight out of those (section 5).
- **The maker's image correction for the HF+.** The station is received 200 kHz away from the center, so the radio's own center spike is filtered out. Without correction, a strong station 400 kHz below the chosen one can leak in faintly. FM mostly suppresses a weaker signal, but how much is heard on a real radio is untested.
- **The HF+ calibration.** It corrects errors that are tiny next to an FM channel. Leaving it out means the app doesn't touch the stored configuration at all.
- **Retuning while playing.** A new station stops and starts the radio, which leaves a short gap.
- **Matching the radio's clock to the Mac's.** The two differ slightly, so the sound will skip briefly once in a while (section 6).

## 2. Safety rules

1. **The app can't express a dangerous command.** `KirtleUSB` has one internal enum per radio family that lists every vendor request the app may send. It is the only way to send one. It has no case for anything else, and in particular none that erases or writes flash, writes configuration, or writes a clock chip, tuner register or arbitrary pin. No function takes a raw request number from outside that enum. Test A1 pins the list.
2. **Never send a vendor request to a radio that isn't one of these three.** The V4 gets none.
3. **The bias tee stays off.** The app sends "off" when it opens a radio, because another program may have left it on. It has no way to send "on".
4. **Treat everything a radio sends as untrusted.** Check every length and count before use. Never crash, and never allocate from an unchecked number.
5. Don't read, show or log a serial number. The HF+ reply in section 4 contains one next to the board number: take the first four bytes and drop the rest at once.
6. No new entitlement, network access or stored data. Playing sound needs no entitlement.

## 3. What to add and change

| Path | Contents |
|---|---|
| `Sources/KirtleUSB` | The two radio drivers, the USB link they use, and the public `Radio` protocol |
| `Sources/KirtleDSP` | Sample converters for both radio families, and `FMReceiver` at more rates |
| `Sources/KirtleReceiver`, new | Connects a radio's samples to the receiver and the speakers. Depends on `KirtleDSP` and `KirtleUSB`. The only target that imports AVFAudio, apart from `KirtleDecode` |
| `Sources/KirtleUI` | The controls, status and text. Now also depends on `KirtleReceiver` |
| `Sources/KirtleUI/Acknowledgements.txt` | Already written. Don't edit it. Declare it as a resource |
| `App/KirtleSDR/KirtleSDRApp.swift` | A second window for the acknowledgements, opened from the Help menu |
| `Sources/ci/Policy.swift` | Allow email addresses in `Sources/KirtleUI/Acknowledgements.txt` and nowhere else. The licenses require the notices to be complete |
| `Tests/…` | Section 9 |

Existing behavior to keep: `kirtle-decode` and all of its tests, unchanged. The names `Dongle`, `DongleEvent` and `DongleSource` also stay, though the text people see changes to "radio".

## 4. The radios

### Identity

| Radio | USB vendor | USB product | Alternate setting of interface 0 | Endpoint |
|---|---|---|---|---|
| Airspy Mini, Airspy R2 | `0x1d50` | `0x60a1` | 0 | `0x81`, bulk in |
| Airspy HF+ Discovery | `0x03eb` | `0x800c` | 1, which must be selected first | `0x81`, bulk in |

Add both to the Accessory Access matching criteria, next to the V4. Use configuration 1, set as the app already does. Check for the bulk endpoint after selecting the alternate setting.

The Mini and the R2 share an identity, and nothing in the published code tells them apart. Show the product name that the radio reports over USB, falling back to "Airspy" or "Airspy HF+". Don't guess the model.

### Control requests

All are vendor requests to the device (`bmRequestType` `0xC0` to read, `0x40` to write) with a 500 ms timeout. Send them with `IOUSBHostDevice`'s device request method. Numbers are little-endian unless a row says otherwise. A read that returns fewer bytes than the table says is a failure, except where noted.

**Airspy Mini and R2**

| Purpose | Direction | Request | Value | Index | Data |
|---|---|---|---|---|---|
| Receiver off or on | write | 1 | 0 or 1 | 0 | none |
| Set sample rate | read | 12 | 0 | position in the rate list | 1 byte, ignored |
| Set frequency | write | 13 | 0 | 0 | 4 bytes, Hz |
| LNA gain | read | 14 | 0 | 0 to 14 | 1 byte, ignored |
| Mixer gain | read | 15 | 0 | 0 to 15 | 1 byte, ignored |
| VGA gain | read | 16 | 0 | 0 to 15 | 1 byte, ignored |
| LNA automatic gain off | read | 17 | 0 | 0 | 1 byte, ignored |
| Mixer automatic gain off | read | 18 | 0 | 0 | 1 byte, ignored |
| Bias tee off | write | 21 | 0 | 45 (port 1 shifted left by 5, plus pin 13) | none |
| Number of sample rates | read | 25 | 0 | 0 | 4 bytes |
| Sample rates | read | 25 | 0 | the number | 4 bytes each, Hz |
| Packing off | read | 26 | 0 | 0 | 1 byte, ignored |

**Airspy HF+ Discovery**

| Purpose | Direction | Request | Value | Index | Data |
|---|---|---|---|---|---|
| Receiver off or on | write | 1 | 0 or 1 | 0 | none |
| Set frequency | write | 2 | 0 | 0 | 4 bytes, kHz, **big-endian** |
| Number of sample rates | read | 3 | 0 | 0 | 4 bytes |
| Sample rates | read | 3 | 0 | the number | 4 bytes each, Hz |
| Set sample rate | write | 4 | 0 | position in the rate list | none |
| Board number | read | 7 | 0 | 0 | 20 bytes. The first 4 are the board number |
| HF automatic gain on | write | 10 | 1 | 0 | none |
| Attenuation off | write | 12 | 0 | 0 | none |
| HF preamplifier off | write | 13 | 0 | 0 | none |
| Tuning error | read | 16 | 0 | 0 | 4 bytes, below |
| Number of bias tees | read | 20 | 0 | 0 | 4 bytes |
| Bias tee off | write | 22 | 0 | 0 | none |

*Tuning error:* byte 0 is a shift `s`. Bytes 1 to 3 are a signed 24-bit number `d`, byte 1 lowest. The error is `d · 1000 / 2^s` Hz. Refuse a shift above 30.

### Opening

Any step that fails means the radio can't be used, and says which step it was.

Mini and R2:
1. Receiver off. Bias tee off. Packing off.
2. Read the number of rates. Refuse 0 or more than 32. Read the list.
3. Use **3,000,000** if it is listed, otherwise **2,500,000**. If neither is, the radio isn't supported.

HF+:
1. Receiver off.
2. Read the board number. Only 2, the Discovery, is supported.
3. Read the number of bias tees. If it is from 1 to 16, send "off". If the read fails with a USB error, assume an older firmware without the request and carry on. Refuse any other nonzero number.
4. Read the number of rates. Refuse 0 or more than 32. Read the list. It must contain **768,000**. If it doesn't, the radio isn't supported.

The rates are the maker's names for complex samples per second. The Mini and R2 actually send twice as many real samples.

### Starting

Mini and R2, for a station at `f` Hz:
1. Receiver off. Clear the endpoint's halt.
2. Set the sample rate. Set the gain (below). Set the frequency to `f`.
3. Clear the endpoint's halt. Receiver on. Submit the transfers.

HF+:
1. Receiver off. HF automatic gain on, attenuation off, preamplifier off.
2. Set the frequency to `c = (f / 1000) − 200` kHz. Clear the endpoint's halt. Set the sample rate. Set the frequency to `c` again, because the maker's code does so after every rate change.
3. Read the tuning error `e`. The station is then at `f − 1000·c + e` Hz from the center, rounded to a whole number. If that is outside what the receiver accepts for this rate, fail.
4. Clear the endpoint's halt. Submit the transfers. Receiver on.

The two families do the last two steps in opposite orders in the maker's code. Keep them that way.

If any step fails partway, do the stopping steps, then report the first failure.

### Stopping

Receiver off, abort the pipe, wait for all transfers to finish, then end the stream. If "receiver off" fails because the radio is gone, carry on with the rest. Stop on a normal stop, a failure, a detach, and when the app closes the radio. Stopping twice is harmless.

### Gain on the Mini and R2

One setting from 0 (least) to 21 (most), starting at 10. The maker calls this set "linearity" gain, which copes best with strong signals. For a setting `g`, look up position `21 − g`, and send: mixer automatic gain off, LNA automatic gain off, VGA, mixer, LNA, in that order. It can change while playing.

```
VGA   13 12 11 11 11 11 11 10 10 10 10 10 10 10 10 10  9  8  7  6  5  4
Mixer 12 12 11  9  8  7  6  6  5  0  0  1  0  0  2  2  1  1  1  1  0  0
LNA   14 14 14 13 12 10  9  9  8  9  8  6  5  3  1  0  0  0  0  0  0  0
```

The HF+ has no gain setting in the app.

### Samples

Keep 16 transfers submitted at once, each into its own reused buffer from `ioDataWithCapacity`, with no timeout.

| | Mini and R2 | HF+ |
|---|---|---|
| Bytes per transfer | 262,144 | 19,968 |
| One sample | 2 bytes, unsigned, 0 to 4,095, middle 2,048 | 4 bytes: imaginary, then real, each signed 16-bit |

When a transfer completes with every byte, copy it out, submit the buffer again, and pass the copy on. Any error or a short transfer ends the stream with a failure.

The stream holds at most 32 blocks for the Mini and R2, and 64 for the HF+. When it is full, drop the newest block and count it. The next block delivered carries the number lost before it. The completion handler must never wait for the consumer.

If no block arrives for 2 seconds while the radio should be sending, fail: "The radio stopped sending."

## 5. Signal processing

### Conversion

| Radio | I | Q | A sample is saturated when |
|---|---|---|---|
| Mini and R2 | `(u − 2048) / 1024` | 0 | `u` is 0 or 4,095 |
| HF+ | `real / 32768` | `imaginary / 32768` | either half is −32,768 or 32,767 |

Dividing by 1024 instead of 2048 makes a full-scale signal read 0 dBFS after the filter, because the filter removes the mirrored half of a real signal. A value above 4,095 can't come from these radios in this mode. Throw a new `SignalFailure.unexpectedSample`.

Take the station from the Mini's and R2's real samples by treating them as complex samples at **twice** the named rate, with the station at **minus one quarter** of that doubled rate. That is what the maker's converter does: it multiplies sample `n` by `−e^(jπn/2)`, which moves −¼ to 0. So:

| Named rate | Rate given to the receiver | Station offset |
|---|---|---|
| 3,000,000 | 6,000,000 | −1,500,000 |
| 2,500,000 | 5,000,000 | −1,250,000 |
| 768,000 | 768,000 | from section 4, near +200,000 |

### The receiver at each rate

Stages, formulas and window are those of [spec 1](0001-fm-from-recordings.md#5-the-receiver). Only these numbers change:

| Input rate | Channel filter keeps 1 in | Channel rate `c` | Channel taps | Channel cutoff `c / 2` | Must stop from `c − 100,000` | Audio rate `c / 5` |
|---|---|---|---|---|---|---|
| 2,400,000 | 10 | 240,000 | 321 | 120,000 | 140,000, by 79 dB | 48,000 |
| 5,000,000 | 20 | 250,000 | 641 | 125,000 | 150,000, by 79 dB | 50,000 |
| 6,000,000 | 24 | 250,000 | 641 | 125,000 | 150,000, by 79 dB | 50,000 |
| 768,000 | 3 | 256,000 | 101 | 128,000 | 156,000, by 79 dB | 51,200 |

- Every channel filter passes 0 to 100,000 Hz within ±0.002 dB. Center taps, for checking: 0.1000027, 0.0500014, 0.0416651 and 0.3333304.
- The audio filter keeps 321 taps, a 17,000 Hz cutoff and 1 in 5 at every channel rate. It passes 0 to 15,000 Hz within ±0.002 dB and stops from 19,000 Hz by at least 79 dB, or 78 dB at the 256,000 rate.
- Demodulation multiplies the angle by `c / (2π · 75000)`. The special value for a half turn, 1.6 in spec 1, becomes `c / 150000`.
- De-emphasis uses `K = 2 · c · τ`.
- Startup zeros `ceil(taps / keep)` values: 33, 33, 27 and 34.
- Allowed offsets are ±(input rate / 2 − 100,000).
- The shift counts `k` modulo the input rate, as a whole number.

Add a `sampleRate` parameter to `FMReceiver.init`, an enum of these four cases, defaulting to 2,400,000. Every existing call and result must stay the same. The receiver also gains `audioRate`, and `takeMeasurements()`, which returns the measurements since the last call and starts new ones without touching the audio.

The audio rates differ on purpose. The Mac's audio system converts them to whatever the speakers use, so the app needs no resampler.

## 6. Playing

- `AVAudioEngine` with one `AVAudioPlayerNode`, one channel, `Float`, at the receiver's audio rate. Limit samples to ±1 first. Put it behind an internal protocol so that tests need no sound hardware.
- Schedule each block of audio as it is made. Start the player once 200 ms is waiting.
- **Too little:** if everything scheduled has played, pause, and start again once 200 ms is waiting.
- **Too much:** if more than 500 ms is waiting, drop the new block.
- When the output device changes, the engine stops and posts `AVAudioEngineConfigurationChange`. Restart it with the same rule of 200 ms. If it can't restart, fail.
- Hold a `ProcessInfo` activity while playing, so the Mac doesn't slow the app down or go to sleep on its own. End it on every exit.

Processing runs in one task off the main actor, which owns the converter and receiver. Twice a second it sends the main actor a status: signal level, saturated share, lost blocks.

## 7. Interface between the parts

Names may gain detail, but keep this shape.

```swift
// KirtleUSB
public enum SampleEncoding: Sendable { case unsigned12Real, signed16ImaginaryFirst }

public struct RadioBlock: Sendable { public let bytes: [UInt8]; public let lostBefore: Int }

public struct RadioStream: Sendable {
    public let encoding: SampleEncoding
    /// The rate and offset to give the receiver, already adjusted as section 5 describes.
    public let sampleRate: Int, stationOffset: Int
    public let blocks: AsyncThrowingStream<RadioBlock, any Error>
}

public protocol Radio: Sendable {
    /// Nil when the radio has no gain setting.
    var gainRange: ClosedRange<Int>? { get }
    func start(station: Int, gain: Int?) async throws(USBFailure) -> RadioStream
    func setGain(_ gain: Int) async throws(USBFailure)
    func stop() async
}
```

`Dongle` gains `radio: (any Radio)?`, which is nil for the V4. Two dongles are equal when their `id` and `name` are.

Inside `KirtleUSB`, the drivers use a small internal protocol for the USB link: read, write, clear the halt, start and stop bulk transfers. The real one lives in `DongleConnection` on its own queue. Tests supply a scripted one.

Starting, stopping and changing the station can overlap when someone clicks quickly. Finish one before beginning the next, and let the last request win. A stop always takes effect.

`USBFailure.Step` gains cases for a failed command, an unsupported radio, a failed start and a radio that stopped sending. `detail` says which command, in words, and the system's code if there is one.

## 8. The app

```
┌──────────────────────────────────────────┐
│  AIRSPY                                  │
│                                          │
│  Station   [  98.5 ] MHz  [−] [+]        │
│  Region    (•) Americas, South Korea     │
│            ( ) Everywhere else           │
│  Gain      ───────●─────────  10         │
│                                          │
│            [ Listen ]                    │
│                                          │
│  Signal    −32 dBFS                      │
└──────────────────────────────────────────┘
```

- **Station:** 76.0 to 108.0 MHz in steps of 0.05, starting at 98.5. The buttons move by 0.1. Accept a decimal comma or point, whichever the Mac's region uses. Say what is allowed when a number isn't, and don't start.
- **Region** sets the de-emphasis: 75 µs for the first, 50 µs for the second. It starts from the Mac's region: 75 for US, CA, MX and KR, otherwise 50. A change while playing restarts the radio.
- **Gain** is hidden for the HF+.
- **Listen** becomes **Stop** while playing, and shows progress while starting. The space bar isn't a shortcut, because it would clash with the text field.
- **Signal** updates twice a second. Show "The signal is too strong. Lower the gain." when more than 0.1% of the last half second is saturated. On the HF+ say "The signal is too strong." Show "Some sound was lost." for 5 seconds after blocks are lost.
- A failure uses the existing failure screen, with **Try Again**. Detaching while playing returns to the waiting screen, not to a failure.
- The V4's ready screen says that this version can't receive with it yet.
- Change "dongle" to "radio" in all text people see. The waiting screen names the supported radios.
- **Help ▸ Acknowledgements** opens a window with `Acknowledgements.txt`, scrollable and selectable. If the file can't be read, say so.
- Nothing is saved between launches. [Decision 3](../adr/0003-privacy-and-data.md) covers what saving would need.
- Every control works with VoiceOver and the keyboard, and has a label.

## 9. Proof

Swift Testing, no hardware, signals generated in code as in spec 1. Write each test before the code it covers.

| # | Test | Pass |
|---|---|---|
| A1 | Every case of both request enums, turned into its request number, direction, value and index | Exactly the tables in section 4 and nothing more. For the Mini and R2, never 2 to 8, 19, 20, 22 to 24 or 27, and 21 only with value 0 and index 45. For the HF+, never 5, 6, 8, 17 or 18, and 22 only with value 0 |
| A2 | Opening each radio against a scripted link | The exact sequence in section 4. No "receiver on" |
| A3 | Rate lists: Mini `[6000000, 3000000]`, R2 `[10000000, 2500000]`, a list with both 3,000,000 and 2,500,000, HF+ `[912000, 768000, 384000]`, and lists without a usable rate | The right rate, and its position in the list rather than its value. The last ones fail as unsupported |
| A4 | Counts of 0, 33 and 4,294,967,295, and each read returning 0 bytes and one too few | A failure that names the step. No read larger than 128 bytes |
| A5 | HF+ board numbers 0, 1, 2, 3 and 255. Bias tee counts 0, 1, 16 and 17, and a USB error for that read | Only 2 is accepted. "Off" is sent for 1 and 16. 17 fails. The error is tolerated |
| A6 | Starting each radio, and each step failing in turn | The exact sequence. After a failure: the first failure is reported, "receiver off" was sent, and no transfer is left |
| A7 | Frequencies 76,000,000, 98,500,000 and 107,950,000 Hz | The right four bytes for each radio |
| A8 | Tuning errors of 0, a positive one, a negative one, shift 30, shift 31, and one that puts the station out of range | The right offset, or a failure for the last two |
| A9 | Gain 0, 10 and 21, and −1 and 22 | The table's values in the right order. The last two are refused |
| A10 | The stream: full, a consumer that stops reading, a short transfer, a USB error, silence for 2 seconds, stopped twice, the radio unplugged | The rules in section 4. The losses add up. Every transfer has finished before the stop returns. Use an injected clock |
| A11 | Conversion of every value from 0 to 4,095 and of 4,096. For the HF+, the limits, zero, and a sample whose halves differ | Exact within 1e-6. 4,096 throws. Real and imaginary aren't swapped |
| A12 | Both filters at each rate, as in spec 1's T2 | The table in section 5 |
| A13 | A 1,000 Hz tone at `m = 0.9` through the receiver at each new rate, at that radio's offset, amplitude 0.5, quantized as the radio would. For the Mini and R2, make a real signal at one quarter of the doubled rate, **with the spectrum inverted**, as the radio sends it | Level 0.9 within 0.1 dB. SINAD at least 60 dB. `channelPower` −6.02 dBFS within 0.1. A steady deviation of +10,000 Hz reads +10,000 within 20 |
| A14 | De-emphasis 50 and 75 at 1,000 and 10,000 Hz at each new rate | Within 0.25 dB of spec 1's formula |
| A15 | Different ways of splitting the input at each new rate, and `takeMeasurements()` between blocks | The audio is the same within 1e-5 |
| A16 | A strong center spike on the HF+: a constant of 0.3 added to the tone of A13 | A13's level and SINAD still hold |
| A17 | A scripted radio of each family through the driver, the receiver and a test audio output | The tone, at the right rate and level. Status arrives. A lost block is reported |
| A18 | The audio rules in section 6, with a test clock and output | Starts at 200 ms, waits again when empty, drops above 500 ms, restarts after a change of device |
| A19 | The model: listen, stop, change station, change gain, quick repeated clicks, detach while starting and while playing, a failure while playing, then Try Again | The right state each time. The last request wins. Never two streams at once |
| A20 | Station text: `98.5`, `98,5` in a German region, `98.55`, `98.52`, `75.95`, `108.05`, empty and letters | The first three are accepted. The rest say what is allowed |
| A21 | The V4 | Opens as before. No vendor request is sent. No Listen button |
| A22 | The policy: an email address in the acknowledgements file, and in another file called `Acknowledgements.txt` | Allowed, then refused |
| A23 | The acknowledgements file as the app loads it | Contains the six file names, each with its copyright lines and disclaimer |

Speed, measured on a Mac and never in `swift run ci`: 60 seconds of samples from the Mini, in a release build, through conversion and receiver only. The budget is at least 8 times real time on one thread. If it misses, stop and report the time per stage.

## 10. Documents

Update in the same change:

- [Decision 4](../adr/0004-clean-room-hardware-support.md): the maker's published BSD-licensed code is documentation the project may use for Airspy radios, with its notices included. GPL code stays off limits, including Airspy's own command-line tools, which are under the GPL. The rule for the RTL dongles doesn't change.
- [Decision 2](../adr/0002-usb-access.md): Airspy radios come first. Say that data transfer is still untested on hardware.
- `AGENTS.md`: rule 2 points to this spec as the only source of commands for these radios, and keeps its ban for everything else. Rule 3 allows the notices file. Add `KirtleReceiver` to the table, and section 2's safety rules in one line.
- `README.md`, the user guide, the runbook, `SECURITY.md` and `CHANGELOG.md`. The README's table says "built, not yet tried with a radio". The runbook gains the hardware check below.

### Hardware check, for the runbook

For each radio someone has. Until this passes, the README keeps saying it is untested.

1. Attach it. The window shows its name.
2. Set a strong local station and press Listen. It is clear within 2 seconds.
3. Listen for 10 minutes. Count the skips and note any "Some sound was lost."
4. Change the station and region while playing. On a Mini or R2, move the gain from end to end.
5. Unplug it while playing. The window returns to waiting. Plug it in and listen again.
6. Quit while playing, then open the radio in another program. It still works there.

## Sources

Read on 2026-12-30.

- **S1.** Airspy, `airspyone_host`, commit `fc61ab6`: [`airspy.c`, `airspy.h` and `airspy_commands.h`](https://github.com/airspy/airspyone_host/tree/fc61ab6be57ed61f0e2bdd9c6dfae74cacef57d0/libairspy/src), BSD three-clause. The order of steps, the request numbers, the gain table and the sample layout. The direction of the frequency shift comes from `iqconverter_float.c` in the same folder, under the MIT license. None of its code is used.
- **S2.** Airspy, `airspyhf`, commit `2e2bf92`: [`airspyhf.c`, `airspyhf.h` and `airspyhf_commands.h`](https://github.com/airspy/airspyhf/tree/2e2bf92e989fea791f5065caaa1d0a5b9e2c2919/libairspyhf/src), BSD three-clause.
- **S3.** Airspy's pages for the [Mini](https://airspy.com/airspy-mini/), the [R2](https://airspy.com/airspy-r2/) and the [HF+ Discovery](https://airspy.com/airspy-hf-discovery/), and the [HF+ firmware changelog](https://airspy.com/downloads/hfplus_changelog.txt), for the rates. Airspy calls the R2's 2,500,000 rate experimental and doesn't recommend it for demanding use. Whether it is good enough for broadcast FM is untested.
- **S4.** Apple's [IOUSBHost](https://developer.apple.com/documentation/iousbhost) and its headers in the macOS 27 SDK, and [AVAudioEngine](https://developer.apple.com/documentation/avfaudio/avaudioengine).

Design choices with no outside source: the 200 kHz offset, the starting gain, the buffer sizes in section 6, the stream limits and the warning thresholds.
