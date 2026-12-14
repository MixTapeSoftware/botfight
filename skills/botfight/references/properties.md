# Property tests

A **property test** states a rule that must hold for every input, and the library generates hundreds of inputs and shrinks any failure to the smallest one. One property catches a whole class of bug where an example test catches one case. Use one when the code under test is a pure function, parser or serializer, data transform, money or date arithmetic, reducer, or state machine. Prefer an example test for UI rendering, I/O-heavy glue, and one-off configuration.

## Library

Never pick a library from memory. Run, from the repository root:

```sh
sh <skill-dir>/scripts/pbt-detect.sh
```

It prints, per directory and language, either `found <language> <dir> <libraries> <manifests>` or `missing <language> <dir> <suggested> <manifests>`. Use the line for the manifest nearest the code under test, walking up from its directory. With `found`, write the property with that library, in the repository's existing test runner and style: read one or two existing tests first. With `missing`, installing the suggested library is a new dependency, which only the user decides: the role's own section below says what to do instead. No output means no recognised manifest: treat it as `missing`.

## Choosing the property

Start from the bug, not the code: ask what rule the broken behaviour violated, then find the pattern that states it.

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

- **Generators match the domain**: bounded sizes and ranges the real code accepts, not "any string". An unbounded generator is slow and finds bugs no caller can trigger.
- **It must go red on the bug.** Run it against the code before the fix and show it fails, with the shrunk counterexample. A property that passes on the buggy code proves nothing.
- **Pin the counterexample.** Add the shrunk input as an explicit example in the same test (fast-check `examples`, Hypothesis `@example`, a proptest regression file), so the case is checked every run whatever the random seed.
- **Stay deterministic in CI**: use the library's default run count, no wall-clock or network in the property, and print the seed on failure (most libraries do by default).
