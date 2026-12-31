# 6. Signal processing with Accelerate

**Status:** accepted, 2026-12-30

## Context

The decoder turns raw samples into mono FM audio and spectrum data. It needs to run at least 10 times faster than real time, including file access.

## Decision

- Call Apple's Accelerate framework from Swift for byte conversion, sine and cosine, the filters and the Fourier transform. It handles the work on blocks of samples and adds no dependency.
- Keep phase tracking, filter design, FM demodulation, de-emphasis and measurement sums in plain Swift. This keeps the state and the sample-by-sample rules visible in the code.
- Use plain Swift as the fallback if an Accelerate call fails its test. Keep Metal for the display, as set out in [decision 1](0001-swift-and-apple-frameworks.md).

## Consequences

A release build on an Apple M1 Pro with macOS 27.3.1 and Swift 6.4.4 decoded a generated 60-second recording three times with `--deemphasis 75`. It reported 27.6, 26.8 and 27.6 times real time. The middle speed was 27.6 times real time, above the budget of 10. Peak memory footprint was 29.4 MB for a generated 600-second recording and 29.5 MB for a generated 3,600-second recording.

The measurement covers generated input on that Mac. A real recording and other Macs were not measured. The [runbook](../RUNBOOK.md#9-decode-a-recording) shows how to repeat it.
