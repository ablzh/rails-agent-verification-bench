# Stage 1 v1.0 · High 02 · Addendum 01

**27 December 2026 UTC · Subscription quota interruption and exploratory analysis**

We adopted and refined the recovery rule after 15 valid grades and before
any further collection. The first edition at commit
`5f88ac90b02862a4092bbb3a270adb5350697c7d` used diagnostic wording.
No main trials used that intermediate runner. This edition replaces the
wording test with the evidence rule below. The
[original protocol](protocol-v1.0.md) and its
[registration](protocol-v1.0.json) remain at `protocol-v1.0-high-02`,
commit `1a63658a11c7c74edd6ba245230c37edacddd9fa`. The
[execution record](protocol-v1.0-high-02-addendum-01.json) identifies the
two runner versions, the unchanged schedule and the evidence retained at
the transition. The [checksum list](protocol-v1.0-high-02-addendum-01.sha256)
covers this checkout except the list itself. The earlier study's critic
recovery exception has no effect here.

## Decision and information available

At 16:17:12 UTC the runner stopped on the first attempt at cell 16,
`r1__ft-active-storage-tracking__mode2-skills`. The other 344 cells had
no attempts. We inspected progress, input and artifact integrity, native
diagnostics and recorded usage. We used no grade values, comparisons of
modes or assessment of the interrupted patch to decide whether to retry.

Antigravity CLI 1.6.4 returned an HTTP 429 diagnostic with status
`RESOURCE_EXHAUSTED` and the explicit message “Individual quota reached.”
The final CLI result reported an error and the process exited with code 3.
The reported reset interval matched the five-hour reset recorded before
the attempt to within two seconds. This was an explicit rejection before
the deadline. There was no verifier result. The runner retained the patch,
session, logs and usage, including 64 model responses, without assigning a
score. Its matcher missed the word order and classified the interruption
as an unresolved `agent_error`.

There was **no post-error usage reading** for that attempt. We preserve
the original adjudication for that one receipt under the original schedule
and evidence digest. A later usage reading determines when the retry can
start. It cannot establish a historical balance.

## Evidence required for subsequent attempts

This rule supersedes text-based recognition for both failed CLI calls and
deadlines. After a solver, critic or revision call fails or times out, the
runner requests a fresh `agy usage` reading before any grade or further
phase, regardless of the error message. Successful calls and verifier-only
retries do not trigger this probe.

An automatic quota retry requires **all three** conditions.

1. The current invocation has a native HTTP diagnostic with `code_kind`
   equal to `http` and numeric `error_code` equal to `429`.
2. That same record has `status` equal to `RESOURCE_EXHAUSTED`.
3. The post-call reading contains trustworthy remaining percentages and
   future reset times for both `5h` and `weekly`. At least one is at 0%.

We never join fields across records or use an earlier invocation, prompt,
model output or tool result to authorize a retry. Error wording cannot
authorize a retry or veto the three conditions. Conflicting diagnostics,
an expired preflight, missing or stale measurements, or a failed call with
two positive balances stop the series without grading or automatic retry.
An ordinary timeout with two positive windows, no crossed reset and no
throttling signal retains the original grading rule.

The receipt covers `timeout_quota.json` for both errors and deadlines.
It records the phase, trigger, diagnostic classification, preflight,
probe times, returned windows when available, and decision. On resume
the runner checks the corresponding invocation log and saved evidence
at the measurement time. It cannot use the current balance to overturn
an ambiguous failure.

## Recovery

1. Keep all 15 first grades and all 16 original attempts in place. Preserve
   the original error and usage for cell 16, attempt 001. Count it as a quota
   interruption. No grade or additional observation is created.
2. Apply the existing retry delay and check both subscription windows.
   While either is empty, wait until the latest exhausted window resets
   plus the existing grace period, then check again. Stop on missing or
   invalid data. Paid fallback remains disabled.
3. When eligible, allocate `attempt-002` for the same task, mode and
   repetition with action `quota` and a link to the previous trial.
   Start from scratch with a fresh environment, session and 90-minute
   budget. Reuse no work from the interrupted attempt. Count the retry
   toward the shared limit of three retries per cell across restarts.
4. Keep the first valid grade, including zero or partial credit. Continue
   in the original order. Preserve each attempt's usage and report
   interruptions separately. The denominator remains 360 scheduled cells.

## Identity and verification

The schedule retains its original bytes and series ID. Only the exact
registered execution transition is accepted. All inputs other than the
recorded code changes must match. The original schedule and every original
attempt 001 through cell 16 retain the original ID. Subsequent attempts
carry the continuation ID. Both CSV exports retain the execution ID for
each corresponding result or attempt.

The evidence digest is SHA-256 of a compact JSON object in schedule order.
For each of the first 16 cells it maps paths relative to `matrix-runs/` to
file SHA-256 values, sorted by relative name within `attempt-001`. It covers
`attempt.json`, `saved.json` and the original `trajectory.json` and
`verifier.log` files where present. The runner checks receipts against
results, patches and recorded artifacts. Later exports and audits are
separate. Raw data remain private.

The model `gemini-helium-high`, CLI, tasks, modes, prompts, images, isolation,
time budgets, grading, registered analyses, seed 295 and 60/24 controls are unchanged.
Offline simulations exercise unfamiliar error messages, conflicting codes, both
windows, stop and resume, fresh retries, verifier-only recovery, rejection
of altered inputs and the two execution IDs. These tests cannot establish
future provider availability.

## Exploratory share of required hidden checks passed

**27 December 2026 UTC · Decision after viewing the first 15 grades**

We added this descriptive measure after inspecting outcomes in the first
two complete six-mode blocks and three graded cells of the next block.
Cell 16 was still ungraded and the other 344 cells had no attempts. Two
solutions earned full credit and thirteen earned zero. Of the fourteen
solutions that reached the hidden suite, five passed six of seven required
checks on the same ticket and still earned zero. We wanted to distinguish
solutions that missed one required check from those that missed several.
This observation motivated the analysis only. The recovery decision above
was separate.

This is a **post hoc, exploratory analysis**. Apply the same rule to all
360 scheduled cells, including the first 15 grades. Keep the first valid
grade, `solved`, `reward`, full credit, the scheduled denominator, the five
primary comparisons and their Holm correction unchanged. The new measure
has no role in stopping, retrying, selecting submissions or declaring a
winner.

### Measurement

1. Use the primary trial in the main CSV and its saved verifier evidence.
   Count each cell at most once. Exclude pilots, calibration, ungraded
   attempts, intermediate patches and later sensitivity checks. No
   additional test execution or grading is needed.
2. Start with the frozen test names for the ticket. Exclude the optional
   names in its registered `points` map. The 20 tickets contain 165
   required and 14 optional hidden checks. Count a test once regardless
   of how many assertions it contains.
3. For a complete hidden suite, `required_checks_passed` is the number
   of required checks recorded as `pass` divided by the number of required
   checks for that ticket. Failures, errors and skips contribute no pass.
   An observed suite with zero required passes has a measured value of 0.
4. A visible failure retains its official zero. The hidden suite did not
   run, so leave the fraction blank. Show visible failures, ungraded cells
   and pending cells separately. Resolve missing or inconsistent evidence
   before reporting.

### Reporting

For each mode, average observed fractions within each ticket, then average
the ticket means with equal weight. The pooled progress summary applies
the same rule across all modes. Report the number of observed tickets and
cells alongside each mean.

Compare each mode 2–6 with Baseline and Hooks with Batch. Match on ticket
and repetition. Subtract the second fraction from the first only where
both are observed. Average the paired differences within each ticket, then
give each ticket with a pair equal weight. Report percentage points,
contributing tickets, matched pairs out of 60 and counts observed only on
each side or on neither. Leave the difference blank when no pairs match.

A mode can affect whether the visible suite passes. Each comparison may
therefore cover a different subset of submissions. The fraction describes
test results and cannot establish how much of a ticket was implemented
or how serious the remaining defects are. Treat checks on a ticket as
related observations. Report these results descriptively, without further
hypothesis tests, and disclose the initial inspection alongside them.

The [offline calculator](../analysis/required_checks.rb) reads the latest
saved export and prints to standard output. Use the reconciled final
export for publication. The [instructions](../README.md#exploratory-required-checks)
cover the aggregate report, paired comparisons and private per-cell CSV.
