# Building Dolo Routes with Claude

## Your toolchain without a Mac

| Role | Tool |
|---|---|
| Write and change code | **Claude Code**: on the web (claude.ai/code), in the **Code** tab of the Claude mobile app, or the CLI / Desktop app on Windows or Linux. Cloud sessions clone your GitHub repo, keep running when you close the laptop, and open PRs. |
| Compiler, simulator, tests | **GitHub Actions macOS runners** (`.github/workflows/ci.yml`): build, Swift tests, UI smoke test, screenshots |
| Device testing | **TestFlight** on your iPhone, ideally on the slopes |
| Memory and conventions | `CLAUDE.md` plus the skills in `.claude/skills/` (`/ci-fix`, `/ship-testflight`) |

**Web planner:** everything about `web/` can be built *and verified* inside a Claude session: typecheck, unit tests,
and real-browser tests with screenshots (`make web-test`). It's the fastest place to try UX ideas before porting them
to the iPhone app.

## The loop

1. **Describe one slice of value** with acceptance criteria. Example:
   > "Show time on lifts vs. time skiing in the route summary. Acceptance: computed in SkiCore with a test,
   > visible in the plan panel and the saved-route screen, CI screenshot of both."
2. **Plan first.** Ask for a plan (plan mode) and review it before any code is written. Push back on scope.
3. **Tests first in SkiCore.** Logic lives in the Swift package; ask Claude to write the failing test, then the code.
   The Python reference router and golden fixtures catch routing drift automatically.
4. **Let CI be the compiler.** Claude pushes a branch / PR; CI builds on macOS, runs tests and the UI smoke test,
   and uploads screenshots. Ask Claude to read the logs and look at the screenshots (`/ci-fix`).
5. **Turn on Auto-fix for the PR** (needs the Claude GitHub App on the repo): Claude watches CI and review comments
   and pushes fixes while you're away. Review the diff yourself before merging.
6. **Ship to your phone** with `/ship-testflight` (or push a `v*` tag). Test outside, write down what felt wrong,
   and turn it into GitHub issues. Claude can pick those up in the next session.

## Prompting habits that pay off

- **Small vertical slices** ("search by lift number") beat big asks ("make search better").
- **Give concrete examples from the mountain**: "From the Ciampinoi top I want to reach Plan de Gralba without blacks"
  is a perfect test case. Ask Claude to add it as a fixture or a test.
- **Ask for verification, not reassurance**: "Push and show me the CI screenshots of the new screen."
- **For UI work, iterate on screenshots**: "Make the next-step card readable with gloves in bright sun; show before/after screenshots."
- **Keep CLAUDE.md current**: when you correct Claude twice about the same thing, ask it to add a rule there.
- **Use parallel sessions for independent work** (e.g. one on GPX export, one on Watch app), each on its own branch.
- **Ask for a review pass** before merging bigger changes: "Review this PR for concurrency issues and battery impact."

## Things Claude can't do for you

- Create your Apple Developer account, App Store Connect app, or API key (docs/SETUP.md), or approve TestFlight invites.
- Test GPS guidance on a real mountain. Record what happened (time, place, what the app said). A good next feature is
  GPX track recording so real days can be replayed as tests.
- Make OpenStreetMap correct: if a lift or run is missing, edit it on openstreetmap.org (or ask Claude to explain how).

## When a Mac becomes worth it

CI round trips take minutes, so if you end up doing a lot of fine-grained UI work, a Mac mini changes the loop:
**Xcode 26.3+** has Claude Agent built in, and **Claude Code Desktop** shows a live iOS Simulator pane where Claude
builds, taps through and screenshots the app while you watch. The project needs no changes for that: `make project && open DoloRoutes.xcodeproj`.

## Cost notes

- macOS minutes on GitHub Actions are billed at a higher rate than Linux for private repos. The CI only runs the
  macOS jobs on pushes to `main` and PRs. Check your plan's included minutes.
- Overpass and OpenFreeMap are free community services. Keep the data refresh monthly and the offline regions within limits.
