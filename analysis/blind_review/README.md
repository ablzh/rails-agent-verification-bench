# Masked review after submission

This workflow begins **after v1.0**. The main benchmark and its publication are independent of this setup. Stage 2 uses Codex to review saved submissions. Optional stage 3 compares reviewers. Neither stage reruns the solver, calls the original critic, edits a submission, reruns grading or changes `runs.csv`. See the [study plan](../../docs/research-plan.md), [rubric](rubric.md) and [report format](report.schema.json).

## Safe offline check

Run from the bench repository with its pinned Ruby and installed bundle.

```sh
ruby analysis/blind_review.rb --help
ruby test/blind_review_test.rb
ruby test/blind_review_cli_test.rb
```

These tests create local fixtures and simulated CLI processes on a temporary PATH. They never use your login, start Docker or run model inference.

## One-time subscription login

The two adapters run the official `codex` and `agy` executables on PATH. They do not call paid model APIs. Claude uses the Google subscription only when explicitly requested and available. No Anthropic account or binary is required. The login directories below are dedicated to review. Keep them private and outside the repository. No credential copying is required. Use the normal browser sign-in for the existing personal subscription, never an API key or a pay-as-you-go organization.

```sh
# Stage 2 uses only the dedicated Codex login.
review_home="$HOME/.local/share/rails-blind-review"
mkdir -p -m 700 "$review_home/codex/.codex"
HOME="$review_home/codex" CODEX_HOME="$review_home/codex/.codex" codex login

# Stage 3 only, if adding another model through Antigravity
mkdir -p -m 700 "$review_home/agy"
HOME="$review_home/agy" agy login
HOME="$review_home/agy" agy models
```

Leave these profiles free of custom instructions, tools, managed billing routes, hooks and plugins. Avoid enabling automatic credit purchases. Keep other clients from consuming the same subscription during a run where possible. The worker passes an allowlist of environment variables to each child. It never reads the credential text. Native CLIs may retain their own local state, including conversations, under the dedicated home.

## Stage 2 · Prepare the Codex review

Use the locked v1.0 archive. Choose and record a GPT model ID available to the ChatGPT login and the Codex CLI version. Model IDs may be rolling aliases. Rehearse on the separate technical submissions before reviewing the main archive. Preparation needs matching local Docker images and reads the original pre-edit sources using network-disabled task setup. The commands below are for a future authorized session. They assume the standard paths. Use the bench directory actually bound to that schedule.

```sh
# Isolated review rehearsal on already saved technical submissions
ruby analysis/blind_review.rb prepare --batch rehearsal-v2 --scope pilot \
  --schedule "$PILOT_DIR/schedule.json" --runs "$PILOT_DIR/runs" --bench "$BENCH_DIR" \
  --primary "$GPT_MODEL"

# After the rehearsal, use the original audited series
ruby analysis/blind_review.rb prepare --batch quality-v2 --scope main \
  --schedule work/schedule.json --runs work/matrix-runs --bench "$BENCH_DIR" \
  --primary "$GPT_MODEL"

ruby analysis/blind_review.rb status --batch quality-v2
```

Run only `primary` and `repeat` for v2.0. Preparation also reserves the nested `human` sample. Leave that queue pending until stage 3. Its pending entries do not block v2.0. The schedule must be bound to the series. A changed profile, stale audit, duplicate scored submission or patch hash mismatch stops preparation. A missing or unfinished submission, an empty patch, a detected masking risk, an unsupported diff or a packet above the 512,000-byte input budget stays in the denominator as a separate exclusion. The budget counts serialized case bytes with a small allowance for the case ID. Check the providers' actual context windows in calibration. No silent truncation. A failed test suite and a provisional browser score do not exclude an otherwise auditable patch.

**Keep everything under `work/blind-review/` private.** One batch contains a private index and rubric snapshot, randomly named packets, reports, provider receipts and independent decisions. Keep the index away from reviewers. Work on single packets and do not share the directory. The protocol digest binds the code, rubric and schema. Preserve the matching source revision to resume. A batch name cannot be reused.

## Sampling and masking

The main batch assigns one primary review to each of 360 cells. The seed-295 selection permutes sorted task IDs, modes and repetitions before consulting trial data. A fresh Codex session repeats 60 cases (three per task, ten per mode, twenty per repetition). Enabled Gemini and Claude controls receive exactly these same cells with distinct aliases. The human gets a subset of 24 (all 20 tasks represented, four per mode, eight per repetition). The rehearsal assigns each enabled lane to its six cases. No score-dependent replacements. Each reviewer has an unrelated random case ID and sees cases in alias order.

The only case fields are `case_id`, the solver-facing ticket, the complete submitted patch and `base_files`. For equal, bounded context, base files contain pre-edit text for changed tracked Rails source paths under app, lib, config, db and test, including the corresponding saas paths. Untouched dependencies, binary assets and new files have no base entry. No model gets a shell or the full repository. The reviewer can abstain when context is insufficient. This trade-off may hide cross-file defects. Obvious mode labels, harness files and some secret patterns block a packet. This is a heuristic. Inspect packets locally before authorizing disclosure, since code or text may still expose a workflow, personal information or sensitive data. Keep a record of suspected unmasking.

## Stage 3 · Compare saved reports with new readings

Reuse the primary and repeat reports from `quality-v2`. Keep a locked copy of the v2.0 results before adding human reports. The optional comparison can proceed with just the human sample. Earlier publications remain unchanged.

### Human sample

Give an independent reviewer the 24 reserved cases without other reports, scores, published case analyses or the private map. Record and disclose any prior exposure. `human-queue` prints pending packet paths for the operator. Give the reviewer only the chosen packet contents, rubric and schema. An empty list of findings is valid. Use `insufficient_context` and explain material limitations in `notes`.

```sh
ruby analysis/blind_review.rb human-queue --batch quality-v2
ruby analysis/blind_review.rb human-import --batch quality-v2 --file "$HUMAN_REPORT_JSON"
```

### Optional model comparison

Choose an available model when this stage begins. Record its exact ID as reported by `agy models`, CLI version and quota terms. Verify the selected model on a separate rehearsal before the comparison. The model list is fixed when preparing a batch. Prepare a separate batch from the same archive with the original GPT ID as metadata and the newly selected model.

```sh
# Optional Gemini example. Use the same schedule, runs and bench as quality-v2.
ruby analysis/blind_review.rb prepare --batch reliability-v3 --scope main \
  --schedule work/schedule.json --runs work/matrix-runs --bench "$BENCH_DIR" \
  --primary "$GPT_MODEL" --gemini "$GEMINI_MODEL"

ruby analysis/blind_review.rb quota --batch reliability-v3 --scope main --role gemini
```

Use `--claude "$CLAUDE_MODEL"` if including Claude through Antigravity. Both model flags are optional. Submit only the newly enabled `gemini` or `claude` queue from this batch. Leave the duplicate primary, repeat and human queues untouched. Never resubmit the Codex cases to populate a summary. If a model disappears, record the incomplete comparison. Give any replacement a separate batch and report.

**Joining results across batches.** After collecting masked readings, use the private indexes to pair the 60 controls by series, cell ID and patch SHA-256. Verify that ticket, base files and patch are identical after ignoring the different case aliases. Keep missing cases visible. The built-in summary computes agreement only within a single batch. Calculate cross-batch agreement separately from the paired original reports. An empty comparison in the second batch does not imply zero agreement.

## Quota and submission gates

The `quota` command checks native login and remaining quota without sending a packet. `review` also checks before each case, then requires the scope to match the batch. The first attempted run pins the CLI version per harness for this batch. The limit counts cases, including a multi-part Antigravity review as one case. These commands are examples for later use.

```sh
ruby analysis/blind_review.rb quota --batch rehearsal-v2 --scope pilot --role primary
# Only this form with --send submits review data. Always authorize the rehearsal separately.
ruby analysis/blind_review.rb review --batch rehearsal-v2 --scope pilot --role primary --limit 1 --send
```

Use `primary` and `repeat` in stage 2. Use only the chosen additional model roles in the optional stage 3 batch. Use `--scope main` only for a separately authorized main batch.

- [Codex CLI](https://learn.chatgpt.com/docs/app-server) starts a private stdio app-server for each case. It needs a personal ChatGPT login, an affirmative `ordinaryUsageAllowed`, remaining quota and an explicit no-credit snapshot. A funded or unknown balance blocks submission because [Codex can automatically consume existing credits](https://help.openai.com/en/articles/12642688-chatgpt-rate-card-for-plus-pro-and-business). An unavailable field can therefore block a valid subscription. No reset credits are redeemed. Turns are ephemeral, read-only, without approvals, with shell, web, plugins, apps and memories disabled. Unexpected tools or a model reroute invalidate the result.
- [Antigravity CLI](https://antigravity.google/docs/cli/headless/) verifies the model list and parses both five-hour and weekly remaining percentages for the selected family from `agy usage`. It explicitly sets [`useG1Credits` to false](https://antigravity.google/docs/cli/credits/), restricts workspace access and installs a deny hook in a fresh temporary workspace. Schema output is checked against the final text. Messages over 120,000 bytes are split at UTF-8 boundaries in one conversation. Intermediate turns must acknowledge each part. Report usage is cumulative.
- Both run in an empty temporary project with a 600-second review budget. Validate exact model selection, packet delivery, hook effectiveness, token counts and CLI isolation during the future rehearsal. No CLI estimate guarantees provider billing behavior. If the required account or quota evidence is unavailable, stop and investigate.

At 5% remaining or below, exit code 75 pauses the lane. Reissue the same command after reset. An explicit quota rejection retains a separate attempt marker and the case stays pending. A malformed report, interruption or ambiguous error after submission retains its start marker and stops that invocation. Later invocations skip these cases and completed ones. Do not resample failed judgments. A receipt records the CLI version, model, remaining percentages, elapsed time and returned usage when available. The other lanes can proceed separately.

## Adjudicate and unmask each stage separately

Inspect one numbered finding at a time. The operator records a verdict of `confirmed`, `risk`, `observation`, `false_positive` or `unresolved` with an independent evidence note. Include the baseline, expected behavior, reproduction and immutable evidence reference. Use the same cause slug for the same underlying issue within a task. A shared model opinion is insufficient proof. Every report and decision is write-once. A pending finding stays unresolved. The optional summary command creates a timestamped private JSON file joining cases to the scheduled cells.

```sh
ruby analysis/blind_review.rb decide --batch quality-v2 --case "$ALIAS" --finding 1 \
  --verdict confirmed --cause "$CAUSE" --file "$LOCAL_EVIDENCE_NOTE"
ruby analysis/blind_review.rb summary --batch quality-v2 --unblind
```

The private summary keeps each review lane distinct. Compare modes using the uniform primary lane. Use the others to assess measurement error. Category agreement compares presence of candidate defects on jointly reviewed cases, before adjudication. An undefined kappa stays null. Inspect individual mismatches as well. Each confirmed cause contributes one planned cross-check covering every cell of that task, including missing cells. This is a target list. Author, inspect and run each independent regression check separately in isolation. Record supporting results before publishing. Never pool post-hoc results with the benchmark reward.
