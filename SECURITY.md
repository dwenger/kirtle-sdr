# Security

## Report a problem

Please report security problems privately through [GitHub security advisories](https://github.com/dwenger/kirtle-sdr/security/advisories/new), not in a public issue.

There is no release yet, so fixes go to the `main` branch only.

## What the app can access

The app runs in the App Sandbox with the hardened runtime. It asks for three entitlements, and CI fails if the list changes:

| Entitlement | Why |
|---|---|
| `com.apple.security.app-sandbox` | Keeps the app away from other apps, your files and the network |
| `com.apple.developer.accessory-access.usb` | Lets you attach a USB accessory to the app from the menu bar |
| `com.apple.security.temporary-exception.iokit-user-client-class`, for `AppleUSBHostFrameworkInterfaceClient` only | Lets Apple's IOUSBHost framework open the interfaces of a dongle. The sandbox blocks this otherwise |

The exception lets the app ask for a USB interface through IOUSBHost. The app itself looks only for the USB identities in [spec 2](docs/specs/0002-airspy-radios.md), and only through Accessory Access. We haven't tested whether the exception would also reach other USB devices, so treat it as a wider permission than the app needs.

The app has no network, file, microphone or location access.

## Handling data from the radio

Treat everything a USB device sends as untrusted. Check lengths and values before use, and show an error instead of crashing.

Only the requests listed in spec 2 can be sent. The V4 gets none. On an HF+ the first request checks the board number. Only a Discovery proceeds. Discard the adjacent serial bytes immediately. Cap rate lists at 32 entries and bound the sample queues.

The app cannot turn on bias power. It requests power off on a Mini or R2 and leaves the HF+ setting untouched. It saves no station, samples or audio. Hardware transfers remain untested.

## Handling recordings

Treat recordings as untrusted input. The command-line tool checks the type and size of the input and reads raw sample bytes in bounded blocks. It rejects WAV headers.

The tool writes the requested WAV or generated raw file in a temporary folder on the output volume. It checks the file before moving it to the requested name and refuses to replace an existing file. It removes the temporary folder when it finishes and warns if removal fails.

The tool prints measurements and file names. It prints no paths and sends no data over the network.

## The repository

- `main` changes only through pull requests. Nobody can force-push to it or delete it, the owner included. Version tags and published releases can't be changed.
- Every change must pass CI before it reaches `main`. CI runs on GitHub's own machines with a read-only token and no secrets, and an outside contributor's pull request runs only after the owner approves it.
- GitHub scans for leaked secrets, blocks pushes that contain them and reports known problems in dependencies.
- No third-party code runs in the app. The only outside dependency is GitHub's checkout action, pinned to a commit.
- `swift run ci` rejects signing teams, personal email addresses and local paths in tracked files. Only the email check exempts the required notices at `Sources/KirtleUI/Acknowledgements.txt`.
- Never commit certificates, provisioning profiles, keys or `App/Local.xcconfig`.
