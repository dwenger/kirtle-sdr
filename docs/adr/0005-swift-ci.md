# 5. CI written in Swift

**Status:** accepted, 2026-12-30

## Context

All of the project's CI is written in Swift. GitHub Actions can only be started by a YAML file. GitHub advises that self-hosted runners should [almost never be used for public repositories](https://docs.github.com/en/actions/reference/security/secure-use), because a pull request from a stranger could run code on one. The project doesn't use GitHub's own runners.

## Decision

- Put every check in `Sources/ci`, and run it with `swift run ci`. A Mac and GitHub run the same checks.
- Keep `.github/workflows/ci.yml` as a launcher: check out the code, then run that command.
- Run the checks on a maintainer's Mac, and keep GitHub Actions turned off for the repository.
- If Actions is ever turned on, start the workflow by hand only. Pull requests and pushes must not trigger it.
- Read a contribution before running CI on it, because its code runs on your Mac.

## Consequences

- Run `swift run ci` on a Mac before every push. A pull request shows no automatic result, so its author pastes one in.
- GitHub can't require the checks to pass before a merge.
