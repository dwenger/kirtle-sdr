# Kirtle SDR

A native Mac app for software-defined radio, written in Swift for RTL-SDR dongles.

**Status: early development. It cannot receive radio yet.** The app finds the dongle you attach, opens it and shows its state.

## What works

| Part | State |
|---|---|
| Attach a dongle from the menu bar and open it inside the App Sandbox | Works with an RTL-SDR Blog V4 on macOS 27.3.1 |
| Control the radio chip and tuner | Not started. Waiting for documentation the project may legally use ([decision 4](docs/adr/0004-clean-room-hardware-support.md)) |
| Live reception, stereo and RDS | Not started |
| Decode a recording | The [command-line tool](docs/RUNBOOK.md#9-decode-a-recording) writes mono WAV audio and reports spectrum measurements from raw samples. Testing has covered generated signals only |
| Generate test signals | The same tool writes raw samples with alternating tones |
| App Store release | Not submitted. It needs Apple to accept a sandbox exception ([decision 2](docs/adr/0002-usb-access.md)) |

## Requirements

- macOS 27 or later
- An RTL-SDR Blog V4 dongle. Other RTL-SDR dongles with the same USB identity may attach, but none have been tested.
- To build: Xcode 27 or later. To run it with a dongle, you also need an Apple Developer account that can use the Claim USB Accessory capability.

## Build and test

Run on Mac, in the repository folder:

```sh
swift run ci
```

This checks the repository rules, runs the tests and builds the app without signing it. GitHub runs the same command on every pull request. To run the app with a dongle, follow the [runbook](docs/RUNBOOK.md).

## Privacy

The app collects nothing and has no network permission. It stores no user data today. If a later version does, that data will sync to your own iCloud Drive and nowhere else ([decision 3](docs/adr/0003-privacy-and-data.md)).

## Documentation

- [User guide](docs/USER_GUIDE.md): attach and detach a dongle, and fix common problems
- [Runbook](docs/RUNBOOK.md): set up a Mac, build, sign, run and release
- [Decisions](docs/adr): why the project is built this way
- [Specs](docs/specs): design and test requirements, including [FM audio from a recording](docs/specs/0001-fm-from-recordings.md)
- [Security](SECURITY.md): what the app can access, and how to report a problem
- [Changelog](CHANGELOG.md)
- [AGENTS.md](AGENTS.md): rules for anyone changing the code, coding agents included

## License

[Mozilla Public License 2.0](LICENSE).

Kirtle SDR is an independent project. It is not affiliated with or endorsed by RTL-SDR Blog, which makes the V4 dongle.
