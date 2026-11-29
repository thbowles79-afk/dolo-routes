---
name: ship-testflight
description: Ship a new build to TestFlight for the owner and friends. Use when the user asks to release, ship, or put a build on their phone.
disable-model-invocation: true
---

1. Make sure `main` is green: `gh run list --branch main --limit 3`. If not, run /ci-fix first.
2. Run `make test-data`. Summarize user-visible changes since the last tag:
   `git log $(git describe --tags --abbrev=0 2>/dev/null || git rev-list --max-parents=0 HEAD)..HEAD --oneline`.
3. If the user wants a new version number, bump `MARKETING_VERSION` in `project.yml` and commit.
   (Build numbers are set automatically from TestFlight.)
4. Start the build with a tester-facing changelog:
   `gh workflow run TestFlight -f changelog="<2-3 lines on what to test>"`, then `gh run watch`.
5. When it's green, tell the user the build appears in the TestFlight app after Apple finishes
   processing (usually 5–15 min). On failure, use /ci-fix.
