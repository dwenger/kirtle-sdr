# Runbook

How to rebuild Kirtle SDR from nothing. Every command runs on a Mac.

## 1. Set up the Mac

1. Install macOS 27 or later.
2. Install Xcode 27 or later, open it once and let it finish installing its components.
3. Check that the command line uses that Xcode:

   ```sh
   xcodebuild -version
   ```

   If it reports an error or an older version, choose the right one in Xcode > Settings > Locations > Command Line Tools.
4. Get the code:

   ```sh
   git clone https://github.com/dwenger/kirtle-sdr.git
   cd kirtle-sdr
   ```

Nothing else needs installing. The project has no third-party dependencies.

## 2. Check that everything builds

```sh
swift run ci
```

It ends with `All checks passed.` This needs no dongle, developer account or signing.

## 3. Sign and run the app

An unsigned copy can't see USB accessories, because macOS grants that permission through signing.

1. In the [Apple Developer portal](https://developer.apple.com/account/resources/identifiers/list), register an App ID under your own bundle identifier and turn on the **Claim USB Accessory** capability. Xcode can do this for you: select the KirtleSDR target, open Signing & Capabilities and choose your team. If you use Xcode, undo any change it makes to the project file afterward.
2. Create `App/Local.xcconfig` with your own values. Git ignores this file, and the checks reject a signing team anywhere else.

   ```
   DEVELOPMENT_TEAM = YOURTEAMID
   PRODUCT_BUNDLE_IDENTIFIER = your.bundle.identifier
   ```
3. Open `App/KirtleSDR.xcodeproj` in Xcode and press Run.
4. Attach the dongle as the [user guide](USER_GUIDE.md) describes. The window should say **Blog V4 Is Connected**.

To confirm it outside the app, run this while the app is open. `UsbExclusiveOwner` should name Kirtle SDR.

```sh
ioreg -r -l -w0 -n "Blog V4" | grep UsbExclusiveOwner
```

## 4. When something fails

| Message | Likely cause | Fix |
|---|---|---|
| Xcode reports no profile with the Claim USB Accessory capability | The App ID lacks it | Repeat step 3.1 |
| `listen` failure, "Unable to communicate with service" | The app is unsigned, or lacks the Accessory Access entitlement | Check `App/Local.xcconfig`, then build again |
| `0xe00002c9` when opening the interface | The sandbox exception is missing | Check `App/KirtleSDR/KirtleSDR.entitlements` against [decision 2](adr/0002-usb-access.md) |
| "The accessory is not accessible" | Another app has the dongle | Quit that app |

## 5. CI

`.github/workflows/ci.yml` starts `swift run ci` on a Mac runner. No runner is registered yet, so a run started on GitHub waits without doing anything. Until there is one, run `swift run ci` on a Mac before every push. [Decision 5](adr/0005-swift-ci.md) explains the limits.

## 6. Release

There has been no release. Before the first App Store submission:

1. Set `MARKETING_VERSION` and raise `CURRENT_PROJECT_VERSION` in the Xcode project, and date the entry in `CHANGELOG.md`.
2. Run `swift run ci`, then test attaching, detaching, unplugging and reopening with a real dongle.
3. In App Store Connect, explain the sandbox exception to App Review. [Decision 2](adr/0002-usb-access.md) has the reason and the test results.
4. Archive in Xcode with Product > Archive, then upload it.
