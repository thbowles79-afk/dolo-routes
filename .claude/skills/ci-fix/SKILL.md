---
name: ci-fix
description: Diagnose and fix a failing GitHub Actions run (Swift build errors, test failures, UI test or TestFlight failures). Use when CI is red or the user says the build is broken.
---

The owner has no Mac, so CI is the only compiler. Work like this:

1. Find the failing run: `gh run list --limit 5`, then `gh run view <id> --log-failed`.
   For the `app` jobs also download screenshots: `gh run download <id> -n screenshots-macos-26 -D /tmp/shots`
   (or `screenshots-macos-26-intel`). A job cancelled with "not acquired by Runner" means no free Mac: re-run it,
   it is not a code problem.
2. Identify the *first* real error (Swift errors cascade). Quote the file:line in your notes.
3. Reproduce what you can locally (`make test-data`; Swift only builds on macOS CI).
4. Fix the root cause with the smallest change. Don't weaken or delete tests to go green.
   If a contract test fails (`matchesPythonReferenceRoutes`), fix the drift between
   `routing.py` and `CostModel.swift`, then run `make fixtures`.
5. Commit on a branch, push, and `gh run watch` until green. Repeat at most 3 times, then
   stop and summarize what you tried and what you suspect.
