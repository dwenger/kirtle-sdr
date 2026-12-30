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

Run `swift run ci` on a Mac before every push. It is the only place the checks run, because GitHub Actions is turned off for this repository. `.github/workflows/ci.yml` can start the same command if that ever changes. [Decision 5](adr/0005-swift-ci.md) explains why.

## 6. Change the main branch

`main` accepts changes only through pull requests, and the owner is bound by this too.

1. Create a branch, commit, and run `swift run ci`.
2. Push the branch and open a pull request. Paste the result of `swift run ci` into it.
3. Resolve every review comment. No approval is required, because the project has one maintainer.
4. Squash and merge. GitHub then deletes the branch.

Merge on GitHub, or with `gh pr merge --squash`. Don't push a branch to `main` yourself: GitHub refuses commits that have no pull request, but accepts ones that already belong to an open pull request.

To keep your email address out of the history, turn on **Keep my email addresses private** in your [GitHub email settings](https://github.com/settings/emails) before you merge on the website.

## 7. GitHub settings

These live on GitHub, not in the code. Set them again if the repository is ever recreated.

| Setting | Value |
|---|---|
| Ruleset "Protect main", on the default branch | Pull request required with 0 approvals, comments resolved, squash merges only, linear history, no force pushes, no deletion, no bypass |
| Ruleset "Protect version tags", on `v*` | Tags can't be moved or deleted, no bypass |
| Merge methods | Squash only, and branches are deleted after merging |
| GitHub Actions | Off |
| Secret scanning and push protection | On |
| Dependabot alerts | On. Update pull requests are off, because they need GitHub's runners |
| Private vulnerability reporting | On |
| Immutable releases | On |

To see the rules that apply to `main`:

```sh
gh api repos/dwenger/kirtle-sdr/rules/branches/main
```

Three settings are left out on purpose:

- **Required status checks**, because no checks run on GitHub. Requiring one would block every merge.
- **Required approvals**, because nobody else can approve the owner's pull requests.
- **Code scanning**, because it needs a runner.

If Actions is ever turned on, first allow only `actions/checkout`, require actions to be pinned to a full commit SHA, keep the workflow token read-only, and require approval for all external contributors. Turning Actions off clears the first two.

## 8. Release

There has been no release. Before the first App Store submission:

1. Set `MARKETING_VERSION` and raise `CURRENT_PROJECT_VERSION` in the Xcode project, and date the entry in `CHANGELOG.md`.
2. Run `swift run ci`, then test attaching, detaching, unplugging and reopening with a real dongle.
3. In App Store Connect, explain the sandbox exception to App Review. [Decision 2](adr/0002-usb-access.md) has the reason and the test results.
4. Archive in Xcode with Product > Archive, then upload it.
5. Tag the commit as `v` plus the version, such as `v0.1.0`. A version tag can't be moved or deleted afterward, so check it first.
