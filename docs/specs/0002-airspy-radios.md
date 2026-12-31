# Spec 2. Live FM from Airspy radios

**Status:** reviewed, ready to build.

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
| Never turning on a bias tee | Any control for it |

What was left out on purpose, and why it is safe to:

- **The maker's conversion filter for the Mini and R2.** Their radios send real samples. The receiver already shifts and filters, so it can take the station straight out of those (section 5).
- **The maker's image correction for the HF+.** The station is received 200 kHz away from the center, so the radio's own center spike is filtered out. Without correction, a strong station 400 kHz below the chosen one can leak in faintly. FM mostly suppresses a weaker signal, but how much is heard on a real radio is untested.
- **The HF+ calibration.** It corrects errors that are tiny next to an FM channel. Leaving it out means the app doesn't touch the stored configuration at all.
- **Retuning while playing.** A new station stops and starts the radio, which leaves a short gap.
- **Matching the radio's clock to the Mac's.** The two differ slightly, so the sound will skip briefly once in a while (section 6).

## 2. Safety rules

1. **The app can't express a dangerous command.** `KirtleUSB` has one internal enum per radio family that lists every vendor request the app may send. It is the only way to send one. It has no case for anything else, and in particular none that erases or writes flash, writes configuration, or writes a clock chip, tuner register or arbitrary pin. No function takes a raw request number from outside that enum. Test A1 pins the list.
2. **Never send a vendor request to a radio that isn't one of these three.** The V4 gets none. The one exception is the request that reads an HF+ board number, because it is the only way to tell a Discovery from its relatives. It goes first, and only to the HF+ USB identity. A board that isn't a Discovery gets nothing else.
3. **The app never turns on a bias tee.** For the Mini and R2 it sends "off" when it opens the radio, because another program may have left it on, and it has no way to send "on". For the HF+ it sends no bias tee request at all: the maker's code doesn't say what its values mean, so even 0 could be wrong. The user guide says that the app can't tell whether another program left it on.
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

Add both to the Accessory Access matching criteria, next to the V4. Use configuration 1, set as the app already does. Select alternate setting 1 only for the HF+. The Mini and R2 already use setting 0 after configuration, and a device with one setting may refuse SET_INTERFACE (USB 2.0, 9.4.10). Then check for the bulk endpoint.

The Mini and the R2 share an identity, and nothing in the published code tells them apart. Show the product name that the radio reports over USB, falling back to "Airspy" or "Airspy HF+". Don't guess the model.

### Control requests

Both tables list vendor requests to the device (`bmRequestType` `0xC0` to read, `0x40` to write) with a 500 ms timeout. Send them with `IOUSBHostDevice`'s device request method. Numbers are little-endian unless a row says otherwise. A read that returns fewer bytes than the table says is a failure, except where noted.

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

*Tuning error:* byte 0 is a shift `s`. Bytes 1 to 3 are a signed 24-bit number `d`, byte 1 lowest. The error is `d · 1000 / 2^s` Hz. Refuse a shift above 30.

### Opening

Any step that fails means the radio can't be used, and says which step it was.

Mini and R2:
1. Receiver off. Bias tee off. Packing off.
2. Read the number of rates. Refuse 0 or more than 32. Read the list.
3. Use **3,000,000** if it is listed, otherwise **2,500,000**. If neither is, the radio isn't supported.

HF+:
1. Read the board number. Only 2, the Discovery, is supported. Send nothing more to any other.
2. Receiver off.
3. Read the number of rates. Refuse 0 or more than 32. Read the list. It must contain **768,000**. If it doesn't, the radio isn't supported.

The rates are the maker's names for complex samples per second. The Mini and R2 actually send twice as many real samples.

### Starting

For both families, "Clear the endpoint's halt" means call `pipe.clearStall()`, then send the standard USB request CLEAR_FEATURE(ENDPOINT_HALT) on the device (USB 2.0, 9.4.1). Use `bmRequestType` 0x02, `bRequest` 1, `wValue` 0, `wIndex` 0x81, no data and a 500 ms timeout. Apple's kernel `IOUSBHostPipe.h` recommends the device request to keep the device's data toggle in sync with the host's. The app framework doesn't promise to send it.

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

1. Enter a stopping state first. From here on, ignore silence, submit nothing, and treat the error that ends each transfer as expected.
2. Receiver off. If it fails, remember that and carry on.
3. Abort the pipe with the asynchronous option, and suspend until every submitted transfer has completed. Never block the queue that delivers completions, and never call abort or destroy from a completion handler.
4. End the stream.
5. If the abort fails, or transfers are still out after 2 seconds, destroy the interface outside any completion handler. Each buffer stays allocated until its own completion has arrived, or until the interface is destroyed. The radio must then be opened again before it can be used.

`stop()` throws the first failure, after doing all of the above. A radio that was unplugged isn't a failure to stop. Stopping twice is harmless, and a second stop waits for the first. Stop on a normal stop, a failure, a detach, and when the app closes the radio. Keep the opened device for as long as the connection lives, not only its interface.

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

When a transfer completes with every byte, copy it out, submit the buffer again, and pass the copy on. While running, any error or a short transfer ends the stream with a failure. Count each successful submission, and count it back exactly once when it completes. A submission that fails was never out.

The stream holds at most 32 blocks for the Mini and R2, and 64 for the HF+. When it is full, drop the newest block and count it. The next block delivered carries the number lost before it. The completion handler must never wait for the consumer.

A block lost at the very end has no next block to carry it, so also keep a total for the session.

If no transfer completes for 2 seconds while the radio should be sending, fail. A completed transfer counts even if its block was dropped. The message: "The radio stopped sending."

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
- **Waiting** audio is the number of frames scheduled but not yet rendered. Count it down with the `.dataRendered` callback.
- Schedule each block of audio as it is made. Start the player once at least 200 ms is waiting.
- **Too little:** when nothing is waiting, pause, and start again once 200 ms is waiting.
- **Too much:** if a new block would take it above 500 ms, drop that block. It counts as lost sound.
- When the output device's format changes, the engine stops and posts `AVAudioEngineConfigurationChange`. Restart it from outside the notification handler: stop the player, set the count to zero, ignore callbacks from before, and apply the 200 ms rule. If it can't restart, fail.
- Never stop the player or destroy the engine from one of their own callbacks. Apple warns that it can deadlock.
- **Stopping** means silence at once. Stop the player, which discards what it holds, throw away blocks still in the stream, and wait for the processing task to end. The next start gets a new converter, receiver and count.
- Hold a `ProcessInfo` activity while playing, so the Mac doesn't slow the app down or go to sleep on its own. End it on every exit.

Processing runs in one task off the main actor, which owns the converter and receiver. Twice a second it sends the main actor a status: signal level, saturated share, and lost sound, which covers both radio blocks and dropped audio.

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
    func stop() async throws(USBFailure)
}
```

`Dongle` gains `radio: (any Radio)?`, which is nil for the V4. Two dongles are equal when their `id` and `name` match and they refer to the same radio object or both have no radio. This keeps a reopened radio distinct from the old one.

Inside `KirtleUSB`, the drivers use a small internal protocol for the USB link: read, write, clear the halt, submit one transfer with its completion, abort, destroy. The real one lives in `DongleConnection` on its own queue and does nothing more than call Apple's framework. All the bookkeeping for transfers, buffers, silence and stopping sits above it in production code, so the tests exercise it with a scripted link.

**Order.** Starting, stopping, and changing the station, region or gain can overlap when someone clicks quickly.

- Finish one before beginning the next, and let the last request win. A stop always takes effect.
- Each listening session has its own identity, which ends at once on a stop, a replacement or a detach. Ignore any result, failure or status from a session that has ended.
- A detach wins over any failure of the same attachment. Report the detach before closing the connection, not after as now.
- **Try Again** after a failure while listening goes back to the ready screen with the same connection, unless stopping left the radio unusable. When it must be opened again, wait until the old listener has closed it. Apple's close call ends every connection this app has to the radio, so an old close could otherwise break the new one.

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
| A1 | Every case of both request enums, turned into its request number, direction, value and index | Exactly the tables in section 4 and nothing more. For the Mini and R2, never 2 to 8, 19, 20, 22 to 24 or 27, and 21 only with value 0 and index 45. For the HF+, never 5, 6, 8, 11, 17, 18 or 20 to 22 |
| A2 | Opening each radio against a scripted link | The exact sequence in section 4. No "receiver on" |
| A3 | Rate lists: Mini `[6000000, 3000000]`, R2 `[10000000, 2500000]`, a list with both 3,000,000 and 2,500,000, HF+ `[912000, 768000, 384000]`, and lists without a usable rate | The right rate, and its position in the list rather than its value. The last ones fail as unsupported |
| A4 | Counts of 0, 33 and 4,294,967,295, and each read returning 0 bytes and one too few | A failure that names the step. No read larger than 128 bytes |
| A5 | HF+ board numbers 0, 1, 2, 3 and 255 | Only 2 is accepted. For the others, the whole history is that one read |
| A6 | Starting each radio, and each step failing in turn | The exact sequence. After a failure: the first failure is reported, "receiver off" was sent, and no transfer is left |
| A7 | Frequencies 76,000,000, 98,500,000 and 107,950,000 Hz | The right four bytes for each radio |
| A8 | Tuning errors of 0, a positive one, a negative one, shift 30, shift 31, and one that puts the station out of range | The right offset, or a failure for the last two |
| A9 | Gain 0, 10 and 21, and −1 and 22 | The table's values in the right order. The last two are refused |
| A10 | The transfers, with each submission and completion scripted one by one: a full stream, a consumer that stops reading for over 2 seconds, a short transfer, a USB error, silence for 2 seconds, each of the first 16 submissions failing, completions that arrive after stopping began, two stops at once, the radio unplugged, "receiver off" failing, abort failing, and completions that never come | The rules in section 4. The losses add up to the session's total. A slow consumer isn't reported as silence. No buffer is submitted again before it completes, and none after stopping began. A stop returns within its time limit in every case, with the first failure. Use an injected clock |
| A11 | Conversion of every value from 0 to 4,095 and of 4,096. For the HF+, the limits, zero, and a sample whose halves differ | Exact within 1e-6. 4,096 throws. Real and imaginary aren't swapped |
| A12 | Both filters at each rate, as in spec 1's T2, but from 0 to half of that filter's own input rate, with the fine steps around its own edges | The table in section 5 |
| A13 | A 1,000 Hz tone at `m = 0.9` through the receiver at each new rate, at that radio's offset, amplitude 0.5, quantized as the radio would. For the Mini and R2, make a real signal at one quarter of the doubled rate, **with the spectrum inverted**, as the radio sends it | Level 0.9 within 0.1 dB. SINAD at least 60 dB. `channelPower` −6.02 dBFS within 0.1. A steady deviation of +10,000 Hz reads +10,000 within 20 |
| A14 | De-emphasis 50 and 75 at 1,000 and 10,000 Hz at each new rate | Within 0.25 dB of spec 1's formula |
| A15 | Different ways of splitting the input at each new rate, and `takeMeasurements()` between blocks. Then two parts with different power and deviation, taken separately, and a third take straight after | The audio is the same within 1e-5. Each part has its own values, within 0.05 dB and 20 Hz. The third is empty. Startup isn't repeated |
| A16 | A strong center spike on the HF+: a constant of 0.3 added to the tone of A13 | A13's level and SINAD still hold |
| A17 | A scripted radio of each family through the driver, the receiver and a test audio output | The tone, at the right rate and level. Status arrives. A lost block is reported |
| A18 | The audio rules in section 6, with a scripted player: just below, at and above both limits, callbacks that arrive late from before a restart or a stop, a restart that fails, and a stop with audio waiting in the stream and the player | The rules in section 6. Nothing plays after the stop |
| A19 | The model: listen, stop, change station, change gain, quick repeated clicks, detach while starting and while playing, a failure while playing, then Try Again. The test decides the order in which suspended work finishes, including an old start, failure or status arriving after a newer request, a transfer error just before a detach, and an old close delayed until after Try Again | The right state each time. The last request wins. Never two streams at once. An old close never ends a new connection |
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
