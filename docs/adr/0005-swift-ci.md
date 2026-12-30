# 5. CI written in Swift

**Status:** accepted, 2026-12-30

## Context

All of the project's CI is written in Swift. GitHub Actions can only be started by a YAML file. Anyone can open a pull request on a public repository, so CI has to be safe with code from strangers. GitHub advises that self-hosted runners should [almost never be used for public repositories](https://docs.github.com/en/actions/reference/security/secure-use). Its own standard runners start clean for each job, and are [free for public repositories](https://docs.github.com/en/actions/reference/runners/github-hosted-runners).

## Decision

- Put every check in `Sources/ci`, and run it with `swift run ci`. A Mac and GitHub run the same checks.
- Keep `.github/workflows/ci.yml` as a launcher: check out the code, then run that command.
- Use only GitHub's standard `xcode-27` runner. Never use a self-hosted one.
- Run on every pull request and on every change to `main`. A pull request must pass before it can merge.
- Give the job a read-only token and no secrets. Never use `pull_request_target`, which would run with more access.
- Require the owner's approval before an outside contributor's pull request runs.

## Consequences

- GitHub's runner has no dongle, so anything that touches USB still needs a test on a Mac with one.
- The project depends on GitHub keeping a runner with a suitable version of macOS and Xcode.
- If GitHub Actions is unavailable, nothing can merge until it returns.
