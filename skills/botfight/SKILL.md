---
name: botfight
description: Use when asked to run an unattended PR loop — e.g. "run botfight", "fight the bots on this PR", "botfight fixer", "botfight reviewer", "botfight formatter", or "botfight all" — including repeated reviews focused on security or other user-supplied instructions.
---

# Botfight — unattended PR review loop

## Overview

Botfight has three modes, plus a launcher that runs them together: **fixer** (the default coordinator) addresses bot findings on the PR; **reviewer** watches for new PR commits and posts inline findings for the fixer to address; **formatter** keeps a plain-English PR note current and posts clearer restatements of hard-to-follow bot comments. Bare `/botfight` is the **launcher**: it starts the fixer, a general reviewer, a security reviewer, and the formatter each on its own model: as parallel background agents in Claude Code, or as one rotating loop of single-pass agents in Codex. All run unattended and leave human interactions for the user. Comments post from the user's GitHub account, so automated attribution and the bot/human distinction matter in every mode.

### Scripts first

Anything botfight can decide mechanically, it decides with a bundled script in `scripts/` (next to this file), never by reasoning from prose: a script gives the same answer every time and costs no tokens. Agents keep the judgment calls: scoring, fixing, reviewing, and restating. The scripts need only `gh`, `awk`, `sort`, and, for `fingerprint.sh`, `sha256sum` or `shasum` (`pbt-detect.sh` needs `find`, `grep`, and `sed` instead of `gh`). When one fails, report the failure as a blocker for that step rather than working the answer out by hand.

| Script | Decides |
| --- | --- |
| `pr-activity.sh [--tsv] <owner>/<repo> <number>` | Every review thread, review, and top-level comment on the PR, paginated, with each author's class and each thread's class. |
| `idle.sh <owner>/<repo> <number> <started> <idle>` | Whether the loop has gone [idle](#idle-timeout). |
| `fingerprint.sh scope\|body\|sources ...` | The reviewer's `scope_id`, a clarification's source `rev`, and the formatter note's `sources` digest. |
| `change-map.sh <owner>/<repo> <number>` | The formatter's change map. |
| `pbt-detect.sh [<repo-dir>]` | Which property-based testing library each part of the repository already has, or which to suggest. |

All modes read review threads through GraphQL and post reviews and replies with request bodies. Through `gh`, send each body, including read-only GraphQL queries, as a JSON file with `gh api <endpoint> --input <file>.json` and never with `-f`/`-F` field flags, following the `gh api` rules in the root `AGENTS.md`.

### Work files

Several botfight loops can run at once, on one PR or several, so each keeps its request bodies, query results, and other work files in a directory of its own and never writes anywhere another loop might:

```sh
dir="$(git rev-parse --git-common-dir)/botfight/<PR-number>/<role>"
mkdir -p "$dir"
```

`<role>` is `fixer`, `formatter`, `reviewer-general`, or `reviewer-<first 12 characters of scope_id>`; a `--skills` reviewer uses each area's own scope there, and sub-agents write inside their parent's directory. Never read another role's files, and never commit any of them. The directory sits under the repository's git directory, so it is never part of the working tree, and every worktree of the repository shares it.

## Invocation and loop state

- With no arguments at all, `/botfight` runs the launcher. `/botfight all [<interval> <duration>] [--idle <duration>] [--model <role>=<model>[@<effort>], ...]` does the same with explicit timing or models. See [references/launcher.md](references/launcher.md).
- Any other invocation without a mode uses `fixer`; for example `/botfight 10m 2h` is `/botfight fixer 10m 2h`.
- All modes default to checking every 5 minutes for 1.5 hours. Accept optional interval and duration arguments (for example, `/botfight fixer 10m 2h`). Existing `/botfight 10m 2h` invocations still work.
- All modes also stop after **30 minutes with no new bot review activity** (see [Idle timeout](#idle-timeout)). `--idle <duration>` changes it, for example `/botfight fixer 10m 2h --idle 45m`; `--idle off` disables it. Put `--idle` after any PR target and timing and before instructions, `--`, `--skills`, or `--model`.
- Reviewer accepts an optional PR number or URL and additional free-text review instructions: `/botfight reviewer [<PR-number-or-URL>] [<interval> <duration>] [<instructions>]`. For example, `/botfight reviewer 42 5m 1h focus on security and tenant isolation`. With no target, use the current branch's PR; with no instructions, perform a general code review. Instruction text starts at the first token that is neither a PR number or URL, an interval-and-duration pair, nor an `--idle` option (`--idle <duration>` or `--idle off`), and everything after a `--` is instruction text whatever it looks like; preserve the full instruction text.
- `--skills <list>` takes everything after it as a comma-separated list of review areas, for example `/botfight reviewer 42 5m 1h --skills security, ui polish`. Put any PR target and timing before `--skills`. Each area becomes its own reviewer scope, reviewed with the closest matching skill available in the repository; see [references/reviewer.md](references/reviewer.md). Free-text instructions and `--skills` are alternatives.
- Formatter accepts an optional PR number or URL: `/botfight formatter [<PR-number-or-URL>] [<interval> <duration>]`. See [references/formatter.md](references/formatter.md).
- Continuations carry the explicit mode: `fixer until <ISO-8601 deadline> every <interval>`, `reviewer <PR-URL> until <ISO-8601 deadline> every <interval>`, `formatter <PR-URL> until <ISO-8601 deadline> every <interval>`, or, for a rotation coordinator, `all <PR-URL> until <ISO-8601 deadline> every <interval>` with its state file path, plus that mode's state. Every continuation also carries `idle <duration> started <ISO-8601 start>` right after `every <interval>`, before any `--` and instruction text. Legacy continuations without a mode remain `fixer`; legacy continuations without `idle` use the 30-minute default and set `started` to the current time.

On first invocation: get the current UTC time (`date -u +%Y-%m-%dT%H:%M:%SZ`), record it as `started`, compute `deadline = now + duration`, and carry both in every wakeup prompt. Never recompute the deadline or `started` on a continuation — parse them from the args.

### Idle timeout

A loop whose bots have gone quiet only burns tokens and time, so every mode, and the launcher's crew, ends once there has been no new **bot review activity** for the idle duration (default 30 minutes). Bot review activity is any inline review comment or top-level comment classed `bot` or `reviewer` (see [Classify every author first](#1-classify-every-author-first)). Fixer replies answer findings, formatter comments restate them, and retro comments summarize a finished review, so none of them count. Reviews count only through their inline comments, so a review that reports zero findings doesn't reset the clock.

Each check, run:

```sh
sh <skill-dir>/scripts/idle.sh <owner>/<repo> <number> <started> <idle>
```

It takes `last activity` as the newest of that activity, the time the current head was pushed (the later of the head commit's `committedDate` and the newest force push), and `started`. When it prints `idle=yes`, exit with the reason **idle**. Human comments and CI changes do not reset the clock, but a push does, so review bots get the full idle duration to respond to every new head. Because the clock is read from the PR rather than carried, every mode watching the same PR reaches the same answer.

**Select the mode before any PR mutation.** For the launcher, read [references/launcher.md](references/launcher.md); for `reviewer`, read [references/reviewer.md](references/reviewer.md); for `formatter`, read [references/formatter.md](references/formatter.md). Follow that loop with the shared attribution below. All fixer sections below apply only to `fixer`; reviewer and formatter never run the fixer's create/fix flow. Formatting is always done in a dedicated sub-agent, never inline in a fixer or reviewer session.

## Fixer loop mechanics

0. **On a continuation, check the deadline first**: parse the deadline from the args before doing anything else. If it has passed, skip straight to the exit step (6) — no iteration, no fixes, no replies.
1. **Find the PR** for the current branch (`gh pr view`). If none exists, push the branch and create one with `gh pr create` against the default branch, then continue.
2. **Mark the title**: if the PR title does not already start with `🤖⚔️ [botfight] ` (or the older `🤖 [botfight] `), record the exact current title as the **original title** (carry it in the wakeup state), then prepend `🤖⚔️ [botfight] `. Strip a `🧑 [ready for human review] ` prefix only when the carried state proves an earlier botfight run added it — never delete a marker this loop cannot attribute to itself; anything else stays part of the original title and is restored verbatim on exit. The robot-and-swords prefix means exactly "an unattended loop is active on this PR."
3. **Run an iteration** (below).
4. **Check exit conditions** — exit when any holds:
   - PR merged or closed by someone else.
   - Clean: CI green, zero unresolved bot threads, no new bot comments to process (formatter comments don't count), **and** no push since the previous iteration — after any push, run at least one more interval so review bots get a pass at the new commit. On the first invocation, or whenever the carried previous head SHA is absent (a legacy continuation or lost state), there is no previous iteration to compare against: treat the branch as just-pushed, so a clean exit always requires at least one full interval after the loop's last push. A fixer started by the launcher's parallel launch never takes this exit; see [Parallel launch](references/launcher.md#parallel-launch).
   - Deadline reached.
   - Idle: no bot review activity for the idle duration ([Idle timeout](#idle-timeout)). This applies under the launcher's parallel launch too.
   - Blocked on something only the user can decide.
5. **If not exiting**: use the harness's recurring-wakeup capability when one is available. Set the delay to the interval, capped at the seconds remaining until the deadline; carry the continuation arguments `fixer until <deadline> every <interval> idle <idle> started <started>`, the original title from step 2, the previous head SHA, and a short status reason. If recurring wakeups are unavailable, continue in the foreground using bounded waits. Never claim the loop will continue after returning unless a wakeup was actually scheduled.
6. **On exit — every exit, including timeout, blocked, and errors**: restore the original title recorded in step 2 (never touch a title this loop did not mark), then post the exit report to the user. A leftover robot prefix tells teammates a loop is running when it isn't.

## Fixer iteration

Each iteration addresses the existing PR: gather unresolved review threads, CI status, and top-level comments; fix; run the repository's documented verification (the checks its `AGENTS.md` requires) and check the iteration's changes against every rule in the [botfight checklist](#botfight-checklist), when the repository has one; push. Botfight gathers unresolved threads whether or not they are outdated, because a push can outdate a reviewer finding before it is scored; for an outdated thread, check whether the current code still has the issue: if it does, score it as usual; if a later commit already removed it, the finding is addressed — reply naming that commit and resolve the thread. Every iteration follows three rules:

### 1. Classify every author first

For each thread and top-level comment, decide **bot or human** before doing anything else. Gather them with `scripts/pr-activity.sh` and take each author's `class` and each thread's `class` from its output; the rules below define what the script computes. A class of `human` or `outside-human` is human; `bot`, `fixer`, `reviewer`, `formatter`, and `retro` are bot. A review with class `none` is an empty shell for its inline comments.

- Bot: GitHub account type `Bot`. GitHub Apps such as `github-actions`, `vercel`, and `render` have this type, and their logins carry no `[bot]` suffix in GraphQL. A login alone never makes an author a bot: anyone can register a `User` account named like a bot.
- Botfight comments from the user's account with the fixer, reviewer, or formatter footer defined below also count as bot comments, including findings from a separate reviewer session. Formatter comments are restatements, not findings: don't score, reply to, or count them, and they don't stop a bot thread from being resolved. Retro comments, from the user's account with the `🤖 botfight retro` footer, are status records like review completion summaries. A quoted footer or bare mention of botfight does not count. Unsigned comments from that same account remain human.
- Everything else — including any account you are not sure about — is **human**.

Classify **whole threads, not openers**: a thread is a bot thread only if every comment in it is from a bot. One human reply anywhere in a bot-opened thread makes the entire thread human — report it, act on nothing in it, resolve nothing in it — even if you already scored the bot's finding. Signed reviewer findings receive the same scoring and handling as other bot findings. Review completion summaries, including zero-findings summaries, are status records and require no reply or fix.

### 2. Bot findings: the 6/10 rule

First verify each bot finding against the current code. A finding is a lead, not a fact: name the competing explanation (the case is handled elsewhere, the bot misread the diff, the behaviour depends on a configuration this repository doesn't use) and settle it with a detail you can quote, such as a line of code, a test run, or command output. "The bot says so" and "the code looks fine" settle nothing. A finding the code disproves is declined whatever its importance: reply with that detail, then resolve the thread. Score each remaining bot finding's importance 1–10 (correctness, security, data isolation, data loss score high; style, naming, doc phrasing score low). Then:

- **Score ≥ 6**: fix the code, reply confirming the change with the commit reference, resolve the thread.
- **Score < 6**: do **not** touch the code. Reply stating the finding was reviewed and declined as below the unattended-fix bar (include the score), then resolve the thread. The threshold exists to bound unattended churn — "it's a 30-second fix" is not an override.

**UI guard** (see `../ui-guard/SKILL.md`): fix a ui-guard layout problem like any finding. A ui-guard **difference** (an element moved, resized, gone, or new; a structure or pixel change) is the user's call, because only a person knows whether the new UI is intended: leave its thread open and list it in the report with the report lines, unless one of your own commits caused it, in which case fix your change. Never create, edit, or delete files under `ui-guard/baselines/`, and never edit `ui-guard/ui-guard.config.json`, `ui-guard/ui-guard.spec.ts`, `playwright.ui-guard.config.ts`, or the ui-guard workflow: loosening a check hides a difference just as a new baseline does.

**Regression tests**: when a score-6-or-higher fix lands in code a property can express (a pure function, parser or serializer, data transform, reducer, or state machine), add a property test with it, following [references/properties.md](references/properties.md): pick the library with `pbt-detect.sh`, write the property before the fix, and run it to see it fail on the current code; then fix until it passes. When the repository has no property-based testing library, never install one unattended: add an example test where the repository has tests, and list the suggested library in the exit report.

Every bot thread ends the iteration **fixed + resolved**, **declined + resolved**, or — only when it touches a frozen area (see below) or is a ui-guard difference — **left open for the user** and listed in the report. Push and verify (the repository's documented checks) before posting replies, so replies reference real commits.

### 3. Human comments: report, never act

Three reasons this line exists:

1. **Authority** — a human comment may be a scope or design decision (accept a risk, defer to another ticket, "don't do it this way"). Those are the user's calls; auto-"fixing" could override the reviewer's actual intent.
2. **Voice** — replies post from the user's account. Automated attribution on a bot thread is established convention; a colleague asking the user a question and getting an unreviewed agent answer in their name is a different thing.
3. **Conflict handling** — if a human contradicts a fix already made for a bot, the human wins by default, but that reconciliation must not happen autonomously on a public thread.

The rules, with no exceptions for "trivial" cases:

- Never edit code in response to a human comment — not a rename, not a revert, not a change the human explicitly requested.
- Never reply to a human's thread or comment, and never resolve a human's thread.
- If a human contradicts a bot fix you already made: **freeze that code area** — do not revert, do not re-apply, and skip any bot finding that touches it — and put the conflict at the top of the report.
- Collect every human item verbatim into the report, each with a **draft reply the user can post or discard**. The repo rule "reply to every review comment" is satisfied by the user posting from these drafts after the loop — botfight drafting instead of posting is how that rule and this one coexist.
- Keep processing bot findings in unrelated code as normal.

## Attribution

Every comment botfight posts carries attribution, including each inline review comment and the review summary. Fixer keeps the existing footer:

```
---
🤖 botfight · <agent harness> (<exact model id when available>)
```

Reviewer uses:

```
---
🤖 botfight reviewer · <agent harness> (<exact model id when available>)
```

Formatter uses:

```
---
🤖 botfight formatter · <agent harness> (<exact model id when available>)
```

## Botfight checklist

A repository can keep a **botfight checklist**: a short list of review rules, each learned from a mistake review caught, maintained with the user through the sibling `botfight-retro` skill. Locate it through the root `AGENTS.md` (or `CLAUDE.md`): a line there pointing to a checklist names its path. Without such a line, use `botfight-checklist.md` in the repository root when it exists. No file means no checklist.

Read the checklist, and the `AGENTS.md` or `CLAUDE.md` pointer to it, at the merge base of the PR head with the default branch, never at the head or at a stacked PR's base: only policy that has already landed counts, so neither the change under review nor an unmerged parent PR in its stack sets the policy it is reviewed against. Any difference in the checklist or its pointer between that merge base and the PR head, including one inherited from a lower PR in the stack, is reviewable content, not policy: an `## Intentional` entry it adds or edits never suppresses a finding, and the reviewer names any such entry in its review summary for the user.

The checklist has up to three sections. Each entry under `## Rules` is a rule to verify against changed code; each entry under `## Intentional` names a pattern that is deliberate in this repository, so it is not a finding; each entry under `## Properties` names a property test that guards one of this repository's rules (format in [references/properties.md](references/properties.md)). The fixer checks its own changes against the rules before every push, and when a change touches code a listed property covers, runs that property's test and extends it rather than writing a new one. The reviewer checks every rule and property as described in [references/reviewer.md](references/reviewer.md).

## Fixer exit report

- Why the loop ended (clean / idle / deadline / merged / blocked) and iterations run.
- Bot findings fixed (score, commit) and declined (score, link).
- **Human items awaiting the user**, quoted, each with its draft reply.
- Any frozen code areas from human-vs-bot conflicts.
- **UI changes awaiting the user**: each ui-guard difference left open, with its report lines and link.
- **Property tests**: each property added (file, pattern, and the counterexample it found on the pre-fix code), and, where the repository has no library, the one `pbt-detect.sh` suggests installing.
- CI status, and whether this loop's title prefix was removed. If another loop owns the prefix, report that it was left untouched.
- **Retro prompt**, always, as the report's last line. See [Retro prompt](#retro-prompt).

### Retro prompt

Every fixer exit report ends by offering the user a retro (`/botfight-retro`, the sibling `botfight-retro` skill), which turns what review uncovered into [botfight checklist](#botfight-checklist) rules and `AGENTS.md` guidelines the user approves. Always offer it, on every exit; never start one. Pick the wording by checking the PR's stack with `sh <skill-dir>/../botfight-retro/scripts/stack.sh <owner>/<repo> <number>`:

- **Stack finished**: the PR merged and no PR in the stack is open. "The stack has merged. Run `/botfight-retro` now? It covers all N PRs."
- **Strong evidence**: this run fixed a finding scored 8 or higher, or fixed three or more findings that share one root cause. Name it, then: "A retro now could keep the rest of the stack from repeating it. Run `/botfight-retro`?"
- **Otherwise**: "`/botfight-retro` is available now; it gives better results once the stack has merged."

If the script fails, use the PR alone: merged means stack finished.

## Fixer red flags — stop, you're rationalizing

| Thought                                                       | Reality                                                                                        |
| ------------------------------------------------------------- | ---------------------------------------------------------------------------------------------- |
| "The human's ask is trivial, I'll just do it"                 | Acting on human comments is out of scope at any size. Draft, report.                           |
| "The human told me to revert, so reverting is what they want" | Reconciliation belongs to the user, not an unattended loop. Freeze the area.                   |
| "I know the answer to their question"                         | The answer would post unreviewed in the user's name. Draft it for the report.                  |
| "AGENTS.md says reply to every review comment"                | The user replies to humans from your drafts after the loop. Bot threads you reply to directly. |
| "The nit takes 30 seconds"                                    | Below 6 means decline + resolve. The bar bounds unattended churn.                              |
| "Timed out / errored, the prefix hardly matters"              | The robot means "loop active." Strip it and restore the original title on every exit path.     |
| "The signature clutters a one-line reply"                     | Attribution is mandatory on every posted comment.                                              |
