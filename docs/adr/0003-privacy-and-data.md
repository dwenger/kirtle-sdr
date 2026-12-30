# 3. Privacy and user data

**Status:** accepted, 2026-12-30

## Context

What someone listens to is private. The app needs no account or server to do its job.

## Decision

- Collect nothing. No analytics, tracking, advertising or crash reporting services.
- If the app saves anything of the user's, sync it to that person's iCloud Drive and nowhere else.
- Ask for a permission only when a working feature needs it. The app has no network or iCloud entitlement today, because it saves nothing.
- Show USB errors on screen only. Never include the dongle's serial number.

## Consequences

- We learn about problems only when someone reports them.
- The first feature that saves data must add iCloud Drive support, and update this decision, `SECURITY.md` and the privacy manifest.
