# 4. Independent hardware support

**Status:** accepted, 2026-12-30

## Context

Receiving radio means sending commands to the dongle's USB chip and tuner. The well-known open source drivers are under the GPL, which doesn't fit this project's MPL 2.0 license or its App Store plans. The manufacturers' documents aren't all public.

## Decision

- Write hardware support independently. Nobody working on this project reads, copies or translates GPL radio code, and coding agents follow the same rule.
- Accept the maker's published BSD three-clause library code as documentation for the Airspy Mini, R2 and HF+ Discovery. [Spec 2](../specs/0002-airspy-radios.md) records the sources and is the only source of commands for implementation. Include the complete notices in `Sources/KirtleUI/Acknowledgements.txt` and make them available from Help.
- The GPL restriction includes Airspy's own command-line tools. For RTL devices and all other hardware, send only standard USB requests until the project approves usable documentation.
- Record the source of hardware facts next to the code that uses them.

## Consequences

The project can implement and test the listed Airspy requests with scripted links. Live reception remains unverified on hardware. The V4 still receives no vendor requests.
