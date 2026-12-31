# Changelog

This project follows [semantic versioning](https://semver.org).

## Unreleased

### Added

- Live mono FM controls and audio playback for the Airspy Mini, R2 and HF+ Discovery, tested with generated signals and scripted radios only. Hardware reception is unverified.
- Station, region, Mini and R2 gain, signal and lost sound indicators, and **Help > Acknowledgements**.
- A hardware checklist and an exception to the email check for the bundled license notices only.

- A sandboxed Mac app that finds an attached RTL-SDR Blog V4, opens it and shows its state.
- A single USB layer built on Accessory Access and IOUSBHost.
- Checks written in Swift, run with `swift run ci`.
- Protection for the main branch, version tags and releases.
- CI on GitHub's macOS runner for every pull request, required before a merge.
- User guide, runbook, security notes, decisions and rules for contributors.
- A library that turns raw samples into mono FM audio and spectrum data.
- The `kirtle-decode` tool to generate raw test signals and decode recordings to WAV.
- A spec for the live spectrum and waterfall display.
