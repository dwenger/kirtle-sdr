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

## Decision

- Find and open the dongle with Accessory Access. The person attaches it from the menu bar.
- Open its interfaces with IOUSBHost, using the temporary exception. Don't use IOUSBLib.
- Ask Apple to accept the exception when the app is submitted to the App Store.
- Keep all of this in one small target, `KirtleUSB`, behind the `DongleSource` protocol.
- Support the RTL-SDR Blog V4 first.

## Consequences

- App Review could reject the exception. If it does, only `KirtleUSB` needs to change.
- People must attach the dongle from the menu bar, so the app and the user guide explain how.
- Not tested yet: moving data, App Store signing, App Review, and whether an attachment survives unplugging or a restart.
