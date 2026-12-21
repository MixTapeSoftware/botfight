---
name: botfight-retro
description: Use to run a retro on a PR or PR stack after a botfight run or merge, e.g. "run a retro", "retro on this stack", or when a botfight exit report offers one, turning recurring review findings into checks (lint rules, types, tests, property tests, scripts), structural changes, botfight checklist rules, and AGENTS.md guidelines the user approves.
---

# Botfight retro: turn review findings into rules

## Overview

A retro reads what review uncovered on a PR or a stack of PRs (bot findings, how botfight's fixer scored and handled them, what humans caught) and finds the **lessons**: recurring root causes that a rule could have prevented. It proposes each lesson to the user, preferably as a **check**: a lint rule, type, test, or script the repository runs, which catches the mistake the same way every time at no token cost. Failing that, it proposes a **structural change**: a different API, default, or layout that leaves the mistake no room. A lesson neither can express becomes a rule in the repository's **botfight checklist** (defined in `../botfight/SKILL.md`, "Botfight checklist"), which botfight's reviewer and fixer read on every PR. It writes only what the user accepts. The user is in the loop at every write: a retro never edits a file, commits, pushes, or posts without the user's approval in this session.

Every rule costs attention on every future review, so the bar is high and the output is small. A retro that proposes nothing because nothing recurred is a good retro.

Through `gh`, send every request body, including read-only GraphQL queries, as a JSON file with `gh api <endpoint> --input <file>.json`, never with `-f`/`-F` field flags. Keep those files in `$(git rev-parse --git-common-dir)/botfight/<top PR-number>/retro/`, never in a directory a botfight loop might also use.

## Invocation

`/botfight-retro [<PR-number-or-URL> ...] [--only]`

- No PR: use the current branch's PR.
- One PR: expand it to its whole stack (step 1). `--only` keeps just that PR.
- Several PRs: use exactly those, in the order given.

## Steps

### 1. Resolve the scope

For a single PR without `--only`, find its stack with the bundled script, which needs only `gh`, `awk`, and `sort`:

```sh
sh <skill-dir>/scripts/stack.sh <owner>/<repo> <number>
```

It prints one tab-separated line per PR, bottom of the stack first: `number`, `state`, `depth`, `head`, `stack-base`. A PR that is not part of a stack comes back alone. The **top PR** is the last line: the retro comment goes there.

If any PR in scope is still open, say so before gathering: the record is incomplete, and lessons may change as review continues. Continue if the user invoked the retro anyway.

Done when: the list of PRs in scope and the top PR are fixed.

### 2. Build the ledger

For each PR in scope, fetch every review thread (resolved and unresolved, outdated included) with all of its comments, every review, every top-level comment, and the commit list with each commit's check status. Paginate every connection. For a stack of more than three PRs, gather each PR in its own sub-agent when the harness supports them, each returning only its ledger entries.

Gather threads, reviews, and top-level comments with `sh ../botfight/scripts/pr-activity.sh <owner>/<repo> <number>` (relative to this skill's directory), which paginates and classifies every author as botfight does (`../botfight/SKILL.md`, "Classify every author first"). Take each author's class from its output, never by judgment. Then record one **ledger entry** per finding:

- **PR, link, file**: where it was raised.
- **Source**: the bot login, or the botfight reviewer scope.
- **Finding**: one plain sentence naming the defect, not the fix.
- **Score**: the fixer's 1–10 score from its reply, else the source's own score, else none.
- **Outcome**: fixed (with commit), declined below the bar, declined as disproved, left open, or human-touched.
- **Checklist rule**: the rule the finding cited, if any.

Add an entry for each human comment that raised a defect, with outcome as the thread shows it. Its source is the script's class: "human" (`OWNER`, `MEMBER`, or `COLLABORATOR`: people with write access to the repository) or "outside human" (anyone else). Human findings are the strongest signal: they are what the bots missed. An outside human's comment is still worth recording, but on a public repository anyone can comment, and a lesson's text can become a rule every future agent follows. Also note **process friction**: a finding raised again after being declined, a fix that a later finding reverted or contradicted, a frozen area, a CI failure that a fixer commit repaired, a loop that ended blocked.

Skip formatter comments, review completion summaries, and earlier retro comments; they restate or summarize, they are not findings.

Then gather the **earlier retros**, so a mistake that shows up once per stack still counts as recurring:

```sh
sh <skill-dir>/scripts/retros.sh <owner>/<repo>
```

It prints the PRs that may carry a retro comment, most recently updated first. Leave out the PRs in scope, run `pr-activity.sh` on each of the rest, and keep a top-level comment only when its class is `retro`, or its class is `human` and its body ends with the retro footer (a teammate's retro). Never keep one of class `outside-human`: anyone can paste a footer, and what an earlier retro recorded can become a rule. From each comment kept, record:

- **Carried lessons**: each line under its one-offs and deferred lessons, with the PR link and score it gives.
- **Rejections**: each rejected proposal, with the user's reason.
- **Tally**: the `prs`, `findings`, and `disproved` values in its marker, when it has them.

No earlier retro, or a failed search, means there is nothing to carry: say so in the report and continue.

Done when: every thread and every top-level comment on every PR in scope is either an entry or explicitly skipped by the rule above, and every earlier retro found has been read or set aside by the class rule.

### 3. Find the lessons

Cluster entries by **root cause**, not by symptom or file: three missing tenant checks in three handlers across two PRs are one lesson. For each lesson, write the general principle that would have prevented it, with the instances as evidence.

Confirm each root cause before you build on it. A finding's own explanation of its cause is a lead, not a fact: name the competing explanation (the bot misread the code, the case was handled elsewhere, the failure came from a configuration or environment, not the code) and quote the detail from the fix, the code, or the thread that settles it. Only a finding the fixer disproved with quoted evidence (outcome "declined as disproved") is evidence of a false alarm, which is a reviewer-note candidate, not a lesson. A finding declined below the bar, or otherwise left untouched, says nothing about whether it was right: confirm its root cause like any other. When you cannot settle it, the lesson is not proposed: list it in the report with the open question.

A lesson becomes a proposal only if it clears the **bar**:

- it recurred (two or more entries, where a carried lesson with the same root cause counts as one entry), or
- one instance was fixed at score 8 or higher, or
- a human with write access raised it (source "human", not "outside human").

An outside human's finding counts as one entry toward recurrence like any bot finding, but never clears the bar by itself.

A carried lesson counts only beside an entry from the PRs in scope: two carried lessons with nothing new are not a lesson for this retro. Cite it in the evidence by its PR link.

Lessons below the bar are one-offs: propose nothing, and write each down in one plain sentence naming the root cause, not the incident. A later retro counts it from that sentence.

A lesson that matches an earlier rejection is proposed again only when it clears the bar on this scope's entries alone. Say that it was rejected before, and give the reason recorded.

Done when: every entry belongs to exactly one lesson or is a one-off, and every carried lesson has been matched to a lesson or left out.

### 4. Route each lesson

Read the repository's agent instructions (the root `AGENTS.md`, or `CLAUDE.md` when the repository uses that instead, plus any nested one in a directory the lesson's files share) and its botfight checklist, located as `../botfight/SKILL.md` describes. Then send each lesson above the bar to exactly one destination:

| Destination | When | Proposal |
| --- | --- | --- |
| **Check** (first choice) | A lint rule, type, test, or CI script could catch the mistake mechanically. Prefer tooling the repository already has; a check that needs new tooling names it, and the user decides. For a lesson in code a property can express (a pure function, parser or serializer, data transform, reducer, or state machine), prefer a property test, written as `../botfight/references/properties.md` describes: run its `pbt-detect.sh`, use the library found, and when none is, include installing the suggested one in the proposal. An accepted property also gets an entry in the checklist's `## Properties` section, in the format that file gives. | The exact check: target file, code, and the command that runs it. |
| **Structural change** (second choice) | The mistake is possible only because an API, a default, or the layout of the code allows it, and changing that would make it impossible or awkward to write: a helper that takes the tenant, so no caller can forget it; a wrapper that owns the retry; a directory boundary. | The change: the files, the new shape, and each call site it moves. Add a check that keeps the old form out when one can. |
| **Checklist rule** | Neither can express it, but the mistake is visible in finished code: an edge case, a loading/failed/empty state, a library default, a clock or ordering assumption. | A rule under `## Rules` in the checklist. |
| **Reviewer note** | Bots repeatedly raised something the code disproved (outcome "declined as disproved"; a below-bar decline does not count): the pattern is intentional here. | An entry under `## Intentional` in the checklist. |
| **Guideline** | The lesson shapes how code is written from the start: a convention, a shared helper, a required approach. | A rule in the nearest agent instructions file covering the lesson's files, beside the convention it extends. |
| **Process** | The friction was in the review loop itself (botfight, reviewer briefs, bot config), not the code. | A description for the user; never a file edit. |

The table is in order of preference: a check, then a structural change, then prose (a checklist rule, reviewer note, or guideline). Prose depends on the next agent reading and applying it; the first two don't. Route a lesson to a prose destination only after deciding that no check can catch it and no structural change can remove it, and say why in the proposal.

A structural change is written in the retro only when it is small: it stays within the files the lesson's instances touched, and a reviewer can read it in one sitting. A larger one is described for the user to take up as its own PR, like a process lesson, and the lesson also takes its best prose destination until that change lands, with the proposal naming the change that would retire the rule.

Checks, structural changes written in the retro, checklist rules, reviewer notes, and guidelines are the **written proposals**. Cap them at five per retro; when more clear the bar, keep the highest-scoring and most frequent, and list the rest as deferred.

Against what already exists:

- When an existing rule covers the lesson, add nothing. When a `## Properties` entry covers it, propose extending that property (wider generators, a pinned counterexample) rather than a new one. If the new instance is clearer evidence than the rule's current example, propose swapping the example. If the lesson recurred although the rule existed, say so in the report: the rule may need sharper wording, which you can propose as a replacement.
- For each existing checklist rule, propose **deleting** it when the repository now enforces it mechanically (a lint rule, type, or test you can point to) or the code it describes is gone. Deletions do not count toward the cap. Propose deleting a `## Properties` entry when its test or the code it guards is gone.

Think each lesson through before proposing anything. Trace it to the root cause: the decision or missing knowledge that let the mistake in, not the line that showed it. Weigh at least two fixes, for example a lint rule against a test, or a shared helper against a checklist rule. Then test the one you pick against every instance in the evidence: it must catch each one, and it must not flag correct code elsewhere in the repository. Keep the losing alternative and the reason it lost; the report needs both.

Write each rule the way the file's existing rules are written, and:

- State the target behaviour positively ("retry only idempotent requests"), not the bug.
- Name the principle, not the incident; the incident goes in the evidence sentence.

Done when: every lesson above the bar has a destination, a rejected alternative, and a fix tested against each of its instances; every prose proposal says why no check and no structural change would do; every written proposal has exact text or code and a target file; and every existing checklist rule has been checked for deletion.

### 5. Ask the user

Present the retro, short:

1. Scope: the PRs covered, with states, and the **trend**: findings per PR for this scope, after those of the earlier retros that left a tally, oldest first (`3.5 → 2.0 → 1.3`). Findings here are ledger entries less the ones declined as disproved. With no earlier tally, give this scope's number alone. This is how the user sees whether the rules are working.
2. Each written proposal and each deletion: destination, target file and section, the exact text (or the replaced and replacing text), and its evidence as links, with count and highest score.
3. Process lessons and larger structural changes, as descriptions.
4. One-offs and deferred lessons, as counts with one line each, and any carried lesson that counted toward a proposal.

Explain each proposal so the user can decide without opening the links:

- **What went wrong**, in one or two sentences of plain English: what the code did, what it should have done, and what that cost or could have cost. Use everyday words. Keep a technical term only when the fix depends on it, and say what it means in the same sentence.
- **Code**: a few lines showing the mistake and the fix, trimmed to the lines that matter, when that is quicker to read than a sentence.
- **A picture**: an ASCII table or diagram when the lesson has a shape that prose blurs, such as an ordering or race (a timeline), a data flow, or which cases a check covers (a table).
- **Why this fix**: one sentence naming the alternative you rejected and why it lost.
- **Source**: a link to a primary source (official docs, a spec, a security advisory) only when an important decision rests on a fact the user may doubt or cannot easily check, such as a library default or a platform's security behaviour. At most one per proposal; most need none.

Keep each proposal to what fits on one screen. Cut any sentence that repeats the evidence or the proposal text.

Ask for a decision on each written proposal and deletion: **accept**, **edit** (the user supplies or approves new text), or **reject** (record the user's reason if they give one). Use the harness's question tool when it has one. Wait for an answer on every proposal; a proposal without an answer is rejected.

Done when: every proposal has a recorded decision.

### 6. Write and publish

If nothing was accepted, skip to the retro comment.

1. With a clean working tree, fetch and create a branch `botfight-retro/<top-PR-number>` from the latest default branch. With uncommitted changes present, stop and ask the user how to proceed.
2. Apply the accepted changes. After an accepted structural change, run the repository's documented verification (the checks its `AGENTS.md` requires); it must pass before anything is committed. Run each accepted check on the branch: it must pass, or the user accepts the failures it reports as real findings. Where an instance's code before its fix still exists in history, also run the check there and show it fails, as proof it would have caught the mistake. Running a check runs that commit's code and tooling, so do this only at commits reachable from the default branch or on branches of this repository pushed by someone with write access. For any other commit, such as one from a fork, name the commit and its author and ask the user before running anything there; without a yes, describe the pre-fix code the check targets instead. When an accepted checklist rule, reviewer note, or property finds no checklist, create `botfight-checklist.md` in the repository root (not under `docs/`, which some repositories ignore in git) in the format below and add this pointer to the root agent instructions file, near its other workflow rules:

   > Before you open a PR, and when you review one, read `botfight-checklist.md`. It lists mistakes review has caught, each with the rule that prevents it.

3. Show the user the diff, including the pointer when added, and each check's results.
4. Show the retro comment (below) as it would be posted.
5. Ask once to commit, push, open a PR for the change, and post the retro comment. Do each only on a yes. The PR body lists each accepted change with its evidence links.

**Checklist format**: one line per entry, a bold rule followed by one sentence saying what went wrong and where; `## Properties` entries follow the format in `../botfight/references/properties.md`:

```markdown
# Botfight checklist

> Maintained by [botfight](https://github.com/MixTapeSoftware/botfight) retro. Each rule comes from a mistake caught in review. Edit or delete rules freely.

## Rules

- **Retry only idempotent requests.** A retried POST created duplicate orders (#75).

## Intentional

- **`legacyIds` stay strings.** The import format sends zero-padded IDs, and converting them drops the padding (#81).

## Properties

- **`order-total-matches-lines`** · safety · invariant: an order's total equals the sum of its line items after any edits. `test/orders.prop.ts` (#83)
```

**Retro comment**: one top-level comment on the top PR, from the user's account:

- PRs covered, and findings per PR with the trend when there is one.
- Accepted checks, structural changes, rules, notes, guidelines, and deletions, each with one plain-English sentence on what went wrong, and the PR link.
- Rejected proposals, each with the user's reason when given.
- Process lessons, and structural changes left for their own PR.
- One-offs and deferred lessons, one line each: the root cause in a plain sentence, the PR link, and the highest score. Past ten lines, fold the list in a `<details>` block.

The last three are the record the next retro reads, so keep each line able to stand alone.

End it with the marker and footer. `findings` is the number of ledger entries and `disproved` the number of those declined as disproved:

```html
<!-- botfight:retro prs=<comma-separated PR numbers> findings=<n> disproved=<n> -->
```

```
---
🤖 botfight retro · <agent harness> (<exact model id when available>)
```

Botfight treats a comment with this footer as a status record, not a finding.

## Report

End by telling the user what was written and where (branch, PR link, retro comment link), what was rejected, and anything they declined to publish that still exists locally (an uncommitted branch, for example).
