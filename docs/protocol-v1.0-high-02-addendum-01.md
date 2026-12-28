# Stage 1 v1.0 · High 02 · Addendum 01

**27–28 December 2026 UTC · Subscription quota interruptions and exploratory analysis**

We adopted the first recovery rule after 15 valid grades. The edition at commit
`5f88ac90b02862a4092bbb3a270adb5350697c7d` used diagnostic wording.
No main trials used that intermediate runner. We replaced the wording
test with a native diagnostic and a fresh quota probe before resuming.
The [previous edition](https://github.com/ablzh/rails-agent-verification-bench/blob/6360c400a8925c4a05f0f51393cb7fed6defc185/docs/protocol-v1.0-high-02-addendum-01.md)
also recorded the exploratory analysis below. After 36 further attempts
and 35 additional grades we amended the handling of a disabled five-hour
window. Both decisions precede their respective retries.

The [original protocol](protocol-v1.0.md) and its
[registration](protocol-v1.0.json) remain at `protocol-v1.0-high-02`,
commit `1a63658a11c7c74edd6ba245230c37edacddd9fa`. The
[execution record](protocol-v1.0-high-02-addendum-01.json) identifies the
three runner versions used or scheduled for collection, the unchanged
schedule and the evidence retained at both transitions.
The [checksum list](protocol-v1.0-high-02-addendum-01.sha256)
covers this checkout except the list itself. The earlier study's critic
recovery exception has no effect here.

## Cell 16 · 27 December 2026 UTC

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

## Cell 51 · 28 December 2026 UTC

The retry of cell 16 produced its first valid grade. By 01:36:50 UTC
the archive held 52 attempts and 50 graded cells. The first attempt at
`r1__ft-local-time-human-clock__mode4-batch` ended during the solver call,
before submission or grading. No later cell had started. The preflight
showed 52% remaining for five hours and 1% for the week. The CLI exited
with code 3 and recorded HTTP 429 and `RESOURCE_EXHAUSTED` together.
Its reported time to reset matched the weekly reset at 03:39:34 UTC to
within one second.

The post-error `agy usage` process exited successfully. The runner saved
`windows: null` and `decision: ambiguous`. It retained neither the raw
reading nor the cause of the failed validation. A **separate** usage
check started at 01:40:38 UTC showed `weekly 0%` with the same reset
and `5h disabled` with an empty reset. This format reproduced the
parser failure. The later reading cannot reconstruct the lost one.

We classify only the exact saved receipt for cell 51, attempt 001, as
a quota interruption. This is a documented exception to the previous
requirement for two numeric readings at failure. We used execution logs,
timing and quota evidence to make this decision without assessing the
interrupted solution. Preserve the original error, usage, session, patch,
quota record and receipt. The original attempt remains ungraded. The
`weekly_interruption` object in the execution record binds this exception
to the schedule and archive. The top-level historical receipt and
`graded_at_amendment` still describe cell 16.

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
3. A fresh post-call reading explicitly reports 0% for at least one
   window with a future reset. Both rows must be present exactly once.
   Ordinarily both need numeric balances and future resets. The only
   exception is an explicit `5h disabled` row with no reset alongside
   `weekly 0%` with a valid future reset.

In that pair, the weekly zero establishes exhaustion. The five-hour
balance remains unknown. This pair permits waiting only. A missing row,
a disabled weekly window, two disabled windows or a disabled five-hour
window with a positive weekly balance cannot authorize a retry or a start.

We never join fields across records or use an earlier invocation, prompt,
model output or tool result to authorize a retry. Error wording cannot
authorize a retry or veto the three conditions. Conflicting diagnostics,
an expired preflight, missing or stale measurements, or a failed call with
two positive balances stop the series without grading or automatic retry.
An ordinary timeout with two positive windows, no crossed reset and no
throttling signal retains the original grading rule.

The receipt covers `timeout_quota.json` for both errors and deadlines.
It records the phase, trigger, diagnostic classification, preflight,
probe times, validated windows when available, and decision. On a probe
failure `probe_error` records a bounded reason without raw output or
credentials. On resume
the runner checks the corresponding invocation log and saved evidence
at the measurement time. It cannot use the current balance to overturn
an ambiguous failure.

## Recovery

1. Keep all 50 grades and all 52 archived attempts in place. Count the
   first attempts at cells 16 and 51 as separate quota interruptions.
   Neither contributes a grade or an additional observation.
2. Apply the existing retry delay and check both subscription windows.
   While either is empty, wait until the latest exhausted window resets
   plus the existing grace period, then check again. Stop on missing or
   invalid data. When the five-hour window is disabled, use the weekly
   reset for waiting. Before starting a solver, require **two positive
   numeric balances** with future resets. Paid fallback remains disabled.
3. When eligible, allocate `attempt-002` for cell 51 with the same task, mode and
   repetition with action `quota` and a link to the previous trial.
   Start from scratch with a fresh environment, session and 90-minute
   budget. Reuse no work from the interrupted attempt. Count the retry
   toward the shared limit of three retries per cell across restarts.
4. Keep the first valid grade, including zero or partial credit. Continue
   in the original order. Preserve each attempt's usage and report
   interruptions separately. The denominator remains 360 scheduled cells.

## Identity and verification

The schedule retains its original bytes and series ID. All inputs other
than the recorded code changes must match. The normalized bench digest
includes runner code, so the record preserves the previous digest and
publishes the updated one. Both CSV exports retain the execution ID for
each corresponding result or attempt.

| Attempts | Execution ID in the JSON record |
| --- | --- |
| Cells 1–16, attempt 001 | `original_series` |
| Cell 16, attempt 002, and cells 17–51, attempt 001 | `weekly_interruption.prior_series` |
| Cell 51, attempt 002, and subsequent attempts | `continuation_series` |

The evidence digest is SHA-256 of a compact JSON object in schedule order.
The original digest covers attempts 001 through cell 16. The second digest
covers all 52 attempts through cell 51, including attempt 002 immediately
after cell 16's first attempt. Each maps paths relative to `matrix-runs/`
to file SHA-256 values, sorted by relative name within each attempt. It covers
`attempt.json`, `saved.json` and the original `trajectory.json` and
`verifier.log` files where present. The runner checks receipts against
results, patches and recorded artifacts. Later exports and audits are
separate. Raw data remain private.

The model `gemini-helium-high`, CLI, tasks, modes, prompts, images, isolation,
time budgets, grading, registered analyses, seed 295 and 60/24 controls are unchanged.
Offline simulations exercise unfamiliar error messages, conflicting codes, both
windows, stop and resume, fresh retries, verifier-only recovery, rejection
of altered inputs and the three execution IDs. These tests cannot establish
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
