# Stage 1 v1.0 · High 02 · Addendum 01

**27 December 2026 UTC · Subscription quota interruption**

We adopted this amendment after 15 valid grades and before any further
collection. The [original protocol](protocol-v1.0.md) and its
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

## Recognition and recovery

The correction implements the existing confirmed-quota rule. It recognizes
explicit quota rejections in both word orders, including the CLI and critic
error prefixes. A generic 429, a capacity message or a partial usage
threshold alone cannot authorize a retry. At a deadline the runner checks
only diagnostics from that invocation, including the CLI's standalone HTTP
error and failed result fields. It still requires an explicit rejection
and an empty quota window. Text from the model and tools cannot supply that
evidence. Ambiguous cases still stop before grading.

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
time budgets, grading, analysis, seed 295 and 60/24 controls are unchanged.
Offline simulations exercise explicit and ambiguous diagnostics, both
windows, stop and resume, fresh retries, verifier-only recovery, rejection
of altered inputs and the two execution IDs. These tests cannot establish
future provider availability.
