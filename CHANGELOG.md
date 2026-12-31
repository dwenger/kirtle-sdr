# Changelog

This project follows [semantic versioning](https://semver.org).

## Unreleased

### Added

- A sandboxed Mac app that finds an attached RTL-SDR Blog V4, opens it and shows its state.
- A single USB layer built on Accessory Access and IOUSBHost.
- Checks written in Swift, run with `swift run ci`.
- Protection for the main branch, version tags and releases.
- CI on GitHub's macOS runner for every pull request, required before a merge.
- User guide, runbook, security notes, decisions and rules for contributors.
- A library that turns raw samples into mono FM audio and spectrum data.
- The `kirtle-decode` tool to generate raw test signals and decode recordings to WAV.
- A spec for the live spectrum and waterfall display.
