# rails-agent-verification-bench

Reproducible verification layers, frozen prompts/skills, hooks, batch scheduler, automated post-handoff auditor, and statistical analyzer for comparing **6 external verification modes** on autonomous AI coding agents solving all **20 Rails Foundation Stage 2 feature tasks** on [`basecamp/fizzy`](https://github.com/basecamp/fizzy) (`8112b3d`).

Built on [`rails/lemans`](https://github.com/rails/lemans) v2 (`2.0.0.rc.1` from git source `df6de103`, `solved` / fractional `reward` grading in a separate clean sandbox).

## Independent study

The [v1.0 protocol](docs/protocol-v1.0.md) fixes the main design before the first trial. The [research plan](docs/research-plan.md) uses one set of 360 scheduled trials for three separate publications. The release numbers below are planned milestones.

On 27 December 2026, after seven graded trials, [addendum 02](docs/protocol-v1.0-addendum-02.md) recorded a critic input failure and authorized one fresh attempt for the ungraded eighth trial. The original registration and grades are preserved. Use the amended release for new replications.

| Release | Question | Evidence |
|---|---|---|
| v1.0 | Which verification workflows help the agent solve tickets, and at what cost? | The six-mode benchmark, session checks, automated audit and statistical analysis |
| v2.0 | Which defects escape passing tests? | Masked Codex reviews of archived submissions, 60 repeat reviews and independently verified findings |
| v3.0 (optional) | How reliable are the reviewers? | The same 60 control cases, 24 human readings and any available additional reviewer |

Publish v1.0 once the main results are audited and locked. The [blind review workflow](analysis/blind_review/README.md) and its rehearsal start in stage 2. Choose any additional subscription-backed reviewer at the start of stage 3. Later stages reuse the saved patches and leave earlier scores unchanged.

## Runtime

All six modes use **Gemini Helium High** through Antigravity CLI 1.6.1 and the Lemans Antigravity adapter. [Google documents High as the default thinking level for Helium](https://antigravity.google/docs/models/#gemini-helium). We pass `--model gemini-helium-high` explicitly to the solver, the independent critic and any revision. The runner rejects other models for the main series. The hooks in `modes/hooks/` implement the CLI events `PreToolUse`, `PostToolUse` and `PreInvocation`.

The adapter, hook protocol, transcript measurements and budget accounting depend on this CLI and the exact Lemans revision. Keep work/ private. It contains upstream benchmark material, model transcripts, checkpoints and local findings.

## The 6 verification modes

| # | Mode | Mechanism |
|---|------|-----------|
| 1 | `mode1-baseline` | Visible `bin/rails test` only, minimal `AGENTS.md`. |
| 2 | `mode2-skills` | Baseline + 2 frozen stratum-level Rails 8 `SKILL.md` guides (`modes/skills/`). |
| 3 | `mode3-sorbet` | Baseline + pre-generated Tapioca RBIs and `bin/verify` running `srb tc` (covers `saas/` in `fizzy-verify-billing`). |
| 4 | `mode4-batch` | Baseline + `bin/verify` running `database_consistency`, `ArchSpec 1.2.2`, behavioral `RuboCop-Rails` (no `Style`/`Layout`), and `Brakeman`. |
| 5 | `mode5-hooks` | Baseline + `agy` `PreToolUse` write guard on protected configs and `PostToolUse` → `PreInvocation` per-file diagnostics (60 s hang guard) with delivery-ID tracking and pre-fix snapshots. |
| 6 | `mode6-critic` | Baseline + fresh diff-only critic session at handoff (75 min cutoff inside shared 90 min timeout) and at most one revision pass. |

## Quick start

Use a fresh clone for an independent replication. Steps 1–4 require no provider account and make no model calls. The Docker build needs internet access. Run the commands from the repository root unless a step says otherwise.

### 1. Clone and verify the frozen sources

Use Git, curl, tar, a C toolchain, host Ruby **4.0.10** and Bundler **4.0.20**. The validated host is Apple Silicon. For the Docker steps use a **Linux ARM64** engine with Docker Buildx and Bake. The image uses Ruby **3.4.8**. Allow room for several GB of downloads, intermediate layers and test containers. Start in an empty parent directory.

```sh
git clone https://github.com/ablzh/rails-agent-verification-bench.git
cd rails-agent-verification-bench
git switch --detach protocol-v1.0-addendum-02
ruby -v
bundle -v
ruby repro/check.rb
```

The annotated tag `protocol-v1.0-addendum-02` includes the corrected critic transport. The original `protocol-v1.0` tag remains at `8b34658` with Gemini Helium High, the [Batch replay rule](docs/protocol-v1.0.md#database-dependent-batch-alerts) and [individual warning outcomes](docs/protocol-v1.0.md#individual-warnings). The previous High registration at `a0a920d` is preserved as `protocol-v1.0-before-finding-fix`. The earlier Extra High and first published registrations remain available as `protocol-v1.0-before-high` and `protocol-v1.0-original`.

Preserve older checkouts and schedules. Use a fresh clone or a separate checkout of the revised tag for replication. Compare the tag object ID and checksum list digest with the ones provided by the study author. [The source check](repro/check.rb) verifies the checksum list against the tag message, checks the files and rejects missing or extra measured inputs.

```sh
git rev-parse protocol-v1.0-addendum-02
shasum -a 256 docs/protocol-v1.0-addendum-02.sha256
shasum -a 256 -c docs/protocol-v1.0-addendum-02.sha256
```

Each list covers its own checkout. Verify the original list `docs/protocol-v1.0.sha256` in a separate checkout of `protocol-v1.0`.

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
  for suite in smoke pipeline guards control dashboard critic timeout_quota browser_evidence audit storage_sensitivity matrix; do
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
bundle exec ruby repro/build.rb ../ai-evals
```

Expect `linux/arm64`. The [proxy check](repro/proxy.rb) verifies the existing Lemans allowlist proxy or builds it from a pinned Ruby Alpine image if absent. Run it before the lifecycle test so Lemans finds the expected local image.

The [builder](repro/build.rb) uses `docker buildx bake --pull --no-cache --load` for both variants. It assembles the original app, verification and runtime layers in a temporary directory. Only the two final benchmark images are loaded. The build refuses to replace existing tags. To repeat it, pass a new local image prefix as the second argument and use that prefix in the image names below.

The original installer follows the latest release. The builder downloads [Google's Linux ARM64 archive for agy 1.6.1](https://storage.googleapis.com/antigravity-public/antigravity-cli/1.6.1-5833254750781440/linux-arm/cli_linux_arm64.tar.gz) and checks both the archive and the unpacked binary before execution. The binary must match `versions.yml`. Set `AGY_ARCHIVE` to an absolute path to that exact tarball to use a private copy. A failed download or hash check stops the build. Never substitute another CLI release or relax a checksum.

The Ruby base image is pinned by digest. The build checks the Debian package inventory including Chromium and its driver, the Fizzy Git tree, the verification lockfile and installed gem versions against the original images. If the Debian mirror has moved on, retry with `REPRO_SNAPSHOT=1` to use signed Debian snapshots from 21 December 2026. External sources may disappear. Keep a private copy of your validated images.

Tapioca can attribute two shared extensions of `Process` and `ActiveJob` to different gems across builds. A [build-only check](repro/sorbet.rb) restores their original placement and verifies the complete reusable Sorbet tree for each variant before type checking. No task-specific DSL files are reused. A difference elsewhere fails the build. Docker may also flag the upstream billing fixture's `STRIPE_WEBHOOK_SECRET` variable. Its value is a fixed development placeholder. Do not supply a real Stripe secret.

### 4. Prepare the tasks and run the Docker checks

```sh
bundle exec ruby bin/setup_bench --ai-evals ../ai-evals \
  --base-image fizzy-replica-base:v1 --billing-image fizzy-replica-billing:v1
bundle exec ruby bin/prepare_checks
bundle exec ruby repro/bench.rb
bundle exec ruby test/runtime_test.rb
bundle exec ruby test/neutrality_test.rb
bundle exec ruby test/lifecycle_test.rb
bundle exec ruby test/replay_test.rb
bundle exec ruby test/browser_test.rb
bundle exec ruby bin/calibrate work/calibration-ready
bundle exec ruby bin/readiness --calibration work/calibration-ready
```

Run these sequentially and stop on any error. The lifecycle probe tests a blocked destination through the allowlist. Calibration uses the empty and reference patches without model inference. Expect 20 valid empty submissions, 20 full-credit references and 179 passing checks on the references. For a build interrupted after one variant was loaded, repeat step 3 with a new prefix. Preserve any already prepared directories and choose fresh paths when repeating setup and calibration.

The [prepared bench check](repro/bench.rb) compares the tasks, grading files, settings, Lemans code, harness and checker findings to a single SHA-256 derived from the revised v1 environment. It first validates each baseline against its own task and image. For cross-machine comparison it omits the local image and baseline IDs and sorts findings while retaining duplicates. It reads no trial results and writes no schedule.

A rebuild creates an independent environment. Image IDs can differ even when all the version and content checks pass. Keep each schedule with its own image IDs, host Ruby, baselines and results. Never rebind a frozen schedule to replacement images. A stable cloud model name cannot guarantee identical responses.

### Keep a private image backup

Archive the two runtime images by the immutable IDs in your prepared bench. Choose a new directory under ignored `work/`. The command saves the images and their ID list with checksums. It does not export running containers, host volumes, OAuth files or trial directories.

```sh
bundle exec ruby repro/archive.rb work/bench-ready work/replica-images-v1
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
  fizzy-replica-base:v1 agy login --no-browser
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
bundle exec ruby bin/run_matrix --pilot ft-card-reactions --output work/pilot-ready --dry-run
bundle exec ruby bin/run_matrix --pilot ft-card-reactions --output work/pilot-ready
bundle exec ruby analysis/verify_sessions.rb work/pilot-ready/runs > work/pilot-ready/sessions.jsonl
bundle exec ruby bin/audit work/pilot-ready/runs
bundle exec ruby bin/run_matrix --pilot ft-card-reactions --output work/pilot-ready --export-only
bundle exec ruby bin/analyze --pilot work/pilot-ready/runs.csv
bundle exec ruby bin/readiness --calibration work/calibration-ready --pilot work/pilot-ready
```

For an isolated lower-effort infrastructure test, add `--model gemini-helium-low` to **each** `bin/run_matrix --pilot` command, including dry run, resume and export. Use a separate output directory. A TTY shows six pilot cells with one repetition. Stop with Ctrl+C or `bundle exec ruby bin/run_matrix --stop --schedule <pilot-dir>/schedule.json`. This exercises the control flow and evidence collection. It cannot establish timing, resource use or behavior for the fixed main model, `gemini-helium-high`.

Run the live dashboard directly in the terminal. On macOS, wrapping the command in `/usr/bin/script` can leave its inner terminal at the original size after resizing. This can hide unchanged rows. Scroll to the bottom to see the live frame. For a persistent text log use `--no-dashboard` with output redirection.

Changes under `bin/` or `lib/` change the series identity. Preserve the earlier pilot with its original revision. Before starting v1, recheck the pinned image and CLI, the OAuth and quota preflight inside the sandbox, the Docker lifecycle and browser probes, and the existing calibration with `bin/readiness --calibration`. Repeat calibration if the calibration inputs no longer match. Use a **new** output directory for a separately authorized six-mode technical pilot and repeat the pilot session checks, audit, export, pilot analysis and readiness check above. Never relabel previous trials.

The controls require 20 scored empty patches at zero and 20 full-credit reference patches with all 179 hidden checks passing. A visible failure legitimately short-circuits hidden tests. A missing verifier or incomplete inventory after a visible pass invalidates grading. The pilot has one six-mode block in an independent directory. Its scores never enter the main comparison.

The critic receives the ticket and complete proposed patch in a new sandbox. The transport uses agy's stream-JSON input, one user event per part. Each payload is at most 128,000 UTF-8 bytes. For larger reviews the same conversation receives ordered parts and is told to defer its verdict until the last one. All responses count towards the shared budget. Transcript checks require the full prompt, the requested model and zero tool calls. The initial session gets at most 75 minutes. The overall 90-minute budget includes the review and a single possible revision. Critic failures remain ungraded. Empty patches skip review. The audit grades a different draft separately. It verifies the SHA-256 of the archived draft before reusing the primary grade for an identical submission. The agent and reviewer have separate native usage records, and the main result includes both.

## Main study

### Resuming the registered study after trial 008

This section applies only to the [registered continuation](docs/protocol-v1.0-addendum-02.json). Independent replications start with the corrected transport and their own series ID. The critic sees reversible ASCII notation for Unicode Private Use characters. The delivery check compares every complete message in order. The archived patch and verifier input stay byte-identical.

Keep the original `work/schedule.json`, private protocol files, `work/incident-008/evidence.sha256` and all eight attempts in place. Skip the initialization below. The following command checks the saved state without calling the provider or running a trial.

```sh
bundle exec ruby bin/run_matrix --dry-run --no-quota-check --model gemini-helium-high
```

Before the retry, expect seven graded cells, 353 pending and `Next attempt: 2 (critic_transport)` for `r1__ft-i18n-support__mode6-critic`. Use the normal [run command](#run-stop-and-resume) to continue. The historical error remains visible. The runner checks the private inventory, starts a fresh solver and keeps the ungraded record and its usage. A second incomplete review stops the run. Never delete the failed attempt.

The primary CSV retains the original schedule ID in `series`. Both CSVs include `execution_series` for the harness that produced each recorded result or attempt. Only attempt 001 of the first eight cells uses the original identity. The amended identity applies to the retry and subsequent work. The exports, history and storage sensitivity checks enforce this boundary.

### Before the first main result

If you already have the revised bound schedule and private protocol archive, preserve them and skip this one-time initialization. Changes to the harness produce a new series ID. Never edit or rebind an existing schedule. The pre-revision series, supplement, controls and pilots remain historical records with their original identities.

Use the following procedure only after separate authorization. Start with a clean committed revision. The archive excludes the generated protocol JSON and checksum lists to avoid circular references. Archive that revision privately, including this analysis plan, `docs/research-plan.md`, `bin/analyze`, the blind rubric, schema, evidence rules and seed-295 selection code. The following one-time offline commands create the initial schedule and preserve the controls without reading any trials. Keep the files under `work/` private.

```sh
bundle exec ruby bin/run_matrix --dry-run --no-quota-check
bundle exec ruby -r./lib/series -e '
  path = "work/schedule.json"
  File.open(path + ".lock", "a") do |lock|
    abort "Schedule in use" unless lock.flock(File::LOCK_EX | File::LOCK_NB)
    plan = Results.read(path)
    abort "Expected a new study" if plan["pilot"] || plan["inputs"] || plan["total"] != 360
    Series.bind!(plan, path, Lemans::Config.load_file("work/bench-ready"), "work/matrix-runs")
  end
'
git rev-parse HEAD > work/protocol-revision.txt
git archive --format=tar HEAD -- . ':(exclude)docs/protocol-v1.0.json' \
  ':(exclude)docs/protocol-v1.0*.sha256' > work/protocol.tar
bundle exec ruby -r./analysis/blind_review/batch -e '
  plan = JSON.parse(File.read("work/schedule.json"))
  roles = BlindReview.assignment(plan, "main")
  controls = roles.select { |_, r| r.include?("repeat") }
  human = roles.select { |_, r| r.include?("human") }
  abort unless controls.size == 60 && human.size == 24 && (human.keys - controls.keys).empty?
  File.open("work/controls.json", "wx", 0600) { |f| f.write(JSON.generate(controls)) }
'
shasum -a 256 work/protocol.tar work/protocol-revision.txt work/controls.json > work/protocol.sha256
```

### Run, stop and resume

Run `bundle exec ruby bin/run_matrix --main` in an open terminal. Repeat that command to resume the same schedule. For concise English logs use `bundle exec ruby bin/run_matrix --main --no-dashboard`. Redirected output, dumb terminals and rendering errors also select text logs. On macOS the foreground supervisor uses `caffeinate -i` when available. Keep the terminal open until exit.

Press **Ctrl+C** once or run `bundle exec ruby bin/run_matrix --stop` in a second terminal. For a custom schedule, supply the same `--schedule PATH`. A stop wakes quota waits and retry delays immediately. An in-flight preflight finishes cleanup. A reserved attempt finishes the solver, any internal critique and revision, grading, artifact writes and CSV export. A stop never schedules a retry. The caller waits for cleanup and release of the schedule lock. Only a clean exit acknowledges **STOPPED SAFELY**. A stopped run needs an explicit restart. A second invocation cannot take over the same lock.

The dashboard counts each cell once at its first valid grade, including scored timeouts and all four browser tickets. Errors, interruptions and retries are shown separately. The mean uses recorded durations of graded cells. Active and quota wait clocks cover this invocation, including quota retry delays in wait time. The agent clock shows elapsed shared budget, never evidence of model activity. Phase names follow observed transitions only. The panel updates at most once per second and counts down quota waits every 30 seconds. No live score or comparative performance is displayed.

The schedule groups six modes within each task and repetition, shuffled with seed 295. Resume checks identity against the task files, profile, image IDs, CLI, model, harness and checker baselines. Every attempt has its own directory. `attempt.json` reserves it. After the worker returns, `saved.json` records the trial ID and SHA-256 digests of the result and any saved patch. A missing receipt, partial write, changed input, duplicate or ambiguous outcome stops execution. Preserve the whole directory and inspect it privately before recovery. Never delete or hand-edit attempts to force a retry.

The agent, internal critic and revision require native subscription OAuth, the pinned CLI and [credit fallback disabled](https://antigravity.google/docs/cli/credits/) via `useG1Credits: false`. The runner removes API-key routes from the solver environment. Independently verify the account's billing settings before live use. Local flags cannot certify the provider's billing. A preflight checks both Gemini remaining percentages and reset times before each new solver attempt. The default reserve is zero. We record usage and reported billing separately. Dollar estimates use the pinned adapter's price registry and stay blank when rates are unavailable. Unknown or stale data stops execution. At zero, wait for the latest exhausted window to reset plus one minute, then recheck both. An explicit mid-trial quota rejection keeps available usage and artifacts ungraded. After a one-minute delay, check quota again and retry that cell from scratch. An ambiguous throttle stops for investigation. Verifier errors retry only the same archived patch, without another solver or quota call. The shared limit is three retries per cell across restarts. Regrade token columns stay blank in the attempts CSV.

#### If a timeout occurs

The runner checks `agy usage` once more for each solver, critic or revision timeout, before grading or moving to the next phase. Successful calls and verifier-only retries do not trigger this check.

| What the runner sees at the deadline | What happens next |
| --- | --- |
| Explicit CLI exhaustion diagnostic and at least one empty quota window | Preserve the ungraded attempt. Wait for capacity and start the same ticket, mode and repetition from scratch with a fresh 90 minutes, subject to the shared retry limit. |
| Ordinary timeout with both windows positive, no reset crossed and no throttling signal | Keep the existing deadline and grading rules. A critic failure remains ungraded. |
| Zero balance alone, an unavailable reading, a possible reset or other inconclusive evidence | Stop ungraded. Restarting the command leaves the attempt blocked. |

For an ambiguous stop, preserve the attempt directory. Inspect `timeout_quota.json` and the relevant private log (`agent.log`, `critic.log` or `revision.log`) against the [protocol](docs/protocol-v1.0.md#quota-at-a-deadline). The receipt in `saved.json` includes a SHA-256 digest of the timeout record. Document the evidence and any deviation before continuing. Do not delete attempts, edit receipts or rerun a graded solution. A normal quota wait is safe to interrupt with Ctrl+C and resume later.

### After completing the series

```sh
bundle exec ruby analysis/verify_sessions.rb work/matrix-runs > work/sessions.jsonl
bundle exec ruby bin/audit work/matrix-runs
bundle exec ruby bin/run_matrix --export-only
bundle exec ruby bin/analyze work/runs.csv
```

Reconcile all attempts and missing measurements. Preserve the bound schedule, protocol archive, all trial directories, both CSVs, session checks, audit and analysis outputs in a private checksummed archive. Store an independent copy before preparing aggregate results. The blind review and its rehearsal belong to stage 2.

The authoritative session data lives in `agent.result.json` and `critic_session.json`. The solver writes the first call to `agent.log` and the revision to `revision.log`. The session verifier exports `solver.events.jsonl`, `critic.events.jsonl` and `revision.events.jsonl` where applicable. It checks every response against the main model, conversation continuity, usage totals, event hashes and the reviewed patch. For a Low pilot, keep the isolated `runs/` directory beside its six-cell `schedule.json` so the verifier can identify the exception. Never mix pilots with the main export.

### Grading, audit and sensitivity analyses

Run calibration, browser probes, other Docker tests and model inference sequentially. Use the first valid verifier result for every ticket. A technical error before grading permits verification of the same archived patch. A valid zero, partial score or pass is final. Browser delays can affect single grades. `bin/analyze` prints the primary comparison of all 20 tickets and a sensitivity comparison excluding the four Selenium tickets (16 tickets and 48 trials per mode). Both use the same CSV.

The [storage cursor supplement](docs/protocol-v1.0-addendum-01.md) prescribes one additional offline grade only for isolated failures matching the specified UUID signature and source exclusions. Run it after the primary export on the registered installation. Its outputs are separate, and it never changes the primary result. A replication has a different series identity and cannot write results under that registration.

```sh
bundle exec ruby analysis/storage_sensitivity.rb --plan
bundle exec ruby analysis/storage_sensitivity.rb --run
```

The audit starts with the four common checkers on each graded final patch after database migration. Mode 3 regenerates the final DSL and runs Sorbet as well. The three account migration outcomes come from the original hidden checks. A visible failure leaves those checks unrun. The standalone rollout probe in `test/replay_test.rb` is for setup diagnostics only.

The audit verifies each snapshot digest, runs the visible suite on distinct pre-fix patches and reproduces only the checks that raised alerts. The same patch in the same trial and execution context can reuse a measurement. Hook and batch results stay separate. Each event still requires its own delivery evidence and a match for all reported findings. The beyond-green subset requires passing visible tests before the fix, a resolved finding and a positive final score. A prose objection needs human review even after a score increase.

For Hooks, Batch and Sorbet, read the [individual warning outcomes](docs/protocol-v1.0.md#individual-warnings) in `audit.json` under `interventions`. Use `finding_cleared` for the specific warning, `checker_clean` for the issuing tool and `trial_solved` for the benchmark outcome. For example, a corrected association and an unrelated unused variable can give `true`, `false`, `true`. Keep unknown clearance separate from a warning that persisted. Use `runs.csv` for trial comparisons.

For Batch, a missing Database Consistency alert can reflect how Rails prepared the test database. The [protocol](docs/protocol-v1.0.md#database-dependent-batch-alerts) specifies when the auditor can check the same draft and submission using the test schema. The `database_replays` field preserves the migration observation, trigger and available schema measurements. Retain `agent.result.json` with the checkpoint. This diagnostic leaves grades and the uniform final scans unchanged.

To resume an interrupted audit, run the same `bin/audit` command. It reuses completed reports and successful measurements saved in `audit-progress.json`. An input or checksum mismatch stops reuse. Preserve the evidence and investigate before continuing. Never clear a checkpoint to obtain a different result. Review incomplete audits before reporting.

We record successful guide reads, verification calls, hook events, delivery evidence, subsequent edits and remaining warnings. Missing evidence stays unknown. A delivered warning can remain unresolved for many reasons. We cannot infer intent from a transcript. Test weakening and suppression flags are heuristics. Policy scores depend on protected paths and recorded blocks. The hooks cover configured file calls and synchronous shell changes to selected Ruby files. Unobserved or asynchronous edits can escape detection.

## Interpretation fixed before the main study

The primary outcome is positive reward under assignment to each mode. A full score is a separate outcome. Report confirmed solutions among 60 scheduled attempts per mode, the number graded and missing, and the mean of task-level mean rewards among observed tasks. Treat missing grades as zero **confirmed successes** for the primary contrasts and their intervals. Show worst-case bounds in both directions. Never put a fabricated numerical reward in the CSV.

Compare each of five arms against the same baseline with an exact two-sided sign-flip test on task differences and Holm adjustment. Resample matched repetitions within tasks and whole tasks separately. Report time ratios on tasks with measured times in both arms. Skill usage, hook receipt and fixes are descriptive. The study has 20 tasks and three repeats per cell. Small effects can remain undetected. A non-significant result cannot establish equivalence. Model identifiers cannot guarantee stable provider weights. Leave missing prices blank and report tokens and interrupted costs separately.
