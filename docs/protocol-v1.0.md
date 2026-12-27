# Which verification tools help a Rails coding agent?

**Experiment protocol v1.0 · Stage 1**

Which checks help an agent solve more Rails tickets? We will give one agent
20 tickets under six verification workflows. We will measure how often it
solves each ticket, which checks it uses and how much time and how many
tokens it spends per confirmed solution.

We revised and froze **v1.0 on 27 December 2026 UTC, before any of the
360 main trials began**. The [manifest](protocol-v1.0.json) records the exact
time, source revision and series identifier. The [research plan](research-plan.md)
and [operating instructions](../README.md#main-study) accompany this protocol.

### Pre-trial revision record

The first freeze was on 22 December 2026 at 23:51:56 UTC. The original
protocol is preserved at Git commit `b04d33b17c5bcc27658e6a6ddbebed23af825a4d`
and the original storage supplement at `17197c07895ecf71222d3d06d5124ff89d3ff80a`.
The local backup tags are `protocol-v1.0-original` and
`protocol-v1.0-before-revision`, respectively.

Before this revision we had seen technical pilots and calibration data,
including a possible migration rollback risk, browser timing failures and a
storage cursor failure. We had seen no main patch, grade or mode comparison.
We exclude every pilot and calibration result from the main estimates.

We removed the second browser grade and agreement requirement to follow the
[upstream grading procedure](https://github.com/rails/ai-evals/blob/5d79e25c7493e3518949c0dfbdd8f9d0ff8dca3f/methodology.md#grading)
more closely. Requiring another pass could withhold a valid success after a
timing failure. We also removed duplicate audit work described below.
At that revision the task order, prompts, tool assignments, model, budgets,
grader, images, statistical comparisons and control sample stayed fixed. The changed harness
has its own series identifier. All earlier evidence keeps its original identity.

Later on 24 December, still at **0 of 360**, a simulated CLI stall showed
that a request blocked by quota could reach the deadline without a final
error and leave a partial patch eligible for grading. We added the timeout
rule below before collecting data. The simulation establishes a failure
path in the runner. It cannot tell us how often the service stalls.
The previous registration at `45dfa9c7bd3af950133122fd52eb3cd546196502`
is preserved under `protocol-v1.0-before-timeout`, together with its original
checksums. The trial order, budgets, grading criteria and statistical
comparisons remain unchanged.

### Model selection before the first trial

On 24 December 2026, before any main trial, we replaced Extra High with
**Gemini Helium High**. The preceding registration at
`dd3cf11d9ed5557ee3711112f12ad55630b6cdcb` is preserved under
`protocol-v1.0-before-high`. It includes the earlier correction to the
replication checksum. The initial published registration is available
under `protocol-v1.0-original`.

We selected Gemini Helium with High reasoning effort, the default thinking
level for this model according to [Google's official Antigravity
documentation](https://antigravity.google/docs/models/#gemini-helium).
We chose that level to keep the study feasible within subscription quotas
and to limit the expected time and token overhead of Extra High. We hold
effort constant across conditions. We make no estimate of savings or of
how changing reasoning effort would affect the results.

A Low pilot had also exposed a database alert that depended on how Rails
prepared the test database. We specified the [replay rule](#database-dependent-batch-alerts)
before collecting any main data. Both changes are part of a new series
identity. We kept the trial order, tasks, tool assignments, prompts,
budgets, grader, statistical comparisons and control sample unchanged.
Earlier pilots retain their original model, measurements and identifiers.

During this validation, two offline audits of the same archived mode 6
draft from the Low pilot returned different grades (0.70 and 0.00). The
visible suite failed on the second observation. The draft audit retained
the exit status but did not identify the failing test. We cannot attribute
the discrepancy to a specific cause. The submitted patch kept its original
grade of 1.00. We exclude both draft observations from the main results.
This illustrates why a change in grade alone cannot establish the effect
of a critic's suggestion.

### Pre-trial correction to warning attribution

On 27 December 2026, at **0 of 360**, we revised the secondary audit after
reviewing the six-mode High pilot. In Hooks, RuboCop reported a missing
`inverse_of`. The next edit added it. An unrelated unused variable in a
test file kept RuboCop from passing, so the previous audit labelled the
original warning `unresolved`. The same rule applied to Batch and Sorbet.
We now [track each warning separately](#individual-warnings).

The preceding High registration at
`a0a920d7e8a9d65f7dfa9da62d359dee0a753985` is preserved under
`protocol-v1.0-before-finding-fix`. The offline audit code changes the
series identifier. The solver, prompts, tools, grading, budgets, order,
control sample and primary analysis stay fixed. We checked the revision
on a copy of the archived pilot and on synthetic cases. The original
pilot retains its registration and remains outside the study sample.

## What counts as a solution?

The primary measure is the **number of solved trials divided by 60 scheduled
trials per mode**. A trial counts as solved when its first valid grade is
positive. Throughout this record, a confirmed solution means a scored
submission with a positive reward. It requires no second pass.
Full credit (`1.00`) is a separate outcome. Three additional solutions
change a mode's rate by five percentage points.

A missing grade stays in the denominator and contributes no
confirmed success. Its numerical score stays blank. For each mode we will also
report graded and missing counts, the success rate among graded trials, full
credit and the mean score. To give each observed ticket equal weight, we first
average its available scores across repetitions, then average the ticket means.

## What changes between trials?

Each trial pairs one Rails Foundation Stage 2 ticket from Basecamp Fizzy with
one mode and one repetition. All six modes use **`gemini-helium-high`** through
Antigravity CLI 1.6.1. We pass the exact model ID to the solver, the
internal critic and any revision. We verify it in every recorded response.
The [version manifest](../versions.yml) pins the application, benchmark and tools.
The runner uses subscription access with paid credit fallback disabled. Before
each new solver attempt it checks both the five-hour and weekly quota windows.

| Mode | What the agent receives |
| --- | --- |
| 1 · Baseline | Minimal instructions and the visible Rails test suite. |
| 2 · Skills | Baseline plus two fixed Rails 8 guides for the ticket's category. |
| 3 · Sorbet | Baseline plus generated type definitions and a command to run Sorbet. |
| 4 · Batch | Baseline plus a command that runs Database Consistency, ArchSpec, selected RuboCop Rails checks and Brakeman. |
| 5 · Hooks | Baseline plus guards on protected files and automatic feedback on selected edits. |
| 6 · Critic | Baseline plus a fresh session that reviews the ticket and proposed patch without tools. The agent can revise once. |

We repeat each ticket in each mode three times, giving **20 × 6 × 3 = 360**
scheduled trials. Within each repetition we shuffle the tickets, then shuffle
the six modes within each ticket. Seed **295** fixes the order. Each trial
starts in a fresh environment. We compare trials by assigned mode even when
the agent ignores an available tool.

The agent has **90 minutes**. In mode 6 the first pass has at most 75 minutes.
Review and revision share the remaining time. Empty patches skip review.
We retain the initial patch for audit and use the final submission for the
primary comparison.

## How do we handle grading and interruptions?

Calibration requires zero credit on all 20 empty patches and full credit on
all 20 reference patches, with all 179 hidden checks passing on the references.
The verifier applies each submitted patch in a fresh offline environment.
Visible tests run first. A visible test failure ends grading with zero credit.
After a visible pass, grading requires the complete set of hidden checks.
The first valid grade of the submitted patch is final for all 20 tickets.
This includes zero and partial credit. We never retry a valid grade to
improve it. A technical failure before a valid grade can trigger a retry.

| Event | Treatment |
| --- | --- |
| Ordinary agent timeout with a valid grade | Keep the grade for the submitted work. |
| Confirmed quota exhaustion during a trial | Preserve the interruption, artifacts and available usage. Recheck both quota windows and retry the same trial from scratch when capacity returns. |
| Verifier error | Regrade the same archived patch in a fresh environment. |
| Critic failure | Keep the trial ungraded. |
| Unknown quota, ambiguous interruption, duplicate result or changed inputs | Stop and preserve the evidence for investigation. |

The limit is three retries per scheduled trial across restarts. Each attempt
has its own record. Retries never add observations to the denominator.

### Quota at a deadline

We decide whether a timed-out attempt may proceed **before grading**, without
using the patch quality or any test result. A final CLI error explicitly
rejecting the request for exhausted quota already triggers the interruption
rule above. For each solver, critic or revision timeout, we also check both
subscription windows once and inspect the current CLI invocation. We apply
the following rules in order.

1. **Confirmed interruption.** An explicit quota rejection in a CLI diagnostic
   and at least one empty window together qualify. Save the attempt without
   grading. After both windows recover, restart the same ticket, mode and
   repetition in a fresh environment with a new 90-minute budget. This
   includes the whole mode 6 workflow if the critic or revision was interrupted.
2. **Ordinary timeout.** Both windows still have capacity, neither reset time
   from the preflight has passed, and the session records an agent timeout
   without any quota or throttling signal. Apply the existing phase rules.
   A solver handoff can proceed to the critic. A critic timeout remains a
   review failure. A submitted patch can earn any valid grade, including zero.
3. **Ambiguous interruption.** Otherwise preserve the evidence and stop before
   grading or retrying. This includes an empty window alone, missing or stale
   readings, a generic throttle and conflicting evidence. A reset can conceal
   earlier exhaustion. A zero balance can also follow a successful final request.
   Resuming the schedule alone cannot clear an unresolved attempt.

The runner recognizes explicit exhaustion in CLI error, warning or retry
events and standalone diagnostic lines. Text inside prompts, assistant
messages and tool results cannot authorize a retry. The private record
`timeout_quota.json` contains each affected phase, its preflight windows,
the time and result of the new check, the signal category and the decision.
We retain the available session, logs, patch and usage with the attempt.
If evidence cannot resolve an interruption, document any adjudication
before proceeding, without consulting a grade. The checks do not extend
the shared budget of a running attempt.

### Browser grading

**Four tickets use Selenium.** We grade each submission once under the
same rule as all other tickets. The existing wait for the drop destination
on `ft-card-drop-settled-landing` remains in the verifier. A stalled render
that produces the timeout marker is a verifier error. Ordinary browser test
failures count under the normal scoring rules. A single observation cannot
distinguish a real regression from an intermittent test failure.

### Sensitivity analyses

1. Recompute the five comparisons without the four tickets marked
   `browser: true` in the [task list](../modes/strata.yml). Use the same
   paired design and calculations on 16 tickets, 48 trials per mode and 288
   in total. This uses only the primary CSV and requires no extra grading.
2. Apply the [storage cursor rule](protocol-v1.0-addendum-01.md) to the
   full sample. A narrowly defined, isolated UUID ordering failure can
   trigger one offline recheck of the submitted patch. The original zero
   remains in the primary analysis. All four browser tickets follow this
   same rule. Successful solutions never qualify for this recheck.

Report both analyses separately from the primary result. Neither changes the
primary statistical decisions or which solutions proceed to later research.

## How will we compare the modes?

For each of modes 2–6, we calculate the success rate across three repetitions
of each ticket and subtract the baseline rate for that ticket. We average the
20 paired differences with equal weight and report the result in
percentage points. The [analysis code](../bin/analyze) uses an exact two-sided
sign-flip test on paired ticket differences and adjusts the five p-values with
Holm's method.

We report two pointwise 95% intervals using 10,000 bootstrap draws with seed 295.
One resamples matched repetitions within each ticket. The other resamples whole
tickets. To bound the effect of missing grades, we assign all missing outcomes
in favor of one mode and then the other. A nonsignificant difference cannot
establish equivalence. The conclusions are limited to this application, task
set and agent. The provider may change the model behind a stable identifier.

### Behavior, audit and cost

We record guide reads supported by the transcript, verification calls and
timing, hook events and errors, delivery IDs, subsequent edits, test changes
and type coverage. We distinguish an available tool, an observed invocation
and delivery of a specific warning. Missing evidence leaves exposure unknown.
A warning that remains after delivery cannot establish the agent's intent.
We retain all assigned trials in the primary comparison.

The offline audit runs Database Consistency, ArchSpec, selected RuboCop Rails
checks and Brakeman on every graded final patch in a fresh environment.
We count new warnings relative to the ticket baseline. Mode 3 also regenerates
the type definitions and runs Sorbet. Warnings alone cannot establish defects.

- For account rollout, read the three migration and rollback results from
  the original hidden checks. If visible tests failed, record them as unrun.
- For each pre-fix snapshot, verify the patch digest and check the visible
  suite. Reproduce only the tools that issued alerts. Reuse measurements of
  identical content in the same trial and execution context. Evaluate delivery
  and the full set of reported findings separately for each event.
- In mode 6, grade a distinct initial patch separately. If its verified
  SHA-256 matches the submitted patch, use the primary grade for both and
  record that the code did not change. Critic objections require manual review.
- On resumption, reuse completed measurements only when the recorded
  evidence and environment still match. Preserve incomplete evidence and
  investigate mismatches. The audit never changes the primary reward.

We report agent time, steps, token counts (input, output, cached and thinking)
and effort per confirmed solution. Mode 6 includes critic and revision usage.
We account for interrupted attempts separately and leave unknown prices blank.
For each ticket with measured times in both modes and a positive baseline
median, we divide the mode's median time by the baseline median. We report
the median of those ratios.

### Individual warnings

For Sorbet, Batch and Hooks, the unit of observation is one finding in one
verification event. Repeated deliveries are separate observations. They
can refer to the same underlying problem. We record three fields in each
tool intervention in `audit.json`.

| Field | Question |
|---|---|
| `finding_cleared` | Did the reported finding disappear from the submission without evidence of suppression? |
| `checker_clean` | Did that tool report zero new findings above baseline in every applicable final scan? |
| `trial_solved` | Did the submission receive a positive first valid grade? |

Require confirmed delivery, a verified snapshot, reproduction of the reported
findings, measured visible tests and a scored submission. Compare each finding
within its checker by rule, path, message and evidence when available.
Ignore line numbers. Any matching key in an applicable final scan counts
as present, including a match at a different line. If several warnings share
an indistinguishable key, we cannot credit any of them while a match remains.
An unrelated finding leaves the tool unclean but cannot undo clearance.
The [two database observations](#database-dependent-batch-alerts) both apply
when a schema replay was required and matched.

For each mode, divide the count of cleared findings by the count with
known clearance. Report both counts. Leave the rate undefined if there
are no eligible findings. Report missing evidence (`unknown`) and possible
suppression (`silenced`) separately. Both have null clearance. A remaining
match has false clearance. The legacy label `did_nothing` only means the
key remains. These observations cannot establish intent, a causal effect
or a verified defect. Report tool cleanliness separately.

For a cleared finding, the combined label is `solved` when the final visible
suite passed and the trial earned positive credit. If a previously passing
visible suite failed, use `broke`. Other cleared findings on unsuccessful
trials are `unresolved`. The `beyond_green` subset contains only `solved`
findings whose draft already passed the visible suite. No intervention
label changes a trial's grade, the common scan totals or the primary
comparison.

### Database-dependent Batch alerts

The common final scan always uses the migrated test database. In mode 4,
an alert may have arisen after Rails loaded the test schema. A column
constraint can differ between these paths. We use the following rule for
attributing warnings to a specific verification event.

1. Check the snapshot digest and the original migration replay first.
   Consider a schema replay only if Database Consistency is the only
   checker with missing findings, the scans completed, the draft has a
   visible test result, the patch was stable during verification and
   delivery of the event was confirmed.
2. Require one native solver stream with a unique completed `bin/verify`
   call reporting that event ID. The immediately preceding tool must
   have successfully prepared the test schema or run a visible Rails
   test suite with a positive test count and no failures or errors.
   A test run supports a reconstruction. It cannot establish the exact
   state of the discarded database.
3. Apply the identical draft in a fresh offline environment. Run the
   fixed `bin/rails db:test:prepare` command and Database Consistency
   alone. Require an exact match of the reported new findings, including
   multiplicities. Never execute commands copied from the transcript.
4. On a match, check the final patch in the same schema context. Reuse
   one successful observation per distinct patch in that context. An
   alert still present in either final scan cannot count as resolved.
   Missing, contradictory or failed evidence leaves attribution unknown.

Record the migration observation, reason, supporting event and available
schema observations separately. Report the number of these reconstructions
and unresolved cases. They do not change any grade, the main denominator
or the count of new warnings from the uniform final scans.

## What evidence will we keep?

Before reporting v1.0, verify the model on every response, reconcile attempts,
audit submissions, regenerate the final export and run the analysis. Preserve
the schedule, patches, session records, events, grades and audit evidence in
a private archive with checksums. Record any deviation as a dated amendment
with its reason and the results already known at the time.

Later blind reviews reuse the saved patches and leave v1.0 grades unchanged.
The [selection code](../analysis/blind_review/batch.rb) uses seed 295 to choose
60 controls across all 20 tickets, ten per mode and twenty per repetition.
The nested 24 human cases cover every ticket, four per mode and eight per
repetition. Missing cases stay in the accounting. We never replace them
based on results.

## How to verify this record

The annotated Git tag `protocol-v1.0` identifies the revised protocol.
The [manifest](protocol-v1.0.json) records the benchmark source commit and
SHA-256 digests of the private inputs. The private source archive contains
the tree of that commit except the generated protocol JSON and checksum lists.
The [checksum list](protocol-v1.0.sha256)
covers every other tracked file at the tag, including the storage supplement.

Run this check from the repository root at the revision containing this document.

```sh
ruby repro/check.rb
shasum -a 256 -c docs/protocol-v1.0.sha256
```

This check works without access to private artifacts. Local Git history and
checksums let readers compare file contents. The freeze time is a local record.
