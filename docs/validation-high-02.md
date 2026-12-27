# Stage 1 validation record · High 02

**Technical acceptance on 27 December 2026.** The fresh block completed
six of six trials on `fc66b02`. At registration, zero of 360 main cells
had started. The earlier pilot stopped after four saved trials on `9ff02cf`.
The export corrections in `60249f2` and `0f3d35b` changed the series identity.
The revised hooks, measurement rules, review and readiness checks followed.
The two pilots have separate schedules and archives.

The [protocol](protocol-v1.0.md) defines the measurements. The [runbook](../README.md#quick-start)
contains the exact shell commands. Offline tests use temporary designs and
disposable containers. Private calibration, pilot and test records live under `work/high-02/`.

## Acceptance evidence

| Stage | What we checked | How to reproduce or inspect |
|---|---|---|
| 1 · Isolation and CLI | Both Linux ARM64 images built without cache. CLI 1.6.4, archive SHA-512 and SHA-256, executable SHA-256, image identities and the package inventory were checked. A fresh generated design had 360 unique cells, no graded cells and the original order. Foreign identities and the preliminary retry exception were rejected. | [Build](../repro/build.rb), [source test](../test/repro_test.rb), [registration test](../test/registration_test.rb), [matrix tests](../test/matrix_test.rb) |
| 2 · Evidence | Six visible lines out of 11 confirmed six diagnostic receipts. Complete content confirmed all 11. Duplicate displays, incomplete tails, child-only reads, rounded timestamps, wrong recipients and existing history were tested. Installed materials for all 20 tickets matched Baseline and the frozen pairs. | [Delivery](../test/feedback_test.rb), [guides](../test/base_modes_test.rb), [sessions](../test/session_evidence_test.rb) |
| 3 · Submissions | Clean reports bypassed revision. Findings permitted one return to the original solver. A truncated input failed closed. Voluntary checks did not consume extra automatic returns. | [Simulated solver](../test/submission_test.rb), [Docker checks with a simulated CLI](../test/submission_runtime_test.rb) |
| 4 · Sorbet | Synthetic changes with 8 and 71 Ruby files distinguished source sigils from effective coverage. A typed call reported ten incorrect arguments even after removing the directive. The probes covered `false`, `ignore`, `strict`, nilability, missing methods, return types, migrations, DSL regeneration failure and replay with user RBI. | [Scope](../test/type_scope_test.rb), [Docker](../test/type_runtime_test.rb), [audit](../test/audit_test.rb) |
| 5 · Batch and Hooks | Controlled edits exercised shell writes, file selection, renames, conflicting authors, stale reports, delayed migrations, redirecting output, configuration protection and equal full reports. A simulated positive terminal event exercised fallback to the parent. | [Routing](../test/hook_routing_test.rb), [real checkers](../test/hook_runtime_test.rb), [mode installations](../test/runtime_test.rb) |
| 6 · Critic | A separate container matched a large binary diff and file tree with additions, deletions, renames, executable bits, symlinks and Unicode, including private-use text. Altered bytes and a wrong base failed before review. The reviewer could run Rails, visible tests and temporary scripts. Writes to protected paths failed. Virtual timing at 70 and 82 minutes left eight minutes. Standalone approval, free-form and mixed feedback, empty replies, transport interruptions and timeouts were simulated. | [Workspace](../test/review_workspace_test.rb), [critic responses and deadline](../test/critic_test.rb) |
| 7 · Recovery | The matrix simulation checked Ctrl+C and stop requests during work, quota waits and retry delays, lock contention, restart, quota exhaustion, ambiguity, persistent retry limits and same-patch verification. Five and six simulated child sessions exposed incomplete reasoning counts and a wrong model. | [Matrix](../test/matrix_test.rb), [quota](../test/timeout_quota_test.rb), [control](../test/control_test.rb), [dashboard](../test/dashboard_test.rb), [lifecycle](../test/lifecycle_test.rb) |
| 8 · Analysis | Five paired comparisons use Holm adjustment. Synthetic totals of 39 and 36 successes out of 60 produced +5 percentage points in the separate Hooks minus Batch estimate. Missing grades widened bounds. Repeated displays left endpoint measurements unchanged. Database replays required matching evidence. | [Contrasts](../test/contrasts_test.rb), [audit](../test/audit_test.rb), [pipeline](../test/pipeline_test.rb), [replay](../test/replay_test.rb) |
| 9 · Calibration | The 20 prepared tasks were neutral under the solver UID. Empty submissions scored zero on 20/20 tasks. The 20/20 references received full credit with 179/179 passing hidden checks. Thirteen browser controls across four tasks passed. A deliberately stalled render was classified as an ungraded verifier error. | [Neutrality](../test/neutrality_test.rb), [browser](../test/browser_test.rb), [calibration](../bin/calibrate), [readiness](../bin/readiness) |
| 10 · Live block | Six of six isolated trials completed. Native sessions, audits, repeated exports, analysis and readiness passed. The earlier four records were never rebound. | [Native sessions](../analysis/verify_sessions.rb), [offline audit](../bin/audit), [pilot procedure](../README.md#technical-pilot) |
| 11 · Registration | A disposable clone passed the registration checks and rejected an altered source. The final protocol binds the checked code, versions, trial order and source checksums. The original order and the 60 selected controls, including the nested 24, were reconstructed without creating a live schedule. | [Reconstruction](../repro/registration.rb), [tag verification](../repro/check.rb), [handoff](../README.md#run-stop-and-resume) |

## Six-mode technical block

The separate block on `fc66b02` used the normal terminal dashboard,
`ft-card-reactions`, `gemini-helium-high` and the pinned Linux ARM64
CLI 1.6.4. All six cells finished on their first attempt. Six independent
audits completed. All 378 recorded model responses used the intended model.
The six submissions passed all 42 ticket checks in aggregate. A single
ticket cannot estimate a difference between workflows. None of these cells
enters the main sample.

| Mode | Native responses | Elapsed seconds within the shared deadline | Evidence |
|---|---:|---:|---|
| Baseline | 45 | 269.6 | No skills, added checks, hook events or automatic return. |
| Skills | 52 | 332.7 | The native transcript shows the complete 22 lines of `rails-safe-migrations` and 20 lines of `rails-schema-and-queries`. |
| Sorbet | 69 | 384.6 | Three voluntary checks, 26 of 26 warning items received. One explicit type directive, seven of seven applicable files checked, five signatures, fresh RBI. The clean first report also served as the final report. |
| Batch | 66 | 402.9 | The first four-tool scan began 0.23 s after submission. Both warnings reached the solver in one return. The solver reran the package once. The final patch differed from the draft. |
| Hooks | 58 | 496.4 | 47 change batches, 44 reports and 87 tool executions. Five of five sent items were received by the solver before submission. The clean full report required no automatic return. |
| Critic | 88 | 535.1 | Review setup took 3.5 s, independent review 194.4 s and revision 71.6 s. The reviewer used 69 tool calls. Both trees remained intact. The 5,814-byte free-form response reached the original solver verbatim once. |

The early tools ran 21 ArchSpec, 30 RuboCop Rails, 33 Brakeman and three
Database Consistency checks. Nineteen plans deferred the database check.
Total synchronous waiting was 142.6 s, with a maximum report interval of
8.61 s. The native record confirms each dispatched warning. Three other
reports were withheld after input changes. One local lint observation
spanned changes that included route configuration. Two project scans were
followed by template changes. The same complete finding appeared in a
dispatched report before submission. This observation does not establish
that every withheld report had become incorrect. The guard deliberately
treats configuration changes conservatively.

The solution-level comparison observed one changed Batch solution after
two automatically returned items. The comparison was inapplicable for
Sorbet and Hooks because both first reports were clean. Controlled tests
cover unchanged endpoints, missing evidence, no subsequent turn, automatic
returns in all three modes and partial delivery. No live session spawned a
child. The archived Markdown case was reproduced offline with real checkers
and a simulated invocation. Standalone approval, transport failures and
deadline exhaustion have simulation coverage.

The two exports reproduced identical CSV checksums. Every scheduled row
had the same 186 columns. The pilot analysis and readiness checks completed.
The [registration](protocol-v1.0.json) records the block's source revision
separately from the final documentation and source checksums.

The private pilot manifest covers 190 files. All checksums matched
immediately after export and audit. The registration records the SHA-256
of that manifest. Session content and the individual file list stay private.

## Calibration identity

The complete archive passed `bin/readiness --calibration` again on the
corrected candidate. Its profile, task digests, images, host Ruby, Lemans
source, 102 prepared files including the checker baselines, and test inventory
match the preparation used for the archived pilot. The calibration entry
point, sandbox, grader, browser synchronization and image build inputs are
unchanged. The 20 empty trials recorded 148 hidden checks because a visible
failure can end a trial early. All 179 reference checks ran and passed.
An interrupted duplicate calibration with 11 completed empty trials remains
in its own directory. We used no results from that partial repetition.

## CSV export regression

A mixed table failed immediately after Sorbet saved a valid result.
The two per-submission usage columns had existed only on rows with
numeric counters. The CSV writer correctly rejected inconsistent fields.
All exported columns are now present in the same order for every scheduled
cell. The writer retains its strict schema check.

A subsequent Docker regression exposed an independent issue. With
`--track-untyped=everywhere`, both pinned images returned two type errors
for the probe and omitted the zero usage counter. A dynamic call in a
separate file produced a counter of two. These counts measure different
things. The [measurement rule](protocol-v1.0.md#sorbet-scope) decodes
omitted zeros only when every applicable file has a verified entry.

- [Scope tests](../test/type_scope_test.rb) distinguish measured zero,
  mixed counters and incomplete records. The [Docker submission test](../test/submission_runtime_test.rb)
  expects zero on a typed probe and a blank after its removal. It also
  checks that Batch and Hooks keep the same columns.
- The [matrix simulation](../test/matrix_test.rb) stopped after the
  fourth pilot cell, resumed for the remaining two and reproduced both
  CSVs byte for byte. A separate 360-cell simulation verified usage
  columns on exactly 60 Sorbet rows and no extra attempts after restart.
- Diagnostic exports from private copies of the four original trials
  retained the old series ID and original grades. Both CSVs were
  repeatable before and after audit. The pilot analysis rejected the
  incomplete block. The two pending cells stayed empty.
  The live binding check rejected cross-revision reuse. The original
  134 files retained their checksums.

## Engineering changes during preparation

The initial hook queue could resolve a database relative to the caller's
working directory. The handler now resolves it relative to the actual
project. A separate billing probe run under the solver UID exposed an
attempt to update the shared checker lockfile for two relocated local gems.
Using the image lock without resolving the prepared ticket also failed on
a task that removes a dependency. Each type check now uses a private copy,
local resolution against installed gems and a frozen lock during execution.
The original application and checker files stay intact.

The original five file exclusions in the type checker covered two dynamic
superclasses, two dynamic includes and an unresolved CI constant. All five
files now participate in the task baseline. A residual baseline diagnostic
does not automatically disqualify a submission. New occurrences can still
survive subtraction.

## Historical evidence from the interrupted pilot

The pilot used `ft-card-reactions`, `gemini-helium-high` and CLI 1.6.4.
Session verification confirmed the configured model on 268 of 268 recorded
responses. The four native results passed evidence validation and offline
audit on copies at their original revision. The first submission and
the final patch were retained for the three workflows that resumed.
All times below are elapsed seconds within the shared 5,400-second budget.
Submission checks, review setup and the review itself count against this
budget. Grading is separate.

| Mode | Responses | Elapsed | Steps observed in the live block |
|---|---:|---:|---|
| Baseline | — | — | Pending. The unchanged prompt and installation were verified offline. |
| Skills | 51 | 348.3 | The solver received `rails-safe-migrations` lines 1–22 of 22 and `rails-schema-and-queries` lines 1–20 of 20. No revision. |
| Sorbet | 77 | 466.9 | Solve 392.3, first check 9.4, revision 55.4 and final check 9.5. Four voluntary checks. |
| Batch | — | — | Pending. The submission boundary and delivery were exercised with an offline solver. |
| Hooks | 51 | 523.1 | Solve 474.5, first check 10.0, revision 28.1 and final check 10.0. |
| Critic | 89 | 559.5 | Solve 300.4, setup 3.4, review 179.7 and revision 75.2. |

Sorbet, Hooks and Critic each returned once to the original solver.
Every role used the same deadline. The four attempts finished without
a forced stop, timeout or quota exhaustion. Those branches have simulation
coverage. We do not estimate effectiveness from this incomplete block.

### Sorbet evidence

Of 15 changed Ruby files, six were in application scope at both submissions.
One of the six declared at least `typed: true`. The file table confirmed
effective `true` on all six. Both endpoints had six signature annotations
and fresh RBI. The voluntary reports accounted for 41 confirmed diagnostic
items. The first full report contributed one further item and the final
report was clean. The independent audit reproduced both observations.
The recorded usage totals were 80 and 81. These are separate from the
number of new type warnings.

### Early feedback in Hooks

The CLI recorded 45 batches (16 `write_file`, 26 `edit_file` and three
`run_command`) with 55 path observations across 49 distinct paths. Five
batches called for no tool. The other 40 produced 39 early reports before
first submission and one during revision. Each had a call ID and an author
matching the solver. We observed 95 starts and completions, distributed as
follows.

| Database Consistency | ArchSpec | RuboCop Rails | Brakeman | Synchronous wait, union of report intervals |
|---:|---:|---:|---:|---:|
| 18 | 19 | 27 | 31 | 157.187 s |

One database selection was deferred. The longest early report took
10.599 s. No checker reported an error or timeout. The timeout branch was
simulated at a reduced limit. No live report approached 48 seconds.
Of the 40 reports, 30 were clean and ten contained 30 numbered items. The old whole-project rule marked seven reports (22 items) stale before delivery. Three reports (eight items) were sent to
the original author. All eight appeared in the recipient's native
`SYSTEM_MESSAGE` before submission. The separate full report supplied
one further item in the resumed solver's `USER_INPUT`. One voluntary
full check and a final submission check followed.

The CLI emitted `Stop` three times with `NO_TOOL_CALL`, including both
idle and non-idle states. The hook records `failed` when the CLI error
field contains a value other than `false` or `null`, even an empty string. These turn signals do not establish an unsuccessful
trial or termination of a child conversation. The live Hooks run had one
author. Simulations cover cross-author routing, conflicts and explicit
child termination. The current integration has no verified live terminal
event to authorize forwarding a child's report to the parent.

One file-scoped RuboCop finding was withheld after a Markdown-only edit
with no selected tool. The database state stayed equal and the entire
finding recurred at first submission. An offline Docker replay of the
saved patch produced the same finding and delivered it once on the next
simulated invocation after the documentation change. The other six reports
included project scans followed by Ruby or template edits. One of those
reports also included local lint. We do not treat the six as proven losses.

The [input tests](../test/hook_inputs_test.rb) cover edits during execution
and before delivery, changes to rules, baseline, dependencies and schema,
and mixed report numbering. [Readiness tests](../test/hook_readiness_test.rb)
cover missing and duplicate starts, incorrect versions, deferral, incorrect
recipients, missing reports, skipped delivery and partial transcripts.
On the original Sorbet and Hooks records, the first automatic report and a
later solver turn were confirmed. Both submissions changed by final handoff.
The [solution comparison](../test/reaction_test.rb) counts each once.

### Review evidence before the free-form update

The reviewer used a separate native High session with the complete
request and a verified tree. The initial patch, local base and tree
digests are in `critic.json`. Neither workspace changed during review.
A completed review with three structured objections took 179.7 s. The
solver received the full text once in the initial conversation, with
about 4,916 s left when revision began. The final patch differs from
the initial patch. The automated check cannot determine whether the
objections were justified.

Of 85 reviewer tool calls, 83 had a corresponding completed native reply
under the transcript rule. These included one diff, 18 searches, 20 reads
within the diff, 43 reads outside the diff and one visible-test command.
One further read and a second visible-test request lack that confirmation.
A tool reply alone does not establish a test pass. Approval, empty drafts,
incomplete streams, exhausted deadlines and damaged copies were tested
separately on controlled inputs.

## Reproducibility limits

The CLI reports a model identifier and usage. The provider controls the
actual weights, quota reset measurements and billing. The client disables
paid fallback. These controls do not independently audit provider behavior.
The sandbox assumes a cooperative coding agent. Recorded use cannot establish
attention, intent, a causal response to a diagnostic or the validity of an
objection. Human assessment of critic feedback remains distinct from automated
evidence. The blinded review is reserved for later work.
