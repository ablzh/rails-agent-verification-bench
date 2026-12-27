# What does external verification buy a Rails developer?

This independent project uses one coding agent on one Rails application. It will produce an open repository, reproducible analyses and three separately publishable articles. Each release answers a different question. Only the first stage generates solutions. Later stages reuse the same archived submissions. The release numbers and article titles are provisional. This plan authorizes no runs or publication.

| Stage | Release and working article title | When the results can be published |
|---|---|---|
| 1 | v1.0 · *Which Verification Tools Help a Rails Agent? A 360-Trial Experiment* | After the main series, session verification, automated audit, final export and statistical analysis |
| 2 | v2.0 · *What Escapes Passing Tests? A Blind Review of AI-Generated Rails Code* | After masked Codex review, independent checks and classification of the findings |
| 3 (optional) | v3.0 · *How Reliably Can AI Review AI-Generated Code?* | After comparing the locked reviews with independent readings of the control sample |

## Before seeing the main results

- Freeze the solver design and [analysis protocol](../README.md#interpretation-fixed-before-the-main-study). Preserve the rubric, input policy, evidence rules and seed-295 [control selection](../analysis/blind_review/batch.rb) so later samples cannot be chosen by score. Archive their source revision or hashes. The model IDs for later reviews are selected at the start of their respective stages.
- Preselect 60 control cells across all 20 tasks, ten per mode and twenty per repetition. Nest 24 human cases inside that set, covering every task, four per mode and eight per repetition. Keep missing or excluded cases in the accounting. Never replace them based on outcomes.
- Disclose the earlier rollback observation, seven preliminary grades and the ungraded eighth attempt. The new study starts with zero graded cells in its own directory. Keep pilot outcomes outside all main comparisons. Record deviations as dated amendments with reasons and what results were already known.

## Stage 1 · Verification effectiveness and cost

Run the pinned Fizzy revision, 20 Rails Stage 2 tickets, `gemini-helium-high`, six [mode configurations](../README.md#the-6-verification-modes) and three repetitions. Shuffle the six modes within each task and repetition using seed 295. This gives 360 scheduled cells, 60 per mode. Use one 90-minute budget from solver start. Modes 3–5 check the initial submission and can return it to the same session once. The agent chooses how often to use available checks. Mode 6 includes one independent read-only project review and up to one revision within that same deadline.

We hold reasoning effort at High, [the documented Helium default](https://antigravity.google/docs/models/#gemini-helium), for the solver, critic and revision. The study estimates differences between verification modes at this setting. It cannot estimate the effect of changing effort. Report how often [database observations in Batch and Hooks](protocol-v1.0.md#database-evidence) required a schema replay, how many were reproduced and how many remained unknown. Keep the common final scans comparable across all modes.

Follow the [revised v1.0 protocol](protocol-v1.0.md) and [main study procedure](../README.md#main-study). Verify sessions and models, audit stored submissions, regenerate the final CSV and analyze it. Reconcile every trial, interruption and verifier retry. Count the first valid grade on all 20 tickets, including the four Selenium tickets. Report a separate comparison excluding those four tickets (48 trials per mode). The [storage cursor analysis](protocol-v1.0-addendum-01.md) uses the full schedule and leaves primary grades intact.

| Question | Measures |
|---|---|
| Did the agent solve the ticket? | Confirmed required passes out of 60 per mode, graded-only rate, missing counts, full credit, mean fractional reward and variation across repeats. The primary endpoint is positive reward. Full credit is 1.00. |
| How did the tools affect behavior? | Guide reads, verification timing and retries, delivered hooks, test edits, policy flags, verified first-to-final patch differences after automatic feedback, later turns per item and the share of changed Ruby files at effective `typed: true` or higher. |
| What did the automated audit observe? | New warnings above baseline, [first and final submission states](protocol-v1.0.md#submission-measurements) in modes 3–5, observed coverage, warnings, suppression risks, visible tests at first submission and the initial and final grades in mode 6. Report unknown exposure separately and distinguish warnings from verified defects. |
| What did it cost? | Agent seconds, steps, input, output, cache and thinking tokens, within-task time ratios and measured effort per confirmed pass. Include the critic and revision in mode 6. Account for interrupted usage separately. |

Compare the five interventions with baseline on paired task differences using two-sided exact sign flips and Holm correction. Report percentage-point differences, pointwise 95% intervals for repeat variation, whole-task resampling and worst-case missing-grade bounds. Treat ungraded cells as zero confirmed successes in the scheduled denominator while preserving missing raw scores. A non-significant result cannot establish equivalence. Report Hooks minus Batch on the same 120 scheduled cells as a secondary paired estimate outside the five primary tests. Three extra confirmed passes out of 60 move the estimate by five points.

**Release v1.0.** Lock the schedule, exact submitted patches, trial IDs, grade evidence, model and CLI identifiers, image IDs, task and source hashes, dates and attempt history in a private archive with checksums. Publish the protocol, scripts, aggregate CSV/JSON, uncertainty, missing-data counts and first article. State the limits of automated grading. External reviewers, their rehearsal and their subscription availability have no bearing on this release.

Report the [exploratory share of required hidden checks passed](protocol-v1.0-high-02-addendum-01.md#exploratory-share-of-required-hidden-checks-passed) separately in v1.0. Disclose that the first 15 grades informed the decision to add it. Use the saved evidence and give each observed ticket equal weight. Keep the registered primary analysis unchanged.

## Stage 2 · Defects in submitted solutions

After v1.0, select and record the exact GPT ID and Codex CLI version. Rehearse the [masked review workflow](../analysis/blind_review/README.md) on the separate six-case technical pilot. Check packet delivery, isolation, schema compliance, quota and invalid outputs. Use unrelated known-good and known-bad examples to validate the reviewer. Freeze the review configuration before assessing main patches. Never tune it on main outcomes.

1. Review all 360 scheduled cells through Codex CLI, including unsuccessful submissions where the patch is auditable. Run 60 fresh Codex reviews on the preselected controls using the same model and instructions. Each reading receives a new random alias. Withhold scores, modes, logs, prior findings, reference answers and hidden checks. Record possible unmasking through the code itself.
2. Compare modes using the primary reviews alone. Repeated reviews measure consistency. Confirm each candidate independently against the ticket and original behavior. Separate defects, operational risks, maintainability observations, false alarms and unresolved cases. Count each root cause once per submission. A claim that a tool fixed an issue after visible tests passed requires the same defective snapshot, a passing visible suite, evidence of delivery and a verified repair.
3. Where possible, inspect and validate a regression check, then apply the same frozen check to all 18 cells of that task in fresh isolated environments. Record the check hash, evidence, applicability and missing results. Keep post-hoc checks separate from the original benchmark grades.

**Release v2.0.** Publish the second article, reviewed and unavailable counts, independently confirmed defects by impact, defects per 100 changed authored lines, repeated-review consistency and vetted reproductions. Show all auditable submissions and separate partial- and full-credit subsets with denominators. Report zero-line changes separately. A review with no confirmed findings can still miss defects. Preserve the original masked reports for stage 3. Human and cross-model comparisons can follow later.

## Stage 3 · Reviewer reliability (optional)

Use the locked stage 2 primary and repeat reports. Collect 24 independent human readings on the nested subset. For a cross-model comparison, select an available subscription-backed reviewer at this stage only. Prefer a model distinct from the solver and primary reviewer. Check availability, structured output, isolation and included quota before freezing its ID, CLI version and settings. The current Antigravity adapter accepts a Gemini model and optionally Claude. No specific additional model is required.

Apply each enabled comparison to the same 60 control cells. If access disappears, preserve completed cases and disclose missing ones. A replacement model starts a separately named comparison. Never pool different model IDs in one result. If no additional model is available, report the repeat and human comparisons with their limitations.

**Release v3.0.** Publish the third article with paired sample sizes, raw agreement, Cohen’s kappa where defined, missed issues, false alarms and disagreements. Compare category presence before adjudication and match underlying causes separately. Estimate precision and recall only on independently labeled cases with appropriate positive and negative examples. Treat the small human sample as diagnostic. Disclose any earlier exposure to cases and shared model families. Agreement alone cannot confirm a defect.

## Publication and operating rules

- Keep raw tickets, patches, transcripts, hidden checks, solutions, credentials, individual reports and alias maps private. Until planned masked readings are complete, withhold identifying case details and links between patches and modes. Keep published articles and other reports out of reviewer input. If a human has already inspected a case, record that exposure and separate it from blind readings.
- Preserve a versioned snapshot for each release. Document corrections explicitly. Later discoveries do not retroactively change v1.0 grades. A public report may show mode and category filters, cost versus outcomes, uncertainty and scrubbed examples once disclosure is safe.
- Treat secondary analyses as exploratory. Compare paired submissions within tasks, weight tasks equally and show missingness. Discuss task composition, ceiling effects, provider drift, prior benchmark exposure, incomplete recall and the limits of a single repository and solver. Avoid a composite quality score.
- Use native subscription logins. Target zero extra purchases. Pause at quota limits and resume the same batch. Never switch to paid APIs or silently substitute a model. Record external review usage separately from solver cost.
