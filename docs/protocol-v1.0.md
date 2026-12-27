# Which verification workflows help a Rails coding agent?

**Stage 1 · Protocol v1.0 · High 02**

The unit of assignment is one ticket, one verification mode and one repetition.
We will run **20 Fizzy tickets × 6 modes × 3 repetitions**. We will use all
360 scheduled cells from a fresh series. Registration will bind the design,
model, planned order and control sample.
The [machine-readable record](protocol-v1.0.json) describes the same design.
Its status stays `candidate` until the six-mode technical block and the
[validation checks](validation-high-02.md) pass. The preliminary registration
remains available at its original Git tag.

## Why register a fresh series?

The [previous series](protocol-v1.0-addendum-02.md) reached seven graded cells
and one interrupted attempt. We inspected that evidence, earlier pilots,
calibration and offline probes. Known limitations included a possible
migration rollback risk, Selenium timing failures, a UUID ordering failure
and a simulated timeout during quota exhaustion. This revision responds to observations made
after seeing preliminary work on the same tickets. The study is prospective
for the new runs, with prior exposure to the task set.

- A type report contained 11 diagnostics. Only six were visible in the
  conversation. A header or a record of sending the report overstated delivery.
- Removing a type directive could make ten diagnostics disappear. Counting
  source comments alone also missed the difference between a declared and
  effective checking level.
- A repeated warning and an unrelated warning from the same tool could
  distort apparent fix rates. Multiple authors could share a queue.
  Earlier Batch and Hooks differed in when and how much they checked.
- A critic prompt containing an implementation diff could be altered in
  transport, including text containing a Unicode private-use character.
  A local, verified copy lets the critic inspect the entire implementation.
- Some child sessions lacked reasoning counters despite a numeric parent
  value. We retain known amounts and report partial coverage.

All preliminary attempts remain in their original archive. Neither their
scores nor the pilot enter the new sample. The historical exception for
attempt eight does not apply. The tag `protocol-v1.0` and its addenda retain
their original meaning. The new registration uses `protocol-v1.0-high-02`.

## Assignment and execution

We keep the [20 Stage 2 tasks](../modes/strata.yml), the pinned Fizzy tree,
visible suite, hidden checks and grading rules. Seed 295 initializes one
Ruby random generator. In each repetition we shuffle the tickets, then
shuffle the six modes within each ticket. This limits systematic differences
in execution dates. Each ticket contributes three observations per mode.
We run one cell at a time and keep the order on resume.

All model calls use **`gemini-helium-high`** through **Antigravity CLI 1.6.4**
on Linux ARM64 and the pinned Lemans adapter. We selected High, the
[documented default thinking level for Helium](https://antigravity.google/docs/models/#gemini-helium),
to compare verification modes at one fixed setting. This study does not
estimate an effort effect. The [manifest](../versions.yml) pins both archive
digests and the executable digest. We check the installed version and binary
around use and verify the response model across the solver, reviewer, resumed
conversation and recorded children. A stable identifier cannot verify
unchanged model weights at the provider.

Each attempt starts in a fresh environment. Setup, grading and audit have
no model access. The agent phase uses a host allowlist, a dedicated user,
subscription credentials and `useG1Credits: false`. API-key fallback is
disabled. The subscription's five-hour and weekly windows must both have
positive capacity before a fresh attempt. A zero reading waits for the
latest exhausted window plus a minute, followed by a new check of both.
Unknown readings stop the series. Local settings cannot certify provider billing.

### Shared deadline

The harness starts a monotonic **5,400-second deadline** at solver start.
It covers all conversations and child work, voluntary commands, early hooks,
submission checks, preparation of the review workspace, review and revision.
There is no phase allocation, reserve or budget hint in a prompt. No later
invocation receives a new allowance within an attempt. A phase with no time
left is recorded as skipped or interrupted. Collection, cleanup and external
grading may finish after the deadline. A timed-out check supplies no clean
measurement. The external verifier and retrospective audit have no feedback
path to the agent.

## The six modes

| Mode | Materials and intervention | Observable use |
|---|---|---|
| 1 · Baseline | Original solver instructions and visible tests | No added guidance, check package or automatic return |
| 2 · Skills | Baseline plus two fixed Rails guides for the ticket stratum | Installation and supported file reads recorded separately |
| 3 · Sorbet | Gradual typing, fresh Rails definitions, voluntary `bin/verify` and a full submission check | Source sigils, effective coverage, signatures, diagnostic delivery and resubmission |
| 4 · Batch | Four tools at submission, then available during a revision | First full report follows solver completion |
| 5 · Hooks | Early synchronous checks plus the same submission and revision rules as Batch | Trigger, choice of tools, author, wait and delivery |
| 6 · Critic | Baseline solver followed by one independent review of the project | Verified read-only copy, separate conversation, verdict and possible return |

We preserve the [original Baseline and Skills prompts](../modes/agents_md)
and all [eight guides](../modes/skills). Authors selected the two guides per
stratum using Rails 8 documentation and Fizzy conventions. The guides were
frozen on 17 December 2026. They were drafted without the hidden tests or
reference patches. This measures curated, category-specific assistance.
The harness does not require a read. A successful file request and a matching
response with observed line information in the same conversation support a
read. Installation, partial reads and uncertain exposure remain distinct.

### Submission cycle for modes 3–5

The first submission is the successful end of the solver's first invocation.
Intermediate messages do not trigger a submission. We store the first patch
before running the full check. A report with findings above the task baseline
can cause **one automatic return** when time remains. We send the complete
report in one user input to the original native conversation. We verify
the saved prefix, conversation ID and full new input, including its tail.
A failed transfer is a technical error. We do not spend a second return.

The agent decides which issues warrant changes. It can edit and run available
commands any number of times within the deadline. A clean report goes straight
to grading. After a return, check the final code without another resumption.
We save both endpoint patches and associate them with their reports. An
unchanged, complete first measurement may stand for both endpoints when
there was no intervening work. Errors, unavailable time and changes during a
check remain visible. A later offline measurement cannot establish earlier
delivery.

### Sorbet scope

The minimum effective level is `typed: true` for each new or changed
application Ruby file under `app/` and `lib/`, including untracked files
and the corresponding active SaaS directories. Apply it to the entire file.
Preserve higher original or submitted levels. Track deletions and exact
content renames separately. Tests are optional, generated schemas are
excluded and migrations inform the database and DSL. We report changed,
applicable, excluded and measured file counts and exclusion reasons.
A task with no applicable files has no coverage estimate.

Use Sorbet 0.6.13724 with Prism, experimental RBS comments and external
typed overrides on a disposable copy. Measure effective strictness from
the file table. Compare the prepared ticket under the corresponding levels,
subtracting a multiset of existing findings by rule, file, message and
source-line evidence. The runtime removes the five inherited file exclusions
for `app/models/search/record.rb`, `app/models/passkey/authenticator.rb`,
`app/models/webhook/delivery.rb`, `lib/action_pack/passkey.rb` and
`config/ci.rb`. Existing parser and constant diagnostics stay in the
task baseline. CI configuration is outside the application floor.

Generate fresh DSL definitions using Tapioca and an isolated test database
on each check. Local path gems point into the copy.
Resolve changes to the ticket's dependency list with `bundle lock --local`
in scratch space. Freeze that private lock for the commands that follow.
Leave both the shared lock and the application files untouched. Retain user RBI, generation hashes, effective
levels, source annotations, signature counts, untyped usage when available,
`T.unsafe` and suppression indicators. A failed generation, missing file-table
entry, stale definitions or lost coverage cannot establish a clean result.
The signature counts describe syntax and do not establish its correctness.

For each submission, sum `untyped_usages` over the applicable files from
Sorbet's file table with `--track-untyped=everywhere`. [Sorbet omits the
counter at zero](https://sorbet.org/docs/metrics#per-file-usages-of-untyped).
Accept an omitted counter as zero only for a matched row checked at an
effective level of `true` or higher. Require a stable snapshot, a completed
scan, fresh definitions and complete coverage. Leave both the CSV header
and column order fixed. A missing row, an invalid count or an empty scope
leaves the corresponding total blank.

### Shared package and early hooks

Batch and Hooks share Database Consistency, ArchSpec, behavioral RuboCop
Rails and Brakeman, with the same rules and task baselines. Before submission
the harness withholds the full package. Ordinary project commands, including
native linters, remain available. The full `bin/verify` opens for voluntary
checks during revision. Both modes protect installed configuration. A blocked
attempt and a confirmed file change are distinct observations.

Only Hooks schedules early checks. We compare project contents around tool
calls and reconcile later changes before subsequent invocations and handoff.
We include new, deleted, renamed and untracked files. The selection rules
combine across paths in one change.

| Observed change | Early checks |
|---|---|
| Applicable Ruby, including test, migration, service, configuration and SaaS files | RuboCop with project exclusions. Generated schema files are outside the lint scope. |
| Application code, configuration, dependencies or uncertain impact | ArchSpec, Brakeman and Database Consistency, plus lint where applicable |
| Isolated ERB | Brakeman |
| Only known documentation, image or CSS files | No early checker |

The CLI hook timeout is 60 seconds. The checker group shares a 48-second
limit inside that window. A timed-out or skipped checker leaves explicit
evidence. When the observed schema is unprepared, defer the database check
until it is ready, even if no new model edit occurs. A hook never migrates
the working database. The submission check remains a full, separate
measurement.

Retain the full project version and patch snapshot for every report. Check
each tool's inputs twice, at completion and at dispatch. Project scans
require the same tree and database state. File-scoped RuboCop checks bind
the actual Ruby targets, behavioral rules, bundle and lockfile, baseline,
project configuration and relevant Rails schema inputs. A documentation
edit alone leaves this scope intact. In a mixed report, withhold only
invalidated portions and retain the original item numbers. An uncertain
result cannot establish a clean check. Keep the full submission scan
independent of early delivery.

Each fresh container has its own queue keyed by conversation and tool call.
Send a current result to the author on the next invocation. If an
unambiguous terminal child event is available before delivery, route the
still-current report to its parent once. The pinned integration treats
[the CLI's `Stop` event](https://antigravity.google/docs/hooks/) as a turn boundary. An idle turn or silence cannot establish that a
child ended. Without a verified terminal signal the parent fallback is
unavailable. Preserve stale reports, conflicting authors, unmatched changes,
blocked attempts and undelivered reports at handoff as distinct events.
The [CLI subagent lifecycle](https://antigravity.google/docs/subagents/?tab=cli)
allows idle children to resume. With CLI 1.6.4 the parent route has only
simulation coverage. The harness adds no model turn to obtain a receipt.

For technical acceptance, match each applicable early plan by diagnostic ID
and tool to a start and completion on its inputs before the first handoff.
A deferred database check becomes applicable once readiness is observed.
A clean measured run can pass execution without exercising delivery.
Each warning needs an evidenced dispatch or a recorded reason for withholding
it, including changed inputs, uncertain authorship or no further invocation.
Require the intended recipient's native receipt for every dispatched item.
Report `PASS`, `FAIL` and `NOT EXERCISED` separately for execution and
delivery. Empty selections and revision-only runs cannot establish early
execution. These acceptance checks leave grades unchanged.

### Diagnostic delivery

Assign a unique number within each check and retain tool, rule, location or
object, and description. Paginate long displays without discarding trailing
diagnostics. One automatic return contains every page. For each item compare
the entire numbered line in native completed tool output (`GENERIC`) or an
injected `SYSTEM_MESSAGE`, including recorded children. A hook receipt
must match its intended recipient. For automatic returns use the restored
solver's new `USER_INPUT` and verify the whole text against the sent payload.
Titles, model replies and old user messages do not suffice.

Count each report item once per recipient, keeping reports from different
invocations separate. Retain timestamps, uncertain timing and the presence
of a later model turn in the receiving conversation. Missing proof of
delivery does not establish that a model ignored a message. A partial transmission stays partial. Never ask the
model for an extra acknowledgment.

### Critic

The solver begins with the Baseline instructions. An empty patch or an
exhausted deadline skips review. Otherwise a separate offline setup
recreates the ticket and applies the initial patch. Verify the base, patch
bytes by SHA-256 and the actual project tree including paths, content,
executable bits and symlink targets. A mismatch prevents a reviewer call.
The copy has one local base commit and a staged diff including additions.
The reviewer receives the task and review instructions, with access to
`git diff --cached --binary`. The implementation travels as files.

A fresh conversation can read and search the project, inspect dependencies,
run diagnostics and use visible tests. Sources, tests, configuration, Git
metadata and dependencies are protected. The reviewer has separate writable
temporary paths, logs and test database. It has no solver transcript, shared
workspace, upstream history, reference solution, hidden tests or other runs.
We compare both project trees again before any revision.

Only an unambiguous standalone `APPROVED` ends the review with approval.
Whitespace, a final period and simple Markdown emphasis, heading or code
formatting are permitted. Any other nonblank final answer from a successful
review is free-form feedback. This includes `NOT APPROVED` and approval
followed by objections. No schema, field names or order are required.
A human can later assess the substance. An empty answer or a broken
transport is a technical failure. Quota and timeouts follow the rules below.
Verify the original final response verbatim. If time remains, send the
entire feedback with a short revision instruction to the original
conversation once and verify the exact handoff. The solver
decides which changes to make. There is no second review. Record commands,
observed file reads inside and outside the diff, timing and verdict. A
separate context can still share model errors with the original solver.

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
| Technical critic failure | Keep the trial ungraded. |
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
   Grade the available work, including a draft if the deadline prevented
   or interrupted review or left no time to revise. Preserve partial evidence,
   the skipped phase and any completed verdict. An incomplete review cannot
   count as approval. A technical review failure remains ungraded.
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

### Secondary comparison and audit

Estimate **Hooks minus Batch** over their same 120 scheduled cells. For each
ticket subtract Batch's success rate over three repetitions from the Hooks
rate, then average those 20 differences. Report percentage points, the same
two paired bootstrap intervals and worst-case missing-grade bounds. This
estimate lies outside the five primary hypothesis tests. It measures the
additional early feedback workflow including its time overhead.

Independently run the four common checkers on each graded final patch in
a clean environment. Also run Sorbet for mode 3. For account rollout use
the three original hidden results on migration, rollback and reapplication,
leaving them unmeasured after a visible failure. Keep a distinct critic
draft's private grade for the draft-versus-final comparison. Reuse the
primary grade for an identical reviewed patch. A grade change does not
validate a review objection.

### Submission measurements

For modes 3–5 compare the first and final submissions, including unchanged
solutions and clean initial checks. Verify snapshot digests. Reproduce
the full relevant package at these endpoints and retain the first visible
test result. Never grade these intermediate submissions with hidden tests.
Reuse complete evidence only within the same trial for identical code,
scope, checker configuration, type inputs and database context. Early hooks
and voluntary reruns describe the process. Their frequency does not weight a
solution more heavily.

- For Sorbet, and for each of the four tools in Batch and Hooks, retain
  the warning count above baseline at each endpoint. Report clean fractions
  over the measured states with their denominators. Report a combined
  clean fraction when all four tools have measured states.
- For comparable pairs report transitions in both directions. Show missing
  measurements and reasons, including incomplete execution, inconsistent
  replay, missing applicable code, reduced coverage and suppression risk.
  Keep suppression indicators separate from diagnostic counts. Equal counts
  can conceal different findings. We do not estimate a fraction of unique
  defects fixed from repeated displays.
- Track availability, expected selection, starts, completion, deferrals,
  failures, scope, diagnostics, intended and observed recipients, and
  later model turns per item. Lack of a triggering edit and a failed
  trigger have different meanings. Report observed native commands separately.
- Compare `first.patch` and `final.patch` once per solution after verified
  delivery of the complete first automatic report and a subsequent turn
  by the original solver. Validate both hashes. Report `changed`,
  `no_final_difference`, `unknown` for missing or conflicting evidence,
  or `not_applicable` where the return or opportunity did not occur.
  Equal patches can conceal intermediate work. A difference cannot identify
  which warning prompted an edit. Never attribute a single change to all
  items or infer a response from a later hook on another file.
- Changes to protected files affect the secondary policy-adjusted score.
  A rejected write alone does not. Test weakening, mocks, skips and
  suppression indicators are review flags. The first valid benchmark
  score remains primary in all cases.

### Database evidence

The common final audit runs after migration. When Database Consistency
disagrees with an observed Batch or Hooks submission, retain that measurement
and attempt a fixed test-schema preparation for the same snapshot only with
recorded ready database evidence. Compare schema and migration state. Keep
the live observation, migrated result, replay and match status. A missing
match leaves that endpoint unknown. Recorded agent commands are never
executed to reproduce a schema.

### Time, usage and interpretation

Retain solver, review setup, review, revision, full check and external grading
times separately. Use the union of timed synchronous hook intervals for
elapsed hook waiting and report aggregate tool duration separately. Time
spent in a voluntary check can overlap a solver phase. Wall time does not
indicate model activity. Record quota waits and attempts separately.
For tickets with times available in both modes and a positive Baseline
median, compute the ratio of the two ticket medians. Report the median
ratio and its whole-ticket interval.

Report steps, input, output, cached and thinking tokens, including the
critic and child conversations. Count each cumulative root once, preserving
known reasoning subtotals and missing-session counts. Leave incomplete
thinking totals and unavailable prices blank. Report costs per confirmed
solution where defined and account for interrupted attempts separately.
A verifier-only retry has no new model usage. Keep every allocated trial in
the primary comparison even when exposure, diagnostic outcomes or costs
are unavailable.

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

Use the [replication instructions](../README.md#quick-start) and the
[validation record](validation-high-02.md). After the live pilot, the annotated local tag
`protocol-v1.0-high-02` will carry the SHA-256 of the complete checksum list
for this revision. Verify the historical lists at their own tags. A local
tag supplies an integrity check. It supplies no independent timestamp.

The [registration check](../repro/registration.rb) reconstructs the design
in a temporary directory, uses the registered inputs to predict the bound
schedule bytes and recomputes the original 60/24 selection. No main
schedule is required at registration. The user's first invocation creates
`work/high-02/schedule.json`. Keep the earlier `work/schedule.json` and
its results separate. For the historical storage supplement, substitute
`work/high-02/` for its old work directory. Leave the selection rules intact.
