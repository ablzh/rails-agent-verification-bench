# rails-agent-verification-bench

> **High 02 passed its six-mode technical pilot.** The [validation record](docs/validation-high-02.md) separates the corrected pilot from the four earlier trials and offline controls. The [v1.0 registration](docs/protocol-v1.0.json) starts at zero of 360 study cells. Verify the preliminary records at their original tags.

Reproducible verification layers, frozen prompts/skills, hooks, batch scheduler, automated post-handoff auditor, and statistical analyzer for comparing **6 external verification modes** on autonomous AI coding agents solving all **20 Rails Foundation Stage 2 feature tasks** on [`basecamp/fizzy`](https://github.com/basecamp/fizzy) (`8112b3d`).

Built on [`rails/lemans`](https://github.com/rails/lemans) v2 (`2.0.0.rc.1` from git source `df6de103`, `solved` / fractional `reward` grading in a separate clean sandbox).

## Independent study

The [v1.0 protocol](docs/protocol-v1.0.md) and [validation record](docs/validation-high-02.md) describe a fresh 360-cell series under `work/high-02/`. The [research plan](docs/research-plan.md) uses one set of 360 scheduled trials for three separate publications. The release numbers below are planned milestones.

[High 02 Addendum 01](docs/protocol-v1.0-high-02-addendum-01.md) records subscription interruptions at cells 16 and 51, the deadline at cell 103 and the exploratory measure added after inspecting the first 15 grades. The [execution record](docs/protocol-v1.0-high-02-addendum-01.json) binds the continuation to the original schedule, all 106 archived attempts and their 102 grades.

Seven grades and one interrupted attempt from the preliminary run informed the redesign. They stay in the archive and never enter the new sample. The [historical transport addendum](docs/protocol-v1.0-addendum-02.md) applies only to that preliminary series. Preserve its files and tags.

| Release | Question | Evidence |
|---|---|---|
| v1.0 | Which verification workflows help the agent solve tickets, and at what cost? | The six-mode benchmark, session checks, automated audit and statistical analysis |
| v2.0 | Which defects escape passing tests? | Masked Codex reviews of archived submissions, 60 repeat reviews and independently verified findings |
| v3.0 (optional) | How reliable are the reviewers? | The same 60 control cases, 24 human readings and any available additional reviewer |

Publish v1.0 once the main results are audited and locked. The [blind review workflow](analysis/blind_review/README.md) and its rehearsal start in stage 2. Choose any additional subscription-backed reviewer at the start of stage 3. Later stages reuse the saved patches and leave earlier scores unchanged.

## Runtime

All six modes use **Gemini Helium High** through Antigravity CLI 1.6.4 and the Lemans Antigravity adapter. [Google documents High as the default thinking level for Helium](https://antigravity.google/docs/models/#gemini-helium). We pass `--model gemini-helium-high` explicitly to the solver, the independent critic and any revision. The runner rejects other models for the main series. The hooks in `modes/hooks/` implement the CLI events `PreToolUse`, `PostToolUse`, `PreInvocation` and `Stop`.

The adapter, hook protocol, transcript measurements and budget accounting depend on this CLI and the exact Lemans revision. Keep `work/` private. It contains upstream benchmark material, model transcripts, checkpoints and local findings.

## The 6 verification modes

| # | Mode | Mechanism |
|---|------|-----------|
| 1 | `mode1-baseline` | Visible `bin/rails test` only, minimal `AGENTS.md`. |
| 2 | `mode2-skills` | Baseline + 2 frozen stratum-level Rails 8 `SKILL.md` guides (`modes/skills/`). |
| 3 | `mode3-sorbet` | Changed application Ruby files have a minimum effective level of `typed: true`. Fresh task-specific Rails definitions and optional `bin/verify` are available during development. |
| 4 | `mode4-batch` | At submission, run Database Consistency, ArchSpec, behavioral RuboCop Rails and Brakeman. |
| 5 | `mode5-hooks` | Selected synchronous checks after edits, author-specific feedback and the same four-tool submission check as Batch. |
| 6 | `mode6-critic` | A separate conversation reviews the implementation in a read-only copy of the complete project with a local staged diff. |

The harness keeps one 90-minute clock for every mode. For modes 3–5 the first submission can trigger one return to the original conversation with the complete report. Modes 4 and 5 open `bin/verify` for voluntary reruns at that point. The agent chooses how often to edit or run available checks. Mode 6 allows one independent review and one return for objections. Diagnostic outcomes never change the benchmark grade.

## Quick start

Use a fresh clone for an independent replication. Steps 1–4 require no provider account and make no model calls. The Docker build needs internet access. Run the commands from the repository root unless a step says otherwise.

### 1. Clone and verify the frozen sources

Use Git, curl, tar, a C toolchain, host Ruby **4.0.10** and Bundler **4.0.20**. The validated host is Apple Silicon. For the Docker steps use a **Linux ARM64** engine with Docker Buildx and Bake. The image uses Ruby **3.4.8**. Allow room for several GB of downloads, intermediate layers and test containers. Start in an empty parent directory.

```sh
git clone https://github.com/ablzh/rails-agent-verification-bench.git
cd rails-agent-verification-bench
git switch --detach "$(git log -1 --format=%H -- docs/protocol-v1.0-high-02-addendum-01.sha256)"
ruby -v
bundle -v
ruby repro/check.rb
```

The checkout above selects the latest commit recording High 02 Addendum 01. Use a full clone with tags. The [source check](repro/check.rb) verifies the original tagged protocol, the amended runner revision and the complete addendum file list. It rejects missing or extra measured inputs.

Compare the commit, tag object and checksum list digests with the published record.

```sh
git rev-parse HEAD
git rev-parse protocol-v1.0-high-02
shasum -a 256 docs/protocol-v1.0-high-02.sha256
shasum -a 256 docs/protocol-v1.0-high-02-addendum-01.sha256
shasum -a 256 -c docs/protocol-v1.0-high-02-addendum-01.sha256
```

Each list covers its own checkout. Verify the original High 02 list and pilot at `protocol-v1.0-high-02` in a separate checkout. The previous tags `protocol-v1.0` and `protocol-v1.0-addendum-02` preserve the preliminary study. Independent replications start with the corrected runner and their own schedule.

### 2. Install the locked bundle and run offline tests

If needed, install the matching Bundler with `gem install bundler -v 4.0.20`. Run the export in each new terminal from the clone root. Use `bundle exec` so a newer system gem such as `json` cannot load before the locked version. The Git checkout of Lemans comes from `Gemfile.lock`.

```sh
export BUNDLE_PATH="$PWD/vendor/bundle" BUNDLE_FROZEN=true
bundle install
bundle check
bundle exec ruby bin/freeze_manifest --verify
bundle exec ruby test/repro_test.rb
(
  set -e
  for suite in base_modes smoke pipeline guards control dashboard critic timeout_quota deadline_recovery browser_evidence audit storage_sensitivity required_checks matrix feedback hook_inputs hook_readiness hook_routing reaction session_evidence submission type_scope contrasts registration; do
    bundle exec ruby "test/${suite}_test.rb"
  done
  bundle exec ruby bin/analyze --self-test
)
```

Check that all suites passed before continuing. `bundle exec ruby test/dashboard_test.rb --preview` shows synthetic progress. The matrix tests simulate the provider, solver and child processes in temporary directories.

### 3. Fetch the public tasks and build both images

The task checkout stays outside this repository. A sparse checkout skips the large upstream run archive. Run the Git commands only for a new `../ai-evals` directory. If you already have the clean commit in [versions.yml](versions.yml), skip to the Docker commands. The builder fetches Fizzy at `8112b3dbafeea72225c1ed09ae170e8cbe2d1195`.

```sh
git init -q ../ai-evals
git -C ../ai-evals remote add origin https://github.com/rails/ai-evals.git
git -C ../ai-evals sparse-checkout init --cone
git -C ../ai-evals sparse-checkout set docker/fizzy tasks
git -C ../ai-evals fetch --depth=1 --filter=blob:none origin 5d79e25c7493e3518949c0dfbdd8f9d0ff8dca3f
git -C ../ai-evals checkout --detach FETCH_HEAD
docker version --format '{{.Server.Os}}/{{.Server.Arch}}'
docker buildx version
bundle exec ruby repro/proxy.rb
REPRO_SNAPSHOT=1 bundle exec ruby repro/build.rb ../ai-evals
```

Expect `linux/arm64`. The [proxy check](repro/proxy.rb) verifies the existing Lemans allowlist proxy or builds it from a pinned Ruby Alpine image if absent. Run it before the lifecycle test so Lemans finds the expected local image.

The [builder](repro/build.rb) uses `docker buildx bake --pull --no-cache --load` for both variants. It assembles the original app, verification and runtime layers in a temporary directory. Only the two final benchmark images are loaded. The build refuses to replace existing tags. To repeat it, pass a new local image prefix as the second argument and use that prefix in the image names below.

The original installer follows the latest release. The builder downloads [Google's Linux ARM64 archive for agy 1.6.4](https://storage.googleapis.com/antigravity-public/antigravity-cli/1.6.4-4620199824064512/linux-arm/cli_linux_arm64.tar.gz) and checks both the archive and the unpacked binary before execution. The binary must match `versions.yml`. Set `AGY_ARCHIVE` to an absolute path to that exact tarball to use a private copy. A failed download or hash check stops the build. Never substitute another CLI release or relax a checksum.

The Ruby base image is pinned by digest. The build checks the Debian package inventory including Chromium and its driver, the Fizzy Git tree, the verification lockfile and installed gem versions against the original images. The registered build uses `REPRO_SNAPSHOT=1` for signed Debian snapshots from 21 December 2026. External sources may disappear. Keep a private copy of your validated images.

Tapioca can attribute two shared extensions of `Process` and `ActiveJob` to different gems across builds. A [build-only check](repro/sorbet.rb) restores their original placement and verifies the complete reusable Sorbet tree for each variant before type checking. No task-specific DSL files are reused. A difference elsewhere fails the build. Docker may also flag the upstream billing fixture's `STRIPE_WEBHOOK_SECRET` variable. Its value is a fixed development placeholder. Do not supply a real Stripe secret.

### 4. Prepare the tasks and run the Docker checks

```sh
bundle exec ruby bin/setup_bench --ai-evals ../ai-evals \
  --base-image fizzy-high-02-base:v1 --billing-image fizzy-high-02-billing:v1
bundle exec ruby bin/prepare_checks
bundle exec ruby repro/bench.rb
bundle exec ruby test/deadline_runtime_test.rb
bundle exec ruby test/runtime_test.rb
bundle exec ruby test/type_runtime_test.rb
bundle exec ruby test/submission_runtime_test.rb
bundle exec ruby test/hook_runtime_test.rb
bundle exec ruby test/review_workspace_test.rb
bundle exec ruby test/neutrality_test.rb
bundle exec ruby test/lifecycle_test.rb
bundle exec ruby test/replay_test.rb
bundle exec ruby test/browser_test.rb
bundle exec ruby bin/calibrate work/high-02/calibration
bundle exec ruby bin/readiness --calibration work/high-02/calibration
```

Run these sequentially and stop on any error. The lifecycle probe tests a blocked destination through the allowlist. Calibration uses the empty and reference patches without model inference. Expect 20 valid empty submissions, 20 full-credit references and 179 passing checks on the references. For a build interrupted after one variant was loaded, repeat step 3 with a new prefix. Preserve any already prepared directories and choose fresh paths when repeating setup and calibration.

The [prepared bench check](repro/bench.rb) compares the tasks, grading files, settings, Lemans code, harness and checker findings to a single SHA-256 derived from the revised v1 environment. It first validates each baseline against its own task and image. For cross-machine comparison it omits the local image and baseline IDs and sorts findings while retaining duplicates. It reads no trial results and writes no schedule.

A rebuild creates an independent environment. Image IDs can differ even when all the version and content checks pass. Keep each schedule with its own image IDs, host Ruby, baselines and results. Never rebind a frozen schedule to replacement images. A stable cloud model name cannot guarantee identical responses.

### Keep a private image backup

Archive the two runtime images by the immutable IDs in your prepared bench. Choose a new directory under ignored `work/`. The command saves the images and their ID list with checksums. It does not export running containers, host volumes, OAuth files or trial directories.

```sh
bundle exec ruby repro/archive.rb work/high-02/bench-ready work/replica-images-v1
(cd work/replica-images-v1 && shasum -a 256 -c SHA256SUMS)
```

Keep a separate private copy of the archive and checksums. Restore only from a trusted archive on a compatible engine. Verify the checksums first, then use `docker image load -i work/replica-images-v1/images.tar` and check the IDs in `images.txt` with `docker image inspect`. Preserve the original bench separately. The archive contains third-party software. Review the applicable licenses before any redistribution.

## Subscription auth for `agy` inside Docker (no API key needed)

Only the live pilot and main trials need your own Antigravity subscription with access to the selected model. The main study requires **`gemini-helium-high`** and quota in both windows. On macOS the desktop login uses Keychain. Create the Linux OAuth file once with the verified runtime image. Keep it outside the repository.

```sh
mkdir -p ~/.gemini/antigravity-cli && chmod 700 ~/.gemini/antigravity-cli
docker run --rm -it \
  -e HOME=/tmp/agy-home \
  -v ~/.gemini/antigravity-cli:/tmp/agy-home/.gemini/antigravity-cli \
  fizzy-high-02-base:v1 agy login --no-browser
chmod 600 ~/.gemini/antigravity-cli/antigravity-oauth-token*
```

## Runtime layer and task preparation

Setup copies the 20 tasks, pins both image IDs, schedules test DB preparation and installs the grading wrapper only in the verifier. Use a fresh `--out` directory for changed inputs. Set `BENCH` for the preparation scripts or `--bench` for the runner and auditor. The six-mode test, lifecycle probe and replay test use Docker without model inference. The lifecycle probe tests a blocked destination through the allowlist.

The verifier synchronizes the simulated drag on `ft-card-drop-settled-landing` with the destination's initial Turbo render. The board can appear before its columns finish loading. Only this task uses `lib/drop_frame.rb`. It waits up to five seconds for eager destination frames with a source URL to finish, then delegates to the upstream gesture. A frame still pending at the deadline leaves a `drop_frame_timeout` marker and produces an ungraded verifier error. The existing patch-only retry limit applies. The upstream files, assertions, weights and solver budget are unchanged.

For an existing installation, preserve the old bench. Add `--out NEW_DIR` to the setup command in step 4, then use `BENCH=NEW_DIR bundle exec ruby bin/prepare_checks`. Recalibrate all 20 tasks using the same directory and a fresh calibration path. The verifier changes the profile digest. Previous baselines and pilot results remain tied to their original profile. Run `BENCH=NEW_DIR bundle exec ruby test/browser_test.rb` to check the four browser tasks, including both known drag test orders, delayed renders and a stalled render. Only the regression probes introduce delays.

The measured agent runs as UID 10001 in a disposable sandbox. The orchestration commands use root inside Docker. Setup has no external route. Only the model phase uses a proxy with the host list from versions.yml. Grading and replay run offline in fresh containers. The CLI has access to the subscription file for its session, so this setup assumes a cooperative coding agent. Logs, grader data and the sealed patch baseline stay outside the agent's writable tree. The recorder is append-only from the solver's perspective. A tool can submit an event, so delivery is checked against the native transcript as well.

The checkers compare findings to a per-task multiset keyed by rule, path, message and available evidence. This tolerates moved lines and retains additional occurrences. The initial Sorbet DSL is generated after the task patch and DB setup, before the agent clock starts. Later regeneration counts against the budget. A timeout or failed tool is an explicit measurement failure.

## Technical pilot

After the calibration in step 4 and separate approval for model use, run this block in a new output directory. The live pilot consumes subscription quota.

```sh
umask 077
bundle exec ruby bin/run_matrix --pilot ft-card-reactions --model gemini-helium-high --output work/high-02/pilot-02
bundle exec ruby analysis/verify_sessions.rb work/high-02/pilot-02/runs > work/high-02/pilot-02/sessions.jsonl
bundle exec ruby bin/audit work/high-02/pilot-02/runs
bundle exec ruby bin/run_matrix --pilot ft-card-reactions --model gemini-helium-high --output work/high-02/pilot-02 --export-only
bundle exec ruby bin/analyze --pilot work/high-02/pilot-02/runs.csv
bundle exec ruby bin/readiness --calibration work/high-02/calibration --pilot work/high-02/pilot-02
```

A TTY shows six pilot cells with one repetition. Stop with Ctrl+C or `bundle exec ruby bin/run_matrix --stop --schedule work/high-02/pilot-02/schedule.json`. A separate lower-effort smoke test can use `--model gemini-helium-low` in another pilot directory. It cannot qualify the High series.

Run the live dashboard directly in the terminal. On macOS, wrapping the command in `/usr/bin/script` can leave its inner terminal at the original size after resizing. This can hide unchanged rows. Scroll to the bottom to see the live frame. For a persistent text log use `--no-dashboard` with output redirection.

Changes under `bin/` or `lib/` change the series identity. Preserve the earlier pilot with its original revision. Before starting v1, recheck the pinned image and CLI, the OAuth and quota preflight inside the sandbox, the Docker lifecycle and browser probes, and the existing calibration with `bin/readiness --calibration`. Repeat calibration if the calibration inputs no longer match. Use a **new** output directory for a separately authorized six-mode technical pilot and repeat the pilot session checks, audit, export, pilot analysis and readiness check above. Never relabel previous trials.

Readiness separately reports early Hooks execution and delivery as `PASS`, `FAIL` or `NOT EXERCISED`. A verified clean execution suffices when there are no warnings. An empty plan alone cannot qualify the block. The check follows each selected tool from plan to completion and every reported item to a documented skip or a complete native receipt. A missing start, lost warning or wrong recipient fails the check.

The controls require 20 scored empty patches at zero and 20 full-credit reference patches with all 179 hidden checks passing. A visible failure legitimately short-circuits hidden tests. A missing verifier or incomplete inventory after a visible pass invalidates grading. The pilot has one six-mode block in an independent directory. Its scores never enter the main comparison.

The reviewer receives the ticket in a fresh conversation. Only standalone `APPROVED` with optional basic formatting ends the review as approved. The harness returns any other nonblank successful answer verbatim to the original solver once if time permits. It checks the reply, recipient and complete handoff. It can inspect files, run diagnostics and use `git diff --cached --binary`. The harness verifies the draft bytes before review and checks both worktrees again afterward. The external audit grades a distinct initial draft once and reuses the primary grade for an unchanged draft.

## Main study

### Before the first main result

The [registration](docs/protocol-v1.0.json) records the prepared study's series ID, predicted schedule checksum, rubric and selection hashes. The comparison reconstructs the original design and verifies the amended execution separately. It uses a temporary directory, reads no outcomes and never creates the live schedule. Run the following offline comparison from the addendum checkout.

```sh
bundle exec ruby repro/bench.rb
bundle exec ruby repro/registration.rb
```

The first live invocation creates and binds `work/high-02/schedule.json`. Do not point a new study at the previous `work/schedule.json` or `work/matrix-runs`. Do not run `--dry-run` on the live path for a preview. It can write a file and query quota. Independent rebuilds retain unique image IDs and series identities. Compare their normalized inputs with `repro/bench.rb`, then make a separate registration before collecting any new main data.

### Run, stop and resume

For the registered High 02 continuation use the same command and original files. The runner checks the addendum and archived attempts before requesting quota. At the second interruption the next eligible attempt is `attempt-002` for cell 51. It first waits through the regular retry delay, then checks both windows. Keep the original schedule, reservations, receipts, logs and patches in place. The `series` column identifies the schedule and `execution_series` identifies the runner for each selected trial and attempt.

In an open terminal at the registered repository root run the following command only when ready to start collecting data.

```sh
umask 077
export BUNDLE_FROZEN=true
bundle exec ruby bin/run_matrix --main --model gemini-helium-high
```

Repeat that command to resume the same schedule. For concise English logs use `bundle exec ruby bin/run_matrix --main --no-dashboard`. Redirected output, dumb terminals and rendering errors also select text logs. On macOS the foreground supervisor uses `caffeinate -i` when available. Keep the terminal open until exit.

Press **Ctrl+C** once or run `bundle exec ruby bin/run_matrix --stop` in a second terminal. For a custom schedule, supply the same `--schedule PATH`. A stop wakes quota waits and retry delays immediately. An in-flight preflight finishes cleanup. A reserved attempt finishes the solver, any internal critique and revision, grading, artifact writes and CSV export. A stop never schedules a retry. The caller waits for cleanup and release of the schedule lock. Only a clean exit acknowledges **STOPPED SAFELY**. A stopped run needs an explicit restart. A second invocation cannot take over the same lock.

The dashboard counts each cell once at its first valid grade, including scored timeouts and all four browser tickets. Errors, interruptions and retries are shown separately. The mean uses recorded durations of graded cells. Active and quota wait clocks cover this invocation, including quota retry delays in wait time. The agent clock shows elapsed shared budget, never evidence of model activity. Phase names follow observed transitions only. The panel updates at most once per second and counts down quota waits every 30 seconds. No live score or comparative performance is displayed.

The schedule groups six modes within each task and repetition, shuffled with seed 295. Resume checks identity against the task files, profile, image IDs, CLI, model, harness and checker baselines. Every attempt has its own directory. `attempt.json` reserves it. After the worker returns, `saved.json` records the trial ID and SHA-256 digests of the result and any saved patch. A missing receipt, partial write, changed input, duplicate or ambiguous outcome stops execution. Preserve the whole directory and inspect it privately before recovery. Never delete or hand-edit attempts to force a retry.

The agent, internal critic and revision require native subscription OAuth, the pinned CLI and [credit fallback disabled](https://antigravity.google/docs/cli/credits/) via `useG1Credits: false`. The runner removes API-key routes from the solver environment. Independently verify the account's billing settings before live use. Local flags cannot certify the provider's billing. A preflight checks both Gemini remaining percentages and reset times before each new solver attempt. The default reserve is zero. We record usage and reported billing separately. Dollar estimates use the pinned adapter's price registry and stay blank when rates are unavailable. Unknown or stale data stops execution. At zero, wait for the latest exhausted window to reset plus one minute, then recheck both. A confirmed mid-trial interruption preserves the ungraded attempt, its usage and artifacts. After a one-minute delay, check quota again and retry that cell from scratch. An ambiguous throttle stops for investigation. Verifier errors retry only the same archived patch, without another solver or quota call. The shared limit is three retries per cell across restarts. Regrade token columns stay blank in the attempts CSV.

#### If a CLI call fails or times out

For every failed or timed-out solver, critic or revision call, the runner checks `agy usage` again before grading or advancing. Successful calls and verifier-only retries do not trigger this check. Wording never authorizes a quota retry. The [High 02 addendum](docs/protocol-v1.0-high-02-addendum-01.md) records two quota exceptions restricted to the original receipts for cells 16 and 51.

The sandbox records a separate timer notice for each CLI invocation. An ordinary deadline requires that notice, exit 124, the elapsed invocation allowance and clear quota evidence. The CLI can exit silently after initialization or report a structured interruption in the same conversation. A child returning 124 on its own cannot establish expiry.

For [cell 103](docs/protocol-v1.0-high-02-addendum-01.md#cell-103--29-december-2026-utc) the registered receipt authorizes verifier-only recovery. The normal resume command first checks the archive and grades the saved patch in a clean container. No solver, reviewer, revision or quota request runs for that recovery. The first valid grade is final. The next solver is cell 104.

When `agy usage` reports `weekly 0%` with a future reset and `5h disabled` without a reset, the dashboard shows both values. The weekly reset determines when to check again. A disabled window never grants permission to start. Both windows must return positive numeric balances and valid future resets before a new solver starts. Other disabled combinations stop the series. For a failed post-call measurement, inspect the sanitized `probe_error` in the private `timeout_quota.json`.

| Evidence from the failed or timed-out call | What happens next |
| --- | --- |
| The same native diagnostic reports HTTP 429 and `RESOURCE_EXHAUSTED`. A fresh reading verifies both windows and shows at least one at 0% | Preserve the ungraded attempt. Wait for capacity and start the same ticket, mode and repetition from scratch with a fresh 90 minutes, subject to the shared retry limit. |
| Ordinary timeout with both windows positive, no reset crossed and no throttling signal | Grade the available submission. Preserve a partial review without treating it as approval. A technical review failure remains ungraded. |
| A failed call with two positive balances, an isolated signal, conflicting evidence, an expired preflight or an unavailable reading | Stop ungraded. Restarting the command leaves the attempt blocked. |

For an ambiguous stop, preserve the attempt directory. Inspect `timeout_quota.json` and the relevant private log (`agent.log`, `critic.log` or `revision.log`) against the [current rule](docs/protocol-v1.0-high-02-addendum-01.md#evidence-required-for-subsequent-attempts). The receipt in `saved.json` includes a SHA-256 digest of the quota record. Document the evidence and any deviation before continuing. Do not delete attempts, edit receipts or rerun a graded solution. A normal quota wait is safe to interrupt with Ctrl+C and resume later.

### After completing the series

```sh
bundle exec ruby analysis/verify_sessions.rb work/high-02/matrix-runs > work/high-02/sessions.jsonl
bundle exec ruby bin/audit work/high-02/matrix-runs
bundle exec ruby bin/run_matrix --export-only
bundle exec ruby bin/analyze work/high-02/runs.csv
```

Reconcile all attempts and missing measurements. Preserve the bound schedule, protocol archive, all trial directories, both CSVs, session checks, audit and analysis outputs in a private checksummed archive. Store an independent copy before preparing aggregate results. The blind review and its rehearsal belong to stage 2.

The authoritative session data lives in `agent.result.json` and `critic_session.json`. The solver writes the first call to `agent.log` and the revision to `revision.log`. The session verifier exports `solver.events.jsonl`, `critic.events.jsonl` and `revision.events.jsonl` where applicable. It checks every response against the main model, conversation continuity, usage totals, event hashes and the reviewed patch. For a Low pilot, keep the isolated `runs/` directory beside its six-cell `schedule.json` so the verifier can identify the exception. Never mix pilots with the main export.

### Exploratory required checks

The [High 02 measure](docs/protocol-v1.0-high-02-addendum-01.md#exploratory-share-of-required-hidden-checks-passed) describes the share of required hidden checks passed on each ticket. It was added after viewing 15 grades. The aggregate report reads the latest saved `work/high-02/runs.csv` and archived evidence for this registration. It works during collection without stopping the runner, exporting again, rerunning tests or changing any scores.

```sh
bundle exec ruby analysis/required_checks.rb
```

Use the reconciled final export for mode comparisons. Add `--pairs` for per-mode means and paired differences with equal ticket weights, or `--csv` for the private per-cell table on standard output. Keep that table separate from both official CSVs. A blank fraction means the hidden suite was unobserved. The matched sample can differ across comparisons.

### Grading, audit and sensitivity analyses

Run calibration, browser probes, other Docker tests and model inference sequentially. Use the first valid verifier result for every ticket. A technical error before grading permits verification of the same archived patch. A valid zero, partial score or pass is final. Browser delays can affect single grades. `bin/analyze` prints the primary comparison of all 20 tickets and a sensitivity comparison excluding the four Selenium tickets (16 tickets and 48 trials per mode). Both use the same CSV.

The [storage cursor supplement](docs/protocol-v1.0-addendum-01.md) prescribes one additional offline grade only for isolated failures matching the specified UUID signature and source exclusions. Run it after the primary export on the registered installation. For this registration the historical supplement's work paths are relative to `work/high-02/`. Its outputs are separate, and it never changes the primary result. A replication has a different series identity and cannot write results under that registration.

```sh
bundle exec ruby analysis/storage_sensitivity.rb --plan
bundle exec ruby analysis/storage_sensitivity.rb --run
```

The audit starts with the four common checkers on each graded final patch after database migration. Mode 3 regenerates the final DSL and runs Sorbet as well. The three account migration outcomes come from the original hidden checks. A visible failure leaves those checks unrun. The standalone rollout probe in `test/replay_test.rb` is for setup diagnostics only.

For Sorbet, Batch and Hooks the unit of comparison is a submission at two time points. Each voluntary check and early hook keeps its own snapshot and delivery history. The auditor replays the first submission's visible suite and applicable checks as needed. Identical inputs within a trial share a measurement. See `submissions`, `observations`, `first_visible` and `type_changes` in `audit.json`. The independent final scan remains separate. A schema replay for Batch or Hooks requires matching recorded database evidence. Both measurements survive. A score change does not establish resolution of a critic's objection.

To resume an interrupted audit, run the same `bin/audit` command. It reuses completed reports and successful measurements saved in `audit-progress.json`. An input or checksum mismatch stops reuse. Preserve the evidence and investigate before continuing. Never clear a checkpoint to obtain a different result. Review incomplete audits before reporting.

We record guide reads, verification calls, hook events, delivery evidence, later turns and remaining warnings. Hooks revalidate each checker at completion and dispatch. A documentation edit can leave local Ruby lint valid while invalidating a project scan. In modes 3–5, `revision_patch_change` compares verified endpoint patches once per solution after a complete automatic report and another solver turn. Equal patches can hide intermediate work. Missing evidence stays unknown. A delivered warning can remain unresolved for many reasons. We cannot infer intent from a transcript. Test weakening and suppression flags are heuristics. Policy scores depend on confirmed protected changes. A blocked write is recorded separately. A later reconciliation can detect background edits without identifying their author. A stopped turn alone cannot establish that a child conversation has ended.

## Interpretation fixed before the main study

The primary outcome is positive reward under assignment to each mode. A full score is a separate outcome. Report confirmed solutions among 60 scheduled attempts per mode, the number graded and missing, and the mean of task-level mean rewards among observed tasks. Treat missing grades as zero **confirmed successes** for the primary contrasts and their intervals. Show worst-case bounds in both directions. Never put a fabricated numerical reward in the CSV.

Compare each of five arms against the same baseline with an exact two-sided sign-flip test on task differences and Holm adjustment. Resample matched repetitions within tasks and whole tasks separately. Report time ratios on tasks with measured times in both arms. A secondary paired estimate reports Hooks minus Batch outside the Holm family. Exposure, measured transitions and resource counts are descriptive. The study has 20 tasks and three repeats per cell. Small effects can remain undetected. A non-significant result cannot establish equivalence. Model identifiers cannot guarantee stable provider weights. Leave missing prices blank and report tokens and interrupted costs separately.
