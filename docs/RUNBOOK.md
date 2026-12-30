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

`.github/workflows/ci.yml` runs `swift run ci` on GitHub for every pull request, and again when `main` changes. It uses GitHub's standard `xcode-27` runner, which is free for public repositories. [Decision 5](adr/0005-swift-ci.md) explains the choice.

- **Run it on your Mac first.** It is the same command, so you find problems sooner.
- **An outside contributor's pull request waits for the owner.** Read the whole change, then choose **Approve workflows to run** on the pull request.
- **No dongle is attached to the runner.** Test anything that touches USB on a Mac with a real one.
- **Xcode is pinned** by `DEVELOPER_DIR` in the workflow. GitHub removes old versions over time. If the job can't find Xcode, choose a newer one from the [runner's software list](https://github.com/actions/runner-images/blob/main/images/macos/xcode-27-arm64-Readme.md).

## 6. Change the main branch

`main` accepts changes only through pull requests, and the owner is bound by this too.

1. Create a branch, commit, and run `swift run ci`.
2. Push the branch and open a pull request. Wait for the **ci** check to pass.
3. Resolve every review comment. No approval is required, because the project has one maintainer.
4. Squash and merge. GitHub then deletes the branch.

Merge on GitHub, or with `gh pr merge --squash`. Don't push a branch to `main` yourself: GitHub refuses commits that have no pull request, but accepts ones that already belong to an open pull request.

To keep your email address out of the history, turn on **Keep my email addresses private** in your [GitHub email settings](https://github.com/settings/emails) before you merge on the website.

## 7. GitHub settings

These live on GitHub, not in the code. Set them again if the repository is ever recreated.

| Setting | Value |
|---|---|
| Ruleset "Protect main", on the default branch | Pull request required with 0 approvals, the **ci** check passed, comments resolved, squash merges only, linear history, no force pushes, no deletion, no bypass |
| Ruleset "Protect version tags", on `v*` | Tags can't be moved or deleted, no bypass |
| Merge methods | Squash only, and branches are deleted after merging |
| GitHub Actions | On. Only `actions/checkout` is allowed, pinned to a full commit SHA |
| Workflow token | Read-only, and can't approve pull requests |
| Workflows from outside contributors | Every run needs the owner's approval |
| Actions secrets and self-hosted runners | None |
| Secret scanning and push protection | On |
| Dependabot alerts | On. Update pull requests are off |
| Private vulnerability reporting | On |
| Immutable releases | On |

To see the rules that apply to `main`:

```sh
gh api repos/dwenger/kirtle-sdr/rules/branches/main
```

Two settings are left out on purpose:

- **Required approvals**, because nobody else can approve the owner's pull requests.
- **Code scanning**, because CI is limited to the one job above.

If you ever turn Actions off, check its settings when you turn it back on. Turning it off clears the list of allowed actions and the SHA rule.

## 8. Release

There has been no release. Before the first App Store submission:

1. Set `MARKETING_VERSION` and raise `CURRENT_PROJECT_VERSION` in the Xcode project, and date the entry in `CHANGELOG.md`.
2. Run `swift run ci`, then test attaching, detaching, unplugging and reopening with a real dongle.
3. In App Store Connect, explain the sandbox exception to App Review. [Decision 2](adr/0002-usb-access.md) has the reason and the test results.
4. Archive in Xcode with Product > Archive, then upload it.
5. Tag the commit as `v` plus the version, such as `v0.1.0`. A version tag can't be moved or deleted afterward, so check it first.
