# Protocol v1.0 · Addendum 01 · Storage cursor sensitivity analysis

**24 December 2026 UTC · Stage 1 · 0 of 360 main trials started at registration**

This supplement to the [revised v1.0 protocol](protocol-v1.0.md) asks how much one known timing failure could change the comparison of verification modes. The first registration is preserved at Git commit `17197c07895ecf71222d3d06d5124ff89d3ff80a`. On 24 December 2026, with no main results available, we removed the dependency on a second browser grade to match the revised primary rule. The selection criteria, one-recheck limit and original observations remain unchanged.

## Evidence available before registration

Earlier pilots and calibrations were available. No main solutions, grades or comparative results were available. In a clean rebuild, the empty controls passed 20/20 and the references passed 19/20. The visible suite rejected the reference for `ft-local-time-human-clock` before six hidden checks could run. All 173 reference checks that ran passed. The first calibration remains failed. We stopped a second calibration during the empty controls and draw no conclusions from it.

The failure came from [Fizzy's storage test](https://github.com/basecamp/fizzy/blob/8112b3dbafeea72225c1ed09ae170e8cbe2d1195/test/models/storage/totaled_test.rb#L88-L95). It expects the second entry to supply the cursor. [The implementation](https://github.com/basecamp/fizzy/blob/8112b3dbafeea72225c1ed09ae170e8cbe2d1195/app/models/concerns/storage/totaled.rb#L32-L45) uses the greatest ID. [Fizzy generates UUIDv7 IDs](https://github.com/basecamp/fizzy/blob/8112b3dbafeea72225c1ed09ae170e8cbe2d1195/lib/rails_ext/active_record_uuid_type.rb#L7-L12). When both entries share a millisecond, the second ID can sort first.

In isolated repetitions without a solver patch, we observed 28 failures in 200 tests on the original image and 26 in 200 on the rebuilt image. Every failure had the same millisecond and reversed ID order. With a diagnostic 3 ms gap, both sets had zero failures in 200 tests. The original visible suite also passed on both images when we replayed the same reference patch and seed. These probes establish a possible source of erroneous zeros. They cannot estimate its rate in the study or rule out a real regression in an individual solution.

A separate offline rehearsal of the supplement used the original failed reference patch in the rebuilt image. The visible suite and all six hidden checks passed. A second invocation reused the saved measurement. The failed calibration retained its zero. The SHA-256 of the private evidence inventory is `3871ebd6194b29b93d592fde05f979081df27bd9e2c34d9bdb667c748f677952`.

## What stays fixed

We retain the task text, environment patches, reference solutions and hidden tests of [Rails Foundation Stage 2](https://github.com/rails/ai-evals/blob/5d79e25c7493e3518949c0dfbdd8f9d0ff8dca3f/methodology.md#grading), built by Evil Martians. We retain the original visible test and the v1.0 harness, including its existing browser synchronization. No diagnostic delay enters the benchmark. A visible failure still earns zero on that grading pass. The first valid grade fixes the primary outcome for every ticket.

The supplement runs after the main audit and final export. It cannot start a solver, change its patch or consume model quota. It contributes no new scheduled cells, retries, tokens or agent time to the study. It leaves calibration, pilots, the selection of later review cases and their scores untouched.

## Which results qualify

Apply the same rule to each mode in schedule order. Use only the submitted patch and the first **scored** grade of the cell, including a scored timeout. Ignore prior unscored attempts, intermediate critic patches, setup probes and audit-only symptoms.

1. The original result has zero reward. The visible suite exited with status 1. No hidden tests ran and no verifier error was recorded.
2. The saved verifier log contains a single completed visible suite with one failure and zero errors. The only failure is `Storage::TotaledTest#test_materialize_storage_updates_cursor_to_latest_entry` at `test/models/storage/totaled_test.rb:94`.
3. The expected and actual values in the assertion diff decode as two distinct base-36 UUIDv7 values with a common 48-bit millisecond timestamp. The expected value sorts before the actual value. A matching test name alone is insufficient.
4. The submission passes the [source exclusions](../analysis/storage_sensitivity/failure.rb). We exclude `ft-active-storage-tracking` because its original task setup removes the test. Edits to the test, relevant storage or identifier code and shared test infrastructure can themselves change the failure. We also exclude patches with recorded tampering, protected-file edits, suppression flags or signs of test weakening. These conservative screens can miss indirect changes.

Every candidate must match the scheduled series, task, recorded trial, immutable image and archived patch digest. Missing or inconsistent identification stops the analysis. Other failures and ambiguous or incomplete log signatures keep their original outcome. There is no manual override and no search for new failure classes after results are known.

## One additional offline grade

For each eligible cell, run the full v1.0 verifier once in a fresh, network-disabled container on the exact submitted patch. Use the frozen image, setup, restore paths, timeouts, default test ordering policy and scoring rules. Retain the original log and replay log, including the test seeds they report. Leave every primary file in place.

| Observation | Handling in this sensitivity analysis |
|---|---|
| No eligible signature | Carry forward the primary outcome, including any missing grade. |
| Visible suite passes | Run all hidden checks and use the verifier's actual reward, including zero or partial credit. |
| Another ordinary visible failure | Use the verifier's zero. |
| Same isolated UUID inversion recurs | Leave the supplemental reward missing. |
| Interruption, technical error or incomplete replay evidence | Leave the supplemental reward missing. The one opportunity has been spent. |

**Browser tickets.** Apply the same eligibility and recheck rules to all tickets. For example, if the original grade is zero after the qualifying failure and the single recheck passes all checks, the primary score stays zero and the supplemental score is 1.00. No second browser observation is requested. A failure seen only during development or audit cannot trigger this analysis.

## Reporting and interpretation

Keep all 360 scheduled cells, including all 60 per mode. Missing rewards stay blank and contribute zero confirmed successes. Reuse the [frozen analysis](../bin/analyze) for both sets of results, including the original task order, paired repetitions, five baseline contrasts, Holm correction and 10,000 bootstrap draws with seed 295. Report the number of signatures, exclusions, rechecks and unresolved cases per mode, plus the change in confirmed successes and contrasts. Show both analyses even if nothing changed. Keep the original claims and statistical decisions primary. The supplemental comparisons describe sensitivity to one identified failure mechanism.

## Operational record

Run the following command once **after** session verification, audit and the final primary export.

```sh
bundle exec ruby analysis/storage_sensitivity.rb --run
```

Run it from the repository root on the private installation for the `gemini-helium-high` v1.0 series. The manifest, runtime and bound schedule must agree on the model. The pre-trial switch to High and the Batch audit correction leave the storage failure signature, eligibility and one-recheck limit unchanged. The optional `--plan` flag in place of `--run` checks eligibility without Docker or writes. The tool requires the bound schedule in the revised manifest, a first scored grade for each cell, audit records and a matching `work/runs.csv`. Run the audit and this analysis sequentially.

The [analysis command](../analysis/storage_sensitivity.rb) creates a private `work/storage-sensitivity-v1/` directory. `selection.json` fixes all decisions and input digests before any recheck. Each eligible cell has a reservation written before grading and a receipt with evidence digests on completion. Rerunning the command reuses recorded measurements. A reservation without a receipt counts as interrupted. Preserve this directory with the original archive. Never delete a reservation to retry a measurement.

- `report.md` compares the two sets of results by mode.
- `summary.json` includes counts, score summaries, contrasts, intervals and sensitivity bounds.
- `cells.csv` records primary, recheck and sensitivity results separately. Its scope is `storage_sensitivity`. Keep the ledger, raw logs and individual records private.

Verify the [separate checksum list](protocol-v1.0-addendum-01.sha256) and test the supplement on synthetic data without running a model or starting the main study.

```sh
shasum -a 256 -c docs/protocol-v1.0-addendum-01.sha256
bundle exec ruby test/storage_sensitivity_test.rb
```
