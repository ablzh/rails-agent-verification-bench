# Which verification tools help a Rails coding agent?

**Experiment protocol v1.0 · Stage 1**

Which checks help an agent solve more Rails tickets? We will give one agent
20 tickets under six verification workflows. We will measure how often it
solves each ticket, which checks it uses and how much time and how many
tokens it spends per confirmed solution.

The design was frozen on **22 December 2026 at 23:51:56 UTC**, with **0 of 360**
main trials completed. This document brings together the [research plan](research-plan.md),
[operating rules](../README.md#main-study) and [frozen manifest](protocol-v1.0.json).
An earlier technical pilot exposed a possible rollback risk. We exclude every
pilot result from the main comparisons.

## What counts as a solution?

The primary measure is the **number of confirmed positive scores divided by
60 scheduled trials per mode**. A score above zero counts as a solution.
Full credit (`1.00`) is a separate outcome. Three additional confirmed solutions
change a mode's rate by five percentage points.

A missing or unconfirmed grade stays in the denominator and contributes no
confirmed success. Its numerical score stays blank. For each mode we will also
report graded and missing counts, the success rate among graded trials, full
credit and the mean score. To give each observed ticket equal weight, we first
average its available scores across repetitions, then average the ticket means.

## What changes between trials?

Each trial pairs one Rails Foundation Stage 2 ticket from Basecamp Fizzy with
one mode and one repetition. All six modes use **`gemini-helium-xhigh`** through
Antigravity CLI 1.6.1. The internal critic and any revision use that same model.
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

| Event | Treatment |
| --- | --- |
| Agent timeout with a valid grade | Keep the grade for the submitted work. |
| Confirmed quota exhaustion during a trial | Preserve the interruption, artifacts and available usage. Recheck both quota windows and retry the same trial from scratch when capacity returns. |
| Verifier error | Regrade the same archived patch in a fresh environment. |
| Critic failure | Keep the trial ungraded. |
| Unknown quota, ambiguous interruption, duplicate result or changed inputs | Stop and preserve the evidence for investigation. |

The limit is three retries per scheduled trial across restarts. Each attempt
has its own record. Retries never add observations to the denominator.

**Four tickets use Selenium.** Their first grades are provisional. During audit
we grade each submission once more in a fresh environment. Confirmation requires
agreement on visible status, individual check results and reward. We keep both
grades. Disagreement or missing confirmation leaves the trial ungraded. We
also report sensitivity analyses using first grades alone and excluding all
four browser tickets.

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

We track guide reads, verification timing, delivered diagnostics, later edits,
test changes and type coverage. When we cannot verify that feedback reached
the agent, we record delivery as unknown. These measures are descriptive.

The audit compares warnings with the ticket's initial state, replays saved
snapshots and checks what the agent saw before a fix. In mode 6 we compare
initial and final grades. A warning alone cannot establish a defect.

We report agent time, steps, token counts (input, output, cached and thinking)
and effort per confirmed solution. Mode 6 includes critic and revision usage.
We account for interrupted attempts separately and leave unknown prices blank.
For each ticket with measured times in both modes and a positive baseline
median, we divide the mode's median time by the baseline median. We report
the median of those ratios.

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

The frozen benchmark source is commit `46d1a292e427b2d97dad3fd3d328d6dfca27386d`.
The [manifest](protocol-v1.0.json) records the series identifier and SHA-256
digests of the private inputs. The [checksum list](protocol-v1.0.sha256)
covers this document, the manifest and its public source files.

Run this check from the repository root at the revision containing this document.

```sh
shasum -a 256 -c docs/protocol-v1.0.sha256
```

This check works without access to private artifacts. Local Git history and
checksums let readers compare file contents. The freeze time is a local record.
