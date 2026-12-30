# 5. CI written in Swift

**Status:** accepted, 2026-12-30

## Context

All of the project's CI is written in Swift. GitHub Actions can only be started by a YAML file. A self-hosted runner on a public repository is risky, because a pull request from a stranger could run code on it.

## Decision

- Put every check in `Sources/ci`, and run it with `swift run ci`. A Mac and GitHub run the same checks.
- Keep `.github/workflows/ci.yml` as a launcher: check out the code, then run that command.
- Use only a Mac runner the project controls, not GitHub's own.
- Start the workflow by hand only. Pull requests and pushes don't trigger it. Read a contribution before running CI on it.

## Consequences

- No runner is registered yet, so CI on GitHub doesn't run. Until it does, run `swift run ci` on a Mac before every push.
- A pull request shows no automatic result.
