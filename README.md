# Botfight

Botfight keeps a pull request moving while you are away. It polls the PR on an interval, handles automated review feedback on its own, and leaves everything a human said for you to deal with.

It has three modes:

- **fixer** (default): addresses findings from review bots and CI on the current branch's PR. It fixes the important ones, declines the rest, and resolves the threads.
- **reviewer**: watches a PR and posts one inline code review per new head commit, which a fixer loop can then triage.
- **formatter**: keeps a plain-English PR note current and posts clearer restatements of hard-to-follow bot comments, without adding information.

The modes can run side by side: the reviewer finds issues, the fixer addresses them, and the formatter keeps both readable. Bare `/botfight` runs all of them: the fixer, a general reviewer, a security reviewer, and the formatter, each on its own model. Claude Code runs them as parallel background agents; Codex runs one loop that takes turns, starting a short single-pass agent for each role every round.

## Installation

### Claude Code

Install the plugin:

```
/plugin install botfight --marketplace MixTapeSoftware/botfight
```

On Claude Code older than 2.1.275, add the marketplace first:

```
/plugin marketplace add MixTapeSoftware/botfight
/plugin install botfight@botfight
```

Pull new versions with `/plugin marketplace update botfight`, or turn on auto-update for the marketplace in `/plugin`. The skill runs as `/botfight` (or `/botfight:botfight` if another command already uses that name).

### Codex

```
codex plugin marketplace add MixTapeSoftware/botfight
codex plugin add botfight@botfight
```

Pull new versions with `codex plugin marketplace upgrade botfight`. In a Codex session, ask it to "run botfight" or name a mode, as in "botfight reviewer".

### Other agents

Copy `skills/botfight`, `skills/botfight-retro`, and `skills/ui-guard` into the agent's skills folder. Botfight's exit report uses the retro skill's stack script.

## Requirements

- The [`gh` CLI](https://cli.github.com/), authenticated as you. Botfight posts every comment, reply, and review **from your GitHub account**.
- An agent harness with a recurring-wakeup capability (for example Claude Code's `/loop`) to run in the background. Without one, the loop stays in the foreground.
- For fixer: a branch you're free to push to. The repository's `AGENTS.md` should document the verification checks to run before pushing.

## Usage

```
/botfight
/botfight all [<interval> <duration>] [--idle <duration>] [--model <role>=<model>[@<effort>], ...]
/botfight fixer [<interval> <duration>] [--idle <duration>]
/botfight reviewer [<PR-number-or-URL>] [<interval> <duration>] [--idle <duration>] [<instructions>]
/botfight reviewer [<PR-number-or-URL>] [<interval> <duration>] [--idle <duration>] --skills <area>, <area>, ...
/botfight formatter [<PR-number-or-URL>] [<interval> <duration>] [--idle <duration>]
```

All modes check every **5 minutes** for **1.5 hours** unless told otherwise. They also stop early once bots have posted no new review activity for **30 minutes**, because a fight that has gone quiet only burns tokens and time. Change that with `--idle <duration>` (placed after any PR and timing), or turn it off with `--idle off`. Fixer replies, formatter comments, and zero-findings review summaries don't count as activity, and neither do human comments. A push does restart the clock, so review bots always get the full idle duration to look at a new commit.

| Example | Meaning |
| --- | --- |
| `/botfight` | Run fixer, general reviewer, security reviewer, and formatter on the current branch's PR, 5m interval, 1.5h duration. |
| `/botfight all 10m 2h --model formatter=haiku, security=opus@max` | Same, with custom timing and models. |
| `/botfight 10m 2h` | Fixer only (any timing without a mode means fixer). |
| `/botfight fixer 10m 2h` | Fixer, checking every 10 minutes for 2 hours. |
| `/botfight fixer 10m 2h --idle 1h` | Same, but stop only after an hour with no new bot reviews. |
| `/botfight reviewer` | General review of the current branch's PR. |
| `/botfight reviewer 42 5m 1h focus on security and tenant isolation` | Review PR #42 with a custom brief. |
| `/botfight reviewer 42 -- 10m is the cache TTL, check it` | Everything after `--` is treated as instructions. |
| `/botfight reviewer 42 5m 1h --skills security, ui polish` | One separate review per area, each guided by the closest matching repository skill. |
| `/botfight formatter 42` | Keep PR #42's note current and clarify its bot comments. |
| `/botfight-retro` | Retro on the current branch's PR and its stack. |
| `/ui-guard` | Set up deterministic UI regression checks in a web repository. |

You can also trigger it in plain language, e.g. "run botfight", "fight the bots on this PR", or "botfight reviewer".

## Fixer mode

On start, fixer finds the PR for the current branch (or pushes and opens one) and prefixes its title with `🤖⚔️ [botfight] `. The prefix means "an unattended loop is active on this PR". The original title is restored on every exit path.

Each iteration gathers unresolved review threads (outdated ones included), CI status, and top-level comments, then works through three rules.

### 1. Classify every author as bot or human

- **Bot**: GitHub `Bot` accounts (GitHub Apps such as `github-actions`, `vercel`, and `render`), and comments from your account that carry a botfight attribution footer. A `User` account is never a bot because of its login.
- **Human**: everyone else, including any account botfight is unsure about.

Whole threads are classified, not just their first comment. One human reply in a bot thread makes the entire thread human.

### 2. Bot findings: the 6/10 rule

Each bot finding is first checked against the current code, as a lead and not a fact: fixer names the competing explanation and settles it with a detail it can quote (a line of code, a test run, command output). Findings the code disproves are declined with that evidence. The rest are scored 1–10 for importance: correctness, security, data isolation, and data loss score high; style and naming score low.

| Score | Action |
| --- | --- |
| **≥ 6** | Fix the code, verify, push, reply with the commit reference, resolve the thread. |
| **< 6** | Leave the code alone. Reply that the finding was declined as below the unattended-fix bar (with its score), and resolve the thread. |

The threshold limits unattended churn. "It's a 30-second fix" doesn't override it.

When a fix lands in code a rule can describe for every input (a parser, serializer, data transform, reducer, or state machine), fixer adds a **property test** with it, using whatever property-based testing library the repository already has (fast-check, Hypothesis, proptest, and others; `pbt-detect.sh` finds it). The property is written first and must fail on the unfixed code. Fixer never installs a library on its own: without one, it writes an ordinary test and suggests a library in its report.

### 3. Human comments: report, never act

Botfight **never** edits code because of a human comment, never replies to a human, and never resolves a human's thread. Human comments may carry scope or design decisions, and a reply would go out in your name without you reviewing it. Instead, each human item is quoted in the exit report with a **draft reply** you can post or discard.

If a human contradicts a fix botfight already made, that code area is **frozen**: no revert, no re-apply, no further bot fixes there. The conflict goes at the top of the report.

### When fixer stops

The loop ends when any of these is true:

- The PR is merged or closed.
- **Clean**: CI is green, there are no unresolved bot threads or new bot comments, and nothing was pushed since the previous iteration. After a push, botfight always waits at least one more interval so review bots can look at the new commit.
- The deadline passes.
- **Idle**: no new bot review activity for the idle duration (30 minutes by default).
- It's blocked on something only you can decide.

The exit report covers why it stopped, findings fixed and declined (with scores and links), human items with draft replies, any frozen areas, CI status, and whether the title prefix was removed. It always ends by offering a [retro](#retro-and-the-botfight-checklist).

## Reviewer mode

Reviewer watches an existing PR (it never creates one) and reviews **each new head commit once** per review scope.

- **Brief**: free-text instructions shape the review. "Focus on security" sets a priority; "only review authentication" sets a hard limit. With no instructions, it reviews correctness, regressions, security, and test coverage.
- **Skills**: reviewer loads any repository skill that covers the brief. With `--skills`, each comma-separated area is reviewed by its own sub-agent using the closest matching skill and gets its own review. Areas with no matching skill are reported back to you rather than reviewed from general knowledge.
- **State machines**: when the PR adds or changes UI elements or stateful logic (flags, status fields, branching, async lifecycles), reviewer models that code as finite state machines and checks for dead ends, impossible states, unhandled events, and missing recovery or cleanup. Each finding includes the event sequence that reaches the defect, and the review summary includes the transition tables.
- **Botfight checklist**: when the repository has a [botfight checklist](#retro-and-the-botfight-checklist), reviewer checks every rule in scope and names the rule in any finding it causes. Patterns listed as intentional are not findings.
- **Peak memory**: when the PR adds or changes code that loads, buffers, collects, copies, or caches data, reviewer makes one pass for ways to lower peak memory: streaming instead of loading whole inputs, paginating, releasing references, bounding caches and concurrency. It suggests only reductions that cause no significant regression in speed, correctness, or clarity.
- **Output**: one GitHub `COMMENT` review per head and scope, never `APPROVE` or `REQUEST_CHANGES`. Findings are inline comments anchored to the diff, each with a title, an importance score on the fixer's 1–10 scale, the trigger and impact, and a suggested fix. When there are no findings, the review is a summary that says so.
- **Read-only**: reviewer never edits code, commits, pushes, changes the PR title, or replies to or resolves threads. It reads source at the reviewed SHA and doesn't touch your working tree.
- **Deduplication**: each review summary contains a hidden marker, `<!-- botfight:reviewer head=<sha> scope=<scope-id> -->`, where `scope-id` is the SHA-256 of the instruction text (or `general`). This lets a resumed loop see what it already reviewed and avoid posting duplicates.

Reviewer keeps watching until the deadline, cancellation, or PR close/merge. A clean review or green CI is a reason to keep waiting, not to stop.

## Formatter mode

Formatter watches an existing PR and does two things on each pass:

- **PR note**: one formatter-owned top-level comment, edited in place, that states in plain technical English what the PR changes, which bot-raised issues are open, and which were addressed. It includes a **change map**: a text chart of changed lines by directory, with lockfiles, snapshots, generated, and vendored files called out, so a reviewer can see at a glance where a big PR's lines are.

  ```
  10 files · 3,932 lines changed (+3,229 −703)
  Lockfiles, snapshots, generated, vendored: 3,024 lines (77%)

  pnpm-lock.yaml [lockfile]   2,904   74%  ███████████████   +2,400 −504
  src/api/                      676   17%  ███               +520 −156  3 files
  ```

- **Clarifications**: where a bot comment or review finding is hard to follow, a reply in its thread that restates the same issue more clearly, using a Mermaid diagram or ASCII sketch when that conveys it better than prose.

**Fidelity is a hard requirement.** Formatter never adds facts, findings, fixes, or opinions, and keeps the source's hedges, scope, and severity. Each output comes with a claim map tying every sentence and diagram element to the source it restates; output with an unmapped claim is not posted.

Formatter never edits other comments, the PR title, the description, or code, and never posts in human threads. The rewriting always runs in a dedicated sub-agent, so formatting work doesn't compete with the reasoning work of the fixer or reviewer. Fixer and reviewer treat formatter comments as restatements, not new findings.

## Retro and the botfight checklist

After a fight, especially across a stack of PRs, `/botfight-retro` looks back at what review uncovered and offers to turn recurring problems into checks or rules, so the next PR doesn't repeat them.

```
/botfight-retro [<PR-number-or-URL> ...] [--only]
```

Given one PR, retro covers its whole stack, found by following base branches (including bases GitHub retargeted after a merge); `--only` limits it to that PR. It reads every bot finding, how fixer scored and handled it, and what humans caught, then groups findings by root cause. Only lessons that recurred, scored 8 or higher, or came from someone with write access to the repository become proposals, at most five per retro. Each proposal goes to one place:

- **Check** (first choice): a lint rule, type, test, property test, or script that catches the mistake mechanically, using tooling the repository already has where it can. For logic a rule can describe for every input, retro prefers a property test, chosen from a catalog of patterns (round trip, invariant, idempotence, oracle, model-based); if the repository has no property-based testing library, the proposal includes installing one, and you decide. Retro writes it when you accept it, runs it on the branch, and, where the code before the fix is still in history, shows it would have failed there.
- **Checklist rule**: when no check can express the lesson, a rule an agent can check against finished code, such as an edge case, a loading/failed/empty state, or a library default. It goes in the **botfight checklist**, `botfight-checklist.md` in the repository root.
- **Reviewer note**: something bots keep flagging that is intentional in this repository. It goes in the checklist's `Intentional` section.
- **Guideline**: a convention that shapes how code is written from the start. It goes in `AGENTS.md` (or the nearest nested one), beside the convention it extends.
- **Process**: friction in the review loop itself. Described, not written.

Retro also proposes deleting checklist rules that a lint rule or test now enforces, so the list stays short.

Accepted property tests are listed in the checklist's `## Properties` section, each with a short ID, the rule it guards, and its test file. That builds a catalog of the rules that matter in your repository, learned from real bugs. Fixer and reviewer read it: a change to code a listed property covers runs and extends that property, and a PR that weakens one is a finding. Retro confirms each root cause before proposing anything, treating a finding's own explanation as a lead to check and not a fact (an idea adapted from [Antithesis's research skills](https://github.com/antithesishq/antithesis-skills/tree/main/antithesis-research/references)).

Before proposing anything, retro weighs at least two fixes for each lesson and tests the one it picks against every instance. Each proposal explains, in plain English, what went wrong and why this fix beat the alternative. Where they help, it adds a short code snippet, an ASCII table or diagram, or, for an important decision that rests on a fact you might doubt, a link to a primary source.

You accept, edit, or reject each proposal. Retro writes only what you accept, on a `botfight-retro/<PR>` branch, and asks before committing, opening a PR, or posting its summary comment (with a `🤖 botfight retro` footer) on the top PR of the stack. The first accepted checklist rule creates the file, with a header saying where it came from, and adds a line to `AGENTS.md` telling agents to read it before opening or reviewing a PR.

The checklist closes the loop: reviewer checks every new PR against its rules and names the rule in any finding it causes, and fixer checks its own changes before every push.

Retro never starts itself. Every fixer exit report ends by offering it: strongly once the whole stack has merged, or when the run fixed something serious enough that the rest of the stack could repeat it.

## UI guard

UI changes are hard to review from a diff. `/ui-guard` sets up a Playwright suite in a web repository that catches UI regressions deterministically: no model judgement, the same answer every run. It checks each key page at several window widths:

| Tier | Catches | Baseline |
| --- | --- | --- |
| Invariants | Sideways scrolling, covered buttons, tracked elements missing or cut off, content jumping while loading | None |
| Structure | Buttons, labels, and headings added, removed, or reordered | Accessibility tree |
| Positions | Tracked elements moving, resizing, or dropping below the first screen | Element positions |
| Pixels | Visual changes, on pages you opt in | Screenshots |

Differences come out in plain English, such as `At 375px on checkout: "pay-button" now needs scrolling to see; it was visible on load`.

Baselines are yours: the agent makes them with you during setup, in the same pinned Playwright image CI uses, and proves the suite is stable and catches a deliberate change before you commit it. After that, only a person updates them.

In a botfight, reviewer reports CI's ui-guard result and every baseline the PR changed whenever a PR touches UI, so a PR that updates its own baselines still shows what it changed. Reviewer never runs the suite itself, because that would run the PR's code with your credentials. Fixer fixes layout problems, leaves every difference for you to approve, and never touches baselines. Retro routes UI lessons to new ui-guard pages or tracked elements.

## Attribution

Every comment botfight posts ends with a footer, which is also how each mode recognizes the other's comments:

```
---
🤖 botfight · <agent harness> (<model id>)
```

```
---
🤖 botfight reviewer · <agent harness> (<model id>)
```

```
---
🤖 botfight formatter · <agent harness> (<model id>)
```

Retro's summary comment uses `🤖 botfight retro`, and the other modes treat it as a status record.

Comments from your account without a footer are treated as yours (human).

## Files

Botfight does anything it can decide mechanically with a bundled shell script, not with model judgment: fetching and classifying review activity, the idle clock, fingerprints, the change map, the PR stack, and which property-testing library a repository has. The scripts need only `gh`, `awk`, and `sort` (plus `sha256sum` or `shasum` for fingerprints).


- [`skills/botfight/SKILL.md`](skills/botfight/SKILL.md): invocation, shared loop state, fixer mode, attribution.
- [`skills/botfight/references/launcher.md`](skills/botfight/references/launcher.md): bare `/botfight` and `/botfight all`, which run the whole crew.
- [`skills/botfight/references/reviewer.md`](skills/botfight/references/reviewer.md): reviewer mode.
- [`skills/botfight/references/state-machines.md`](skills/botfight/references/state-machines.md): the reviewer's state-machine checks.
- [`skills/botfight/references/peak-memory.md`](skills/botfight/references/peak-memory.md): the reviewer's peak-memory pass.
- [`skills/botfight/references/formatter.md`](skills/botfight/references/formatter.md): formatter mode.
- [`skills/botfight/scripts/pr-activity.sh`](skills/botfight/scripts/pr-activity.sh): fetches every review thread, review, and comment on a PR and classifies each author (bot, botfight role, human, or outside human).
- [`skills/botfight/scripts/idle.sh`](skills/botfight/scripts/idle.sh): decides whether a loop has gone idle.
- [`skills/botfight/scripts/fingerprint.sh`](skills/botfight/scripts/fingerprint.sh): computes the reviewer's `scope_id` and the formatter's source digests.
- [`skills/botfight/scripts/change-map.sh`](skills/botfight/scripts/change-map.sh): builds the formatter's change map from a PR's file list (needs only `gh`, `awk`, and `sort`).
- [`skills/botfight/scripts/pbt-detect.sh`](skills/botfight/scripts/pbt-detect.sh): finds which property-based testing library each part of a repository uses, or which to suggest (needs only `find`, `grep`, `awk`, and `sort`).
- [`skills/botfight/references/properties.md`](skills/botfight/references/properties.md): the property catalog and how fixer and retro write property tests.
- [`skills/botfight-retro/SKILL.md`](skills/botfight-retro/SKILL.md): retro and the botfight checklist.
- [`skills/botfight-retro/scripts/stack.sh`](skills/botfight-retro/scripts/stack.sh): lists the PR stack containing a PR (needs only `gh`, `awk`, and `sort`).
- [`skills/ui-guard/SKILL.md`](skills/ui-guard/SKILL.md): setting up and reading UI regression checks.
- [`skills/ui-guard/templates/`](skills/ui-guard/templates/): the Playwright suite, config, and CI workflow it copies into a repository.
- [`skills/ui-guard/scripts/compare-base.sh`](skills/ui-guard/scripts/compare-base.sh): runs the suite against another commit's baselines (needs `git`, `tar`, and the repository's Playwright).

## Releasing

Consumers receive a release only when the plugin version changes, so bump `version` (semver) with every change you want to ship. It appears in both `.claude-plugin/plugin.json` (Claude Code) and `.codex-plugin/plugin.json` (Codex); keep the two manifests in step. The marketplace catalogs are `.claude-plugin/marketplace.json` and `.agents/plugins/marketplace.json`.

## License

[MIT](LICENSE)
