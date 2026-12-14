---
name: ui-guard
description: Use to set up or run deterministic UI regression checks in a web app, e.g. "guard the UI", "catch layout regressions", "stop things moving around", "set up ui-guard", or to explain a ui-guard failure on a PR.
---

# UI guard: catch UI regressions with checks, not judgement

## Overview

UI guard adds a Playwright suite to a web repository that catches UI regressions the same way every run. It checks every key page at several window widths, in four tiers, cheapest first:

| Tier | Checks | Baseline |
| --- | --- | --- |
| 1. Invariants | Sideways scrolling, controls covered by other elements, tracked elements missing or cut off, content jumping while the page loads (layout shift over `clsMax`) | None |
| 2. Structure | The accessibility tree: buttons, labels, headings, order | `.aria.yml` |
| 3. Positions | Where each tracked element sits; reports moves, resizes, and elements leaving the first screen in plain English | `.geometry.json` |
| 4. Pixels | Full-page screenshots, only for pages marked `"screenshot": true` | `.png` |

Tier 1 failures are bugs whatever the baseline says. Tiers 2–4 report **differences**, and only a person can tell an intended redesign from a regression. So **baselines are approved by a person**: an agent creates or updates them only while setting up with the user, who reviews them before they are committed. Every other run compares against them and reports.

The repository's files, once set up:

```
playwright.ui-guard.config.ts     # from templates/
ui-guard/
├── ui-guard.config.json          # pages, widths, tracked elements, tolerances
├── ui-guard.spec.ts              # from templates/; edit config, not this file
└── baselines/                    # approved by a person
.github/workflows/ui-guard.yml    # from templates/
```

## Set up

1. **Fit.** Confirm the repository serves a web UI that a browser can load locally, and find how it starts with fixed test data (a seed script, mock server, or fixtures). Without fixed data, every run differs: stop and ask the user how to get it. If the repository has no `@playwright/test`, adding it is the user's decision: ask first. Use the version it already pins when it has one. The templates need 1.50 or later (they set snapshot `pathTemplate` per assertion): upgrading an older pin is also the user's decision.
2. **Copy the templates** from `templates/` into the layout above. In `playwright.ui-guard.config.ts`, set `webServer.command` and `baseURL` to the repository's own start command and URL. In the workflow, match the install command to the repository's package manager and the image tag to the exact `@playwright/test` version.
3. **Choose pages and tracked elements with the user.** Propose 3–8 pages users depend on most, and on each the elements whose place matters: navigation, primary actions, forms, prices, totals. Add a `data-testid` where one is missing. Use `{ "id": ..., "minWidth": ... }` for an element that exists only at some widths. Propose `"screenshot": true` only for pages where exact looks matter. Give a page a `ready` selector when it never goes network-idle (websockets, polling). Done when the user has approved the list.
4. **Make baselines in the CI image**, so fonts and rendering match CI:

   ```sh
   docker run --rm --ipc=host -v "$PWD":/work -w /work mcr.microsoft.com/playwright:v<version>-noble \
     sh -c 'npm ci && UI_GUARD_UPDATE=1 npx playwright test -c playwright.ui-guard.config.ts'
   ```

5. **Prove it is stable**: run the same image twice more without `UI_GUARD_UPDATE`. Both runs must pass. Fix a flaky check at its cause (fix the data, add a `ready` selector, freeze a value), never by raising a tolerance until it passes, and regenerate. Done when two consecutive runs pass with no baseline edits.
6. **Prove it catches something**: move one tracked element in a scratch edit and run once; the report must name it. Revert the edit.
7. Add this line to the root `AGENTS.md` (or `CLAUDE.md`), near its other workflow rules:

   > UI baselines in `ui-guard/baselines/` change only when a person approves the new UI. Agents fix ui-guard layout problems, but never create or update baselines on their own.

8. Show the user the diff and the reports from steps 5 and 6, then ask once to commit, push, and open a PR. Do each only on a yes.

## Run and read

From the repository root:

| Goal | Command |
| --- | --- |
| Check the working tree against committed baselines | `npx playwright test -c playwright.ui-guard.config.ts` |
| Check a branch against another commit's baselines, so a branch that updated its own baselines still shows what changed | `sh <skill-dir>/scripts/compare-base.sh <base-commit>` |
| Update baselines (a person, after approving the new UI) | `UI_GUARD_UPDATE=1 npx playwright test -c playwright.ui-guard.config.ts`, in the CI image |

Reports are plain-English lines such as `At 375px on checkout: "pay-button" now needs scrolling to see; it was visible on load`. Structure changes print as an `.aria.yml` diff and pixel changes as an image diff under `test-results/ui-guard/`. Both the suite and `compare-base.sh` run the checked-out code, including `webServer.command`, so run them only on code you trust; an unattended agent reviewing someone else's PR reads CI's result instead.

When you explain a failure to someone, lead with what a user would notice, then the evidence line.

When the suite cannot run (no browser, the app fails to start), say so and why. Never describe a result you did not run.
