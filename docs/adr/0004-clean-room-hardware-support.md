# 4. Independent hardware support

**Status:** accepted, 2026-12-30

## Context

Receiving radio means sending commands to the dongle's USB chip and tuner. The well-known open source drivers are under the GPL, which doesn't fit this project's MPL 2.0 license or its App Store plans. The manufacturers' documents aren't all public.

## Decision

- Write hardware support independently. Nobody working on this project reads, copies or translates GPL radio code, and coding agents follow the same rule.
- Write no chip or tuner commands until the project has documentation it may legally use.
- Record the source of every hardware fact next to the code that uses it.
- Until then, send only standard USB requests, which the USB specification defines.

## Consequences

- The app can't receive radio until that documentation arrives.
- Work that doesn't depend on it, such as signal processing and the display, can go ahead with generated test signals.
