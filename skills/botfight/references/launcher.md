# Launch-all mode

`/botfight` with no arguments, or `/botfight all [<interval> <duration>] [--idle <duration>] [--model <role>=<model>[@<effort>], ...]`, runs the whole botfight crew on the current branch's PR:

| Role                | Mode run by the agent                                                                       |
| ------------------- | ------------------------------------------------------------------------------------------- |
| `fixer`             | Fixer, as in `SKILL.md`.                                                                    |
| `reviewer`          | Reviewer with no instructions: the general review in [reviewer.md](reviewer.md).            |
| `security`          | Reviewer with the security brief below.                                                     |
| `formatter`         | Formatter, as in [formatter.md](formatter.md).                                              |

The session that receives the command is the **launcher**. It never fixes, reviews, or formats inline. It runs the crew in one of two ways:

- **Parallel** (Claude Code): four long-lived background agents, each running its mode's own loop. See [Parallel launch](#parallel-launch).
- **Rotation** (Codex, Grok Build, and any other harness that can start sub-agents): the launcher itself loops, and each round starts short-lived, single-pass agents one after another. No agent starts another agent, and at most two are open at once. See [Rotation](#rotation).

If the harness cannot start sub-agents at all, do not run the roles inline. Report that as a blocker and give the user the four commands under [Parallel launch](#parallel-launch) to start in separate sessions.

The security reviewer's brief is this exact text, so its `scope_id` stays stable across runs:

```
Only review security: authentication, authorization, injection, secrets handling, data isolation, and unsafe input handling.
```

## Models

Each role runs on its own model. Defaults:

| Role        | Claude Code | Codex                 |
| ----------- | ----------- | --------------------- |
| `fixer`     | `opus`      | `gpt-6.1-sol` @ high  |
| `reviewer`  | `opus`      | `gpt-6.1-sol` @ high  |
| `security`  | `opus`      | `gpt-6.1-sol` @ high  |
| `formatter` | `sonnet`    | `gpt-6.1-terra`       |

Where the table gives no effort (every Claude Code role, and the Codex formatter), leave reasoning effort unset unless an override supplies one; the agent then uses the model's default effort.

`--model` takes the rest of the arguments as a comma-separated list of `<role>=<model>` entries, each with an optional `@<effort>` suffix, for example `--model fixer=sonnet, security=opus@max` or `--model reviewer=gpt-6-luna@medium`. `reviewer` sets both reviewers; a `security` entry then overrides the security reviewer alone. Pass model names and efforts through verbatim; the harness decides what is valid. Put timing before `--model`.

Each agent in either strategy starts on its role's model. If the harness rejects a model or effort, start that agent with the harness's default (the inherited model) and say so in the launch report. If the harness cannot set a model per agent at all, start the agents anyway and report that every role runs on the inherited model.

## Shared setup

These steps run once, on the initial invocation. A rotation continuation skips them: it loads the pinned PR URL, deadline, interval, and models from its state file and never re-resolves or creates a PR from the current branch.

1. **Parse arguments.** Use the shared timing and idle defaults from `SKILL.md`. Get the current UTC time (`date -u +%Y-%m-%dT%H:%M:%SZ`), record it as `started`, and compute one `deadline = now + duration`. Never recompute either.
2. **Resolve the PR.** Use `gh pr view` for the current branch. If none exists, push the branch and create one with `gh pr create` against the default branch, the same way fixer step 1 does. Pin the canonical PR URL; reviewers and formatter never create a PR.
3. **Resolve each role's model** for this harness from the defaults and overrides.
4. **Check permissions.** The crew runs `git`, `gh api`, `gh pr`, and the repository's verification checks, and the fixer pushes. Tell the user before starting if the session's permissions would stop any of these, because an unattended agent waiting on a prompt stalls the crew.

## Parallel launch

Start all four agents in one turn, so they run concurrently. Each agent's prompt names the botfight skill, the exact continuation arguments below, and says it was started by the launcher and must end with its mode's exit report as its final message:

- fixer: `fixer until <deadline> every <interval> idle <idle> started <started>`, plus the launcher override below
- reviewer: `reviewer <PR-URL> until <deadline> every <interval> idle <idle> started <started>`
- security: `reviewer <PR-URL> until <deadline> every <interval> idle <idle> started <started> -- <security brief>`
- formatter: `formatter <PR-URL> until <deadline> every <interval> idle <idle> started <started>`

All four share one `started` time and idle duration, and read the idle clock from the same PR, so the crew goes idle together.

Each agent follows its mode's loop, including the fallback to bounded foreground waits when it cannot schedule recurring wakeups. The fixer agent owns the PR title. **Launcher override for the fixer:** its clean condition (`SKILL.md` step 4) is not an exit; it keeps watching until the deadline, the idle timeout, PR close or merge, or a blocker. The reviewers and formatter run until the deadline and can post findings after the fixer goes quiet, so a fixer that exited clean would leave those findings unaddressed and remove the title prefix while the rest of the crew is still active.

Report the launch: the PR URL, the deadline and interval, and each role with its agent ID and the model and effort it actually got. Do not poll the agents. As each one finishes, relay its exit report to the user, putting human items and blockers first. Relay the fixer's retro prompt last.

**Claude Code specifics.** Start each agent with the Agent tool: `subagent_type: "general-purpose"`, `model` set to the role's model, and `effort` only when an override supplies one. Agents run in the background. Background agents have no recurring-wakeup tool, so each mode's loop waits in the foreground with bounded `sleep` calls between checks; that is the expected path, not a failure. They can start their own sub-agents up to three levels below the main session, so the formatter's per-pass sub-agent (two levels down) works unless `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH` is set to `1`; if it cannot, the formatter reports a blocker and stops, and the other roles keep running. The Agent tool's `model` accepts only the aliases `opus`, `sonnet`, `haiku`, and `fable`; treat a full model ID in an override as rejected and fall back as above. Background agents surface every permission prompt in the main session and wait there. Do not use worktree isolation: the fixer must work in the branch's checkout, and reviewers already read code at the pinned SHA without touching the working tree.

## Rotation

The launcher is the **rotation coordinator**. It owns the deadline, the PR title, the exit decision, and all loop state; each pass agent does one bounded job, returns a short structured result, and exits. Each pass agent checks the deadline before it starts and again immediately before any publication or push; once the deadline has passed it does nothing further and returns "expired". Pass agents follow the referenced mode's rules (bot/human classification, the 6/10 rule, frozen areas, attribution footers, completion markers, fidelity) exactly as in a standalone loop.

### State

Keep the state in `$(git rev-parse --git-common-dir)/botfight/<PR-number>/rotation.json` and rewrite it after every pass, so a compacted or restarted coordinator can recover it. Each pass agent keeps its work files in its role's directory beneath it, as `SKILL.md` describes under "Work files"; formatter hand-off files (`sources.json`, `change-map.txt`, `formatted.json`) go in `formatter/`. Never commit them. State:

- PR URL, deadline, interval, idle duration, `started` time, models per role, round count.
- Fixer: original title, previous head SHA, last push time, frozen areas, human items with draft replies, findings fixed and declined.
- Per review scope (`general` and the security brief's `scope_id`): completed `(head SHA, review link)` pairs, any failure, and heads whose ui-guard result is pending.
- Formatter: note comment ID and source digest, the head SHA of the last change map, clarified or skipped source revisions, claim-map rejections.

### Round

1. **Check the deadline.** If it has passed, go to exit.
2. **Fetch PR status and head SHA.** Closed or merged means exit. On the first round, mark the title as in fixer step 2, recording the original title in state.
3. **Fixer pass.** Start one agent on the fixer model (Codex: the built-in `worker` agent). It runs one [Fixer iteration](../SKILL.md#fixer-iteration) against the pinned PR, given the frozen areas and human items already recorded, and returns: commits pushed, findings fixed and declined (score, link), new human items with draft replies, new frozen areas, CI status, and anything blocking. It never changes the title.
4. **Review passes.** Re-fetch the head SHA. For each scope that has no completed review of this head, start a reviewer agent on that scope's model (Codex: `default`); run the two scopes concurrently, since neither touches the working tree. Each runs reviewer loop steps 3 to 6 from [reviewer.md](reviewer.md) once, pinned to that head and scope, and returns the review link, finding count, or failure. Skip a scope whose review of this head is already complete. A scope that carries the current head as ui-guard pending also gets a pass that checks the job and, once it has finished, runs only the follow-up from [reviewer.md](reviewer.md#ui-guard); it returns the follow-up link or "still pending". Drop pending heads that are no longer the PR head.
5. **Formatter passes**, each on the formatter model, one after another:
   1. **Collect**: runs [formatter.md](formatter.md) loop steps 2 and 3. If the note digest matches and every source revision is clarified or skipped, it returns "unchanged" and the formatter steps end for this round. Otherwise it writes the source bundle (source bodies with author, link, and anchor, plus the current note without its change map) to `sources.json`, writes the [change map](formatter.md#change-map) for the head to `change-map.txt`, and returns both paths.
   2. **Format**: the formatting sub-agent from formatter.md, started by the coordinator. It reads `sources.json` and `formatter.md` only, and writes the revised note, clarifications, and claim maps to `formatted.json`.
   3. **Publish**: checks every claim map, rejecting outputs as formatter.md requires, splices `change-map.txt` into the note, then runs formatter loop step 5 and returns the note link, clarifications posted, and rejections.
6. **Decide.** Exit when the deadline has passed, the idle timeout in `SKILL.md` is reached, the PR is closed or merged, or a pass reports a blocker only the user can resolve. Also exit when a round is quiet: the fixer's clean condition from `SKILL.md` step 4 holds, every scope has a completed review of the current head with no ui-guard result pending, and the formatter returned "unchanged". Otherwise wait until `interval` after this round started (or immediately if the round took longer), capped at the deadline, using a recurring wakeup if the harness has one and bounded foreground `sleep` calls if not. Carry `all <PR-URL> until <deadline> every <interval> idle <idle> started <started>` and the state file path in any wakeup.

### Exit

On every exit, including errors: restore the original title as in fixer step 6, then give one combined report: why the crew stopped and rounds run; the fixer exit report from `SKILL.md`; each scope's reviews and findings; the formatter's note link, clarifications, and rejections; and every human item with its draft reply, first. Move the fixer report's retro prompt to the end.

**Codex specifics.** State `model` and `model_reasoning_effort` explicitly in each spawn request; explicit spawn values take precedence over `[agents]` defaults in `config.toml`. `gpt-6.1-terra` is OpenAI's model for clear writing and needs Codex CLI 0.159.0 or later; on an older CLI, run the formatter passes on the inherited model and say so. OpenAI documents no default or supported effort for it, so leave its effort unset. Subagents inherit the parent session's sandbox and approval policy, so the session must already allow network access and workspace writes, or the fixer cannot push. Rotation needs at most two open agent threads, which fits within `agents.max_concurrent_threads_per_session`, but completed agents can keep counting against that limit until closed ([openai/codex#22779](https://github.com/openai/codex/issues/22779)). So record each pass agent's result in the state file, then close its thread before starting the next pass. If the runtime offers no way to close a completed agent and a spawn fails on the thread limit, report that as a blocker.

**Grok Build specifics.** Start each pass agent as a `general-purpose` subagent and never request worktree isolation: Grok's worktrees are detached at their base commit, so a fixer there cannot commit to the PR branch. Grok sets subagent models only in config, through `[subagents.models]` in `~/.grok/config.toml`, which maps a subagent type to a model ID; a spawn cannot name its own model. So by default every role runs on the session's model; say so in the launch report, and tell the user that per-role models need a separate subagent type per role mapped in `[subagents.models]`. Between rounds, use Grok's `/loop` (minimum interval 60 seconds) when available, otherwise bounded `sleep` calls.
