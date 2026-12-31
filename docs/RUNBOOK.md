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
4. Attach the radio as the [user guide](USER_GUIDE.md) describes. Check its name. A V4 should show **Blog V4 Is Connected**.

To confirm V4 ownership outside the app, run this while the app is open. `UsbExclusiveOwner` should name Kirtle SDR.

```sh
ioreg -r -l -w0 -n "Blog V4" | grep UsbExclusiveOwner
```

### Airspy hardware check

Repeat for each available Mini, R2 and HF+ Discovery. Keep the README marked untested until the check passes. Record the model, macOS version and outcome without serial numbers.

1. Attach the radio and check the name in the window.
2. Select a strong local FM station and press **Listen**. Check for clear audio within two seconds.
3. Listen for ten minutes. Count skips and note each **Some sound was lost.** warning.
4. Change station and region while playing. On a Mini or R2 move gain from end to end.
5. Unplug while playing. Check that the window returns to waiting, plug back in and listen again.
6. Quit while playing. Open the radio in another program and verify it still works there.

For the separate [spec 2 speed check](specs/0002-airspy-radios.md#9-proof), use a release build on a Mac outside CI. Time only conversion and FM processing of 60 seconds of generated Mini input on one thread. The budget is 7.5 seconds total. Report both stage times if it misses.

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

## 9. Decode a recording

Run the commands from the repository folder. Keep recordings and WAV files outside it. Build the release tool and make a temporary folder for the files.

```sh
swift build -c release --product kirtle-decode
decoder="$(swift build -c release --show-bin-path)/kirtle-decode"
sample_dir="$(mktemp -d)"
"$decoder" generate "$sample_dir/test.cu8" --seconds 60 --offset 300000
"$decoder" decode "$sample_dir/test.cu8" --offset 300000 --deemphasis 75 --output "$sample_dir/test.wav"
```

To decode your own recording, give its path after `decode`. Use raw unsigned 8-bit I/Q at 2,400,000 samples per second. Set the station's offset from the recording center in whole Hz, from −1,100,000 to +1,100,000. Choose de-emphasis 50 or 75 to match the broadcast. The output is a 48,000 Hz, 16-bit mono WAV. Use a fresh output name each time.

Progress and warnings go to standard error. The report goes to standard output.

| Exit code | Meaning |
|---|---|
| 0 | Success, with or without warnings |
| 64 | Bad arguments. Read the message and usage |
| 65 | Input is too short, exceeds 12 hours or has a WAV header |
| 66 | Input cannot be opened or is not a regular file |
| 70 | Signal processing could not start or finish |
| 73 | The output location cannot be used or cannot publish safely |
| 74 | A read, write, output check or publish failed |

### Repeat the speed measurement

Generate the 60-second test file above. Decode it three times with the release tool and a different WAV name each time.

```sh
for attempt in 1 2 3; do
    "$decoder" decode "$sample_dir/test.cu8" --offset 300000 --deemphasis 75 --output "$sample_dir/speed-$attempt.wav"
done
```

Sort the three `Speed` values and record the middle one and the Mac's chip. The budget is at least 10 times real time. The timing includes reading, spectrum processing, writing, checking the WAV and publishing it. See [decision 6](adr/0006-signal-processing.md) for the measured result. Remove the files when finished.
