# Rules for changing this project

These apply to people and coding agents alike. Read this file, then the [decisions](docs/adr), before you change anything.

## Never do these

1. **Never open, read, copy, translate or ask about GPL radio code.** That includes librtlsdr, the RTL-SDR Blog driver, SDR++ and their forks, in any language, on disk or online. Don't write from memory of them either.
2. **Use only [spec 2](docs/specs/0002-airspy-radios.md) for Airspy Mini, R2 and HF+ Discovery commands.** Never write or guess a radio chip or tuner command for anything else, including register addresses, vendor requests, initialization tables and gain tables. Stop if documentation is missing ([decision 4](docs/adr/0004-clean-room-hardware-support.md)).
3. **Never publish private details.** No email addresses, local paths, signing teams, serial numbers, keys or profiles, in files, commits, branches, issues or pull requests. Only the required license notices may include email addresses, and only in `Sources/KirtleUI/Acknowledgements.txt`.
4. **Mention only this project, the hardware it supports and public documentation.** Don't bring in names, paths or text from anything else on the machine.
5. **Never add a workflow, an action, a secret or a self-hosted runner, and never use `pull_request_target`.** The one workflow stays a launcher for `swift run ci`.
6. **Never add an entitlement, a dependency, a network connection or a place to store data** without a decision that the owner has approved.
7. **Never push, open a pull request, publish or change repository settings** unless the owner asked for it. Never turn off or work around a branch rule, a tag rule or a security feature, even if it blocks your work. Say what is blocked instead.

## How to work

Take each task through these steps, in this order:

1. **Question the requirement.** Know who asked for it and why. If it conflicts with a decision, stop and say so.
2. **Delete** what isn't needed, before you add anything.
3. **Simplify** what remains.
4. **Speed it up**, only once it is simple.
5. **Automate** it last.

This never removes a decision, a security control, input checks or error handling. Only the owner can do that.

- Do the requested work and nothing more. Report other problems you notice without fixing them.
- Don't state something as fact unless you checked it in current documentation or by running it. Say what you didn't test.
- Write a failing test first when you change behavior.
- Run `swift run ci` before you call work finished, and report what it printed.
- Update the documents your change affects in the same change, `CHANGELOG.md` included. When a decision changes, edit its file in place. Git keeps the old version.

## Code

- **Swift 6 only**, with strict concurrency and warnings treated as errors. Metal shaders for the display are the only exception ([decision 1](docs/adr/0001-swift-and-apple-frameworks.md)). Scripts and CI are Swift too.
- Follow spec 2, section 2. Allow only listed commands for verified radios, check the HF+ board first, never enable bias power, validate all input, discard serial data immediately and add no permissions, networking or storage.
- **USB stays in `Sources/KirtleUSB`.** No other target imports AccessoryAccess, IOKit or IOUSBHost, and nothing uses IOUSBLib. The rest of the app sees `DongleSource`.
- Use `@Observable`, structured concurrency and actors. Avoid `@unchecked Sendable` and `nonisolated(unsafe)`. If one is unavoidable, a comment says why it is safe.
- IOUSBHost calls can block. Keep them on `DongleConnection`'s own queue, never on the main actor.
- Handle every error. The person sees what happened and what to do next. `USBFailure` keeps the system's code.
- Text people read goes in `Localizable.xcstrings`. Write it in plain words.
- Every view works with VoiceOver, the keyboard, larger text, and light and dark appearance.
- Test with Swift Testing. Tests need no dongle: use a scripted `DongleSource`.
- Every Swift file starts with the MPL 2.0 notice.

## Apple guidance comes first

Check the documentation for the current SDK and the most recent WWDC before you use a framework. Today that is WWDC 2026:

- [What's new in Swift](https://developer.apple.com/videos/play/wwdc2026/262/) and [What's new in SwiftUI](https://developer.apple.com/videos/play/wwdc2026/269/)
- [macOS guide](https://developer.apple.com/wwdc26/guides/macos/)
- [Accessory Access](https://developer.apple.com/documentation/accessoryaccess), [IOUSBHost](https://developer.apple.com/documentation/iousbhost) and [Metal](https://developer.apple.com/documentation/metal)

The headers in the SDK are often more complete than the website, Accessory Access especially.

## Where things are

| Path | What it holds |
|---|---|
| `App/` | Xcode project, entitlements and privacy manifest. As little code as possible |
| `Sources/KirtleUSB` | The USB layer |
| `Sources/KirtleUI` | State, views and text |
| `Sources/KirtleReceiver` | Live FM processing and playback |
| `Sources/KirtleDSP` | FM audio and spectrum processing |
| `Sources/KirtleTestSignals` | Synthetic signals |
| `Sources/KirtleDecode` | Command-line arguments, file handling and reports |
| `Sources/kirtle-decode` | Command-line entry point |
| `Sources/ci` | Every CI check |
| `docs/` | User guide, runbook and decisions |
| `docs/specs` | Feature requirements and tests. Follow the spec exactly, and stop if it is wrong or unclear |

## Commits

`main` accepts changes only through pull requests, with squash merges ([runbook](docs/RUNBOOK.md#6-change-the-main-branch)). Work on a short-lived branch. The **ci** check must pass on GitHub before a merge. Write the subject as an instruction, such as "Show the dongle's name". Commit with a GitHub noreply address.
