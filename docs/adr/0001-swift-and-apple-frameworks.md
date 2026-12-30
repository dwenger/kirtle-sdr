# 1. Swift and Apple frameworks only

**Status:** accepted, 2026-12-30

## Context

Kirtle SDR is a new app for the Mac. It carries no older code, and has no users on older systems.

## Decision

- Write everything in Swift, including tests, tools and CI. Metal shaders for the display are the only exception, because Metal has its own shading language.
- Support the current major version of macOS and later, which is macOS 27 today.
- Follow Apple's current documentation and the most recent WWDC. Record any departure in a decision.
- Use no third-party dependencies.
- Keep the app target thin. The code lives in a Swift package, so it builds and tests without Xcode's interface.
- Use Metal once there are samples to draw. There is no Metal code yet.

## Consequences

- People on macOS 26 or earlier can't use the app.
- GitHub still needs a small YAML file to start CI ([decision 5](0005-swift-ci.md)).
