# 2. USB through Accessory Access and IOUSBHost

**Status:** accepted, 2026-12-30

## Context

The app must open the dongle from inside the App Sandbox. We tested the options on 2026-12-30 with macOS 27.3.1, Xcode 27.3 and an RTL-SDR Blog V4 (USB identity 0bda:2838). Every row used Accessory Access, with the app sandboxed and signed.

| Added entitlement | Attach and open the device | Open interfaces with IOUSBHost | Open interfaces with IOUSBLib |
|---|---|---|---|
| None | Works | Fails, `0xe00002c9` | Fails, `0xe00002be` |
| `com.apple.security.device.usb` | Works | Fails, `0xe00002c9` | Works |
| Temporary exception for `AppleUSBHostFrameworkInterfaceClient` | Works | Works | Fails, `0xe00002be` |

IOUSBHost is Apple's current framework for USB. IOUSBLib is its older C interface.

We also tried opening the dongle directly, without Accessory Access:

| Setup | IOUSBHost, device | IOUSBHost, interfaces | IOUSBLib, device and interfaces |
|---|---|---|---|
| Sandbox, no USB entitlement | Fails, `0xe00002e2` | Fails, `0xe00002c9` | Fails, `0xe00002be` |
| Sandbox with `com.apple.security.device.usb` | Fails, `0xe00002e2` | Fails, `0xe00002c9` | Works |
| No sandbox | Works | Works | Works |

Both frameworks work without the sandbox, so the sandbox is what blocks them. Its rules, in `/System/Library/Sandbox/Profiles/application.sb`, show why: for USB devices, that entitlement allows only the two connection types IOUSBLib uses, `IOUSBDeviceUserClientV2` and `IOUSBInterfaceUserClientV3`.

macOS describes the errors as "not permitted" (`0xe00002e2`), "internal error" (`0xe00002c9`) and "resource shortage" (`0xe00002be`). The last two don't mention permissions, so check the entitlements first when you see them.

The V4 has two interfaces. Interface 0 has one endpoint, which carries the samples, and interface 1 has none.

### Repeat the test

Do this after a major macOS update, because Apple may change what the sandbox allows.

1. On a branch you won't merge, change `App/KirtleSDR/KirtleSDR.entitlements` to match a row in the first table. `swift run ci` will reject the change, which is expected.
2. Sign and run the app as the [runbook](../RUNBOOK.md#3-sign-and-run-the-app) describes, then attach the dongle.
3. The window shows that the dongle is connected, or the step that failed and its code.

If IOUSBHost ever works with no added entitlement, remove the exception. The app can't repeat the IOUSBLib results or the ones without Accessory Access. Those came from a separate test app, which wasn't kept.

## Decision

- Find and open the dongle with Accessory Access. The person attaches it from the menu bar.
- Open its interfaces with IOUSBHost, using the temporary exception. Don't use IOUSBLib.
- Ask Apple to accept the exception when the app is submitted to the App Store.
- Keep all of this in one small target, `KirtleUSB`, behind the `DongleSource` protocol.
- Prioritize the Airspy Mini, R2 and HF+ Discovery for reception. Keep the RTL-SDR Blog V4 open-only. [Spec 2](../specs/0002-airspy-radios.md) lists the identities, interface settings and commands.

## Consequences

- App Review could reject the exception. If it does, only `KirtleUSB` needs to change.
- People must attach the dongle from the menu bar, so the app and the user guide explain how.
- USB data transfers have not been tested on hardware. App Store signing, App Review and attachment after unplugging or restarting remain untested.
