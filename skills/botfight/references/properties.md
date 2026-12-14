# Property tests

A **property test** states a rule that must hold for every input, and the library generates hundreds of inputs and shrinks any failure to the smallest one. One property catches a whole class of bug where an example test catches one case. Use one when the code under test is a pure function, parser or serializer, data transform, money or date arithmetic, reducer, or state machine. Prefer an example test for UI rendering, I/O-heavy glue, and one-off configuration.

Several ideas here are adapted from Antithesis's [property catalog](https://github.com/antithesishq/antithesis-skills/blob/main/antithesis-research/references/property-catalog.md) and [validating claims](https://github.com/antithesishq/antithesis-skills/blob/main/antithesis-research/references/validating-claims.md) guides (Apache-2.0).

## Library

Never pick a library from memory. Run, from the repository root, the script in the botfight skill's own `scripts/` directory (next to botfight's `SKILL.md`; from `botfight-retro` that is `../botfight/scripts/`):

```sh
sh <botfight-skill-dir>/scripts/pbt-detect.sh
```

It prints, per directory and language, either `found <language> <dir> <libraries> <manifests>` or `missing <language> <dir> <suggested> <manifests>`. Use the line for the manifest nearest the code under test, walking up from its directory. With `found`, write the property with that library, in the repository's existing test runner and style: read one or two existing tests first. With `missing`, installing the suggested library is a new dependency, which only the user decides: the role's own section says what to do instead. No output means no recognised manifest: treat it as `missing`.

## Where properties come from

- **Bug history**: a fixed bug is the strongest source, because the fix may not cover every case. Ask what rule the bug broke, and whether a slightly different input would get past the fix.
- **Claimed guarantees**: what the README, docs, API docs, types, and code comments promise ("IDs are unique", "retries are safe", "amounts are never negative"). A claim is something to test, not a fact: write that the code claims it and the property checks it, never that it holds.
- **The repository's catalog**: before writing a new property, read the `## Properties` section of the botfight checklist (see `SKILL.md`, "Botfight checklist"). When a listed property covers the code, extend that property rather than adding a second one.

## Choosing the property

Every property must be **specific and checkable**: not "orders work" but "an order's total equals the sum of its line items after any sequence of edits". Ask what exact condition the test would check; if you cannot write it as code, the property is not ready.

Decide its type:

- **Safety**: a bad thing never happens (a total goes negative, an ID repeats, a decode loses a field). Most properties are this.
- **Liveness**: a good thing eventually happens (after any sequence of commands, the queue drains; a retry loop terminates). Check it at the end of a bounded run, never by waiting on a clock.

Then pick the pattern that states the rule:

| Pattern | Property | Typical bug it catches |
| --- | --- | --- |
| **Round trip** | `decode(encode(x)) == x` | A serializer drops or mangles a field, escaping, or Unicode. |
| **Invariant** | Something stays true: length kept, totals ≥ 0, output sorted, IDs unique | An edge case breaks a guarantee: empty input, duplicates, negatives. |
| **Idempotence** | `f(f(x)) == f(x)` | A normaliser, migration, or retry applies twice. |
| **Two routes** | Two orders of operations agree: `sort(filter(x)) == filter(sort(x))` | A refactor or optimisation changes results on some inputs. |
| **Oracle** | The real code matches a slow, obviously correct version | A fast path diverges from the simple one. |
| **Model-based** | Random command sequences keep the real system in step with a simple model (fast-check `fc.commands`, Hypothesis `RuleBasedStateMachine`, proptest-state-machine, jqwik actions) | A state machine or reducer reaches an impossible state, or an event sequence breaks it. |

When the property needs an oracle that is as complex as the code, pick a weaker pattern (an invariant) over a copied implementation.

## Writing it

- **Generators cover the bug's neighbourhood**: bounded sizes and ranges the real code accepts, wide enough to include inputs near the one that broke it, not "any string". An unbounded generator is slow and finds bugs no caller can trigger.
- **It must go red on the bug.** Run it against the code before the fix and show it fails, with the shrunk counterexample. A property that passes on the buggy code proves nothing.
- **Pin the counterexample.** Add the shrunk input as an explicit example in the same test (fast-check `examples`, Hypothesis `@example`, a proptest regression file), so the case is checked every run whatever the random seed.
- **Stay deterministic in CI**: use the library's default run count, no wall-clock or network in the property, and print the seed on failure (most libraries do by default).

## The repository's catalog

The botfight checklist's `## Properties` section lists the property tests that guard this repository's rules, one line each, maintained by retro with the user:

```markdown
- **`order-total-matches-lines`** · safety · invariant: an order's total equals the sum of its line items after any edits. `test/orders.prop.ts` (#81)
- **`event-codec-round-trips`** · safety · round trip: every event decodes to what was encoded. `src/events/codec.prop.ts` (#92). Open: are unknown fields from newer clients kept or dropped? (needs human input)
```

The slug is the property's ID wherever it is mentioned. Write the sentence at the level of certainty you have: anything unsettled goes in an `Open:` question, not a firm claim the question contradicts. Tag a question `(needs human input)` only after the code and docs failed to answer it.
