# rails-agent-verification-bench

Reproducible verification layers, frozen prompts/skills, hooks, batch scheduler, automated post-handoff auditor, and statistical analyzer for comparing **6 external verification modes** on autonomous AI coding agents solving all **20 Rails Foundation Stage 2 feature tasks** on [`basecamp/fizzy`](https://github.com/basecamp/fizzy) (`8112b3d`).

Built on [`rails/lemans`](https://github.com/rails/lemans) v2 (`2.0.0.rc.1` from git source `df6de103`, `solved` / fractional `reward` grading in a separate clean sandbox).

## Independent study

The [research plan](docs/research-plan.md) uses one set of 360 scheduled trials for three separate publications. The release numbers below are planned milestones.

| Release | Question | Evidence |
|---|---|---|
| v1.0 | Which verification workflows help the agent solve tickets, and at what cost? | The six-mode benchmark, session checks, automated audit and statistical analysis |
| v2.0 | Which defects escape passing tests? | Masked Codex reviews of archived submissions, 60 repeat reviews and independently verified findings |
| v3.0 (optional) | How reliable are the reviewers? | The same 60 control cases, 24 human readings and any available additional reviewer |

Publish v1.0 once the main results are audited and locked. The [blind review workflow](analysis/blind_review/README.md) and its rehearsal start in stage 2. Choose any additional subscription-backed reviewer at the start of stage 3. Later stages reuse the saved patches and leave earlier scores unchanged.

## Runtime

The primary benchmark runs use **`agy` 1.6.1 (Antigravity CLI)** with **`gemini-helium-xhigh`** (`Gemini Helium`, Extra High) via `lemans`'s Antigravity adapter, and `modes/hooks/` implements the `agy` lifecycle hook contract (`PreToolUse`, `PostToolUse`, `PreInvocation`).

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
ruby -v
bundle -v
ruby repro/check.rb
```

Use a checkout containing `repro/` and the `protocol-v1.0` tag. A shallow clone may need `git fetch origin tag protocol-v1.0`. [The tag](https://github.com/ablzh/rails-agent-verification-bench/tree/protocol-v1.0) preserves the original [protocol](docs/protocol-v1.0.md) and README. The installation instructions on this branch were added later. `repro/check.rb` verifies all 13 original checksums against the tagged files, including the original README. It also checks the current protocol documents and measured sources. To run `shasum -a 256 -c docs/protocol-v1.0.sha256` directly, use a checkout of the tag.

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
  for suite in smoke pipeline guards control dashboard critic browser_evidence matrix; do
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

The [prepared bench check](repro/bench.rb) compares the tasks, grading files, settings, Lemans code, harness and checker findings to a single SHA-256 derived from the original v1 environment after the freeze. It first validates each baseline against its own task and image. For cross-machine comparison it omits the local image and baseline IDs and sorts findings while retaining duplicates. It reads no trial results and writes no schedule.

A rebuild creates an independent environment. Image IDs can differ even when all the version and content checks pass. Keep each schedule with its own image IDs, host Ruby, baselines and results. Never rebind a frozen schedule to replacement images. A stable cloud model name cannot guarantee identical responses.

### Keep a private image backup

Archive the two runtime images by the immutable IDs in your prepared bench. Choose a new directory under ignored `work/`. The command saves the images and their ID list with checksums. It does not export running containers, host volumes, OAuth files or trial directories.

```sh
bundle exec ruby repro/archive.rb work/bench-ready work/replica-images-v1
(cd work/replica-images-v1 && shasum -a 256 -c SHA256SUMS)
```

Keep a separate private copy of the archive and checksums. Restore only from a trusted archive on a compatible engine. Verify the checksums first, then use `docker image load -i work/replica-images-v1/images.tar` and check the IDs in `images.txt` with `docker image inspect`. Preserve the original bench separately. The archive contains third-party software. Review the applicable licenses before any redistribution.

## Subscription auth for `agy` inside Docker (no API key needed)

Only the live pilot and main trials need your own Antigravity subscription with access to the selected model. The main study requires **`gemini-helium-xhigh`** and quota in both windows. On macOS the desktop login uses Keychain. Create the Linux OAuth file once with the verified runtime image. Keep it outside the repository.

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

For an isolated lower-effort infrastructure test, add `--model gemini-helium-low` to **each** `bin/run_matrix --pilot` command, including dry run, resume and export. Use a separate output directory. A TTY shows six pilot cells with one repetition. Stop with Ctrl+C or `bundle exec ruby bin/run_matrix --stop --schedule <pilot-dir>/schedule.json`. This exercises the control flow and evidence collection. It cannot establish timing, resource use or behavior for the fixed main model, `gemini-helium-xhigh`.

Run the live dashboard directly in the terminal. On macOS, wrapping the command in `/usr/bin/script` can leave its inner terminal at the original size after resizing. This can hide unchanged rows. Scroll to the bottom to see the live frame. For a persistent text log use `--no-dashboard` with output redirection.

Changes under `bin/` or `lib/` change the series identity. Preserve the earlier pilot with its original revision. Before starting v1, recheck the pinned image and CLI, the OAuth and quota preflight inside the sandbox, the Docker lifecycle and browser probes, and the existing calibration with `bin/readiness --calibration`. Repeat calibration if the calibration inputs no longer match. Use a **new** output directory for a separately authorized six-mode technical pilot and repeat the pilot session checks, audit, export, pilot analysis and readiness check above. Never relabel previous trials.

The controls require 20 scored empty patches at zero and 20 full-credit reference patches with all 179 hidden checks passing. A visible failure legitimately short-circuits hidden tests. A missing verifier or incomplete inventory after a visible pass invalidates grading. The pilot has one six-mode block in an independent directory. Its scores never enter the main comparison.

The critic receives the ticket and complete proposed patch in a new sandbox. The transport uses agy's stream-JSON input, one user event per part. Each payload is at most 128,000 UTF-8 bytes. For larger reviews the same conversation receives ordered parts and is told to defer its verdict until the last one. All responses count towards the shared budget. Transcript checks require the full prompt, the requested model and zero tool calls. The initial session gets at most 75 minutes. The overall 90-minute budget includes the review and a single possible revision. Critic failures remain ungraded. Empty patches skip review. The original patch and revised patch are graded separately for the audit. The agent and reviewer have separate native usage records, and the main result includes both.

## Main study

### Before the first main result

If you already have a frozen schedule and private protocol archive, preserve them and skip this one-time initialization.

Use the following procedure only after separate authorization. Start with a clean committed revision. Archive that revision privately, including this analysis plan, `docs/research-plan.md`, `bin/analyze`, the blind rubric, schema, evidence rules and seed-295 selection code. The following one-time offline commands create the initial schedule and preserve the controls without reading any trials. Keep the files under `work/` private.

```sh
bundle exec ruby bin/run_matrix --dry-run --no-quota-check
git rev-parse HEAD > work/protocol-revision.txt
git archive --format=tar HEAD > work/protocol.tar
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

The dashboard counts unique cells with a first grade, including scored timeouts and provisional browser results. Confirmed grades follow the CSV inclusion rule. Audit pending counts Selenium cells awaiting their second grade. Unconfirmed covers disagreement or unavailable confirmation. The mean uses recorded durations of first-graded cells. Active and quota wait clocks cover this invocation, including quota retry delays in wait time. The agent clock shows elapsed shared budget, never evidence of model activity. Phase names follow observed transitions only. The panel updates at most once per second and counts down quota waits every 30 seconds. No live score or comparative performance is displayed.

The schedule groups six modes within each task and repetition, shuffled with seed 295. Resume checks identity against the task files, profile, image IDs, CLI, model, harness and checker baselines. Every attempt has its own directory. `attempt.json` reserves it. After the worker returns, `saved.json` records the trial ID and SHA-256 digests of the result and any saved patch. A missing receipt, partial write, changed input, duplicate or ambiguous outcome stops execution. Preserve the whole directory and inspect it privately before recovery. Never delete or hand-edit attempts to force a retry.

The agent, internal critic and revision require native subscription OAuth, the pinned CLI and [credit fallback disabled](https://antigravity.google/docs/cli/credits/) via `useG1Credits: false`. The runner removes API-key routes from the solver environment. Independently verify the account's billing settings before live use. Local flags cannot certify the provider's billing. A preflight checks both Gemini remaining percentages and reset times before each new solver attempt. The default reserve is zero. Unknown or stale data stops execution. At zero, wait for the latest exhausted window to reset plus one minute, then recheck both. An explicit mid-trial quota rejection keeps available usage and artifacts ungraded. After a one-minute delay, check quota again and retry that cell from scratch. An ambiguous throttle stops for investigation. Verifier errors retry only the same archived patch, without another solver or quota call. The shared limit is three retries per cell across restarts. Regrade token columns stay blank in the attempts CSV.

### After completing the series

```sh
bundle exec ruby analysis/verify_sessions.rb work/matrix-runs > work/sessions.jsonl
bundle exec ruby bin/audit work/matrix-runs
bundle exec ruby bin/run_matrix --export-only
bundle exec ruby bin/analyze work/runs.csv
```

Reconcile all attempts and missing measurements. Preserve the bound schedule, protocol archive, all trial directories, both CSVs, session checks, audit and analysis outputs in a private checksummed archive. Store an independent copy before preparing aggregate results. The blind review and its rehearsal belong to stage 2.

The authoritative session data lives in `agent.result.json` and `critic_session.json`. The solver writes the first call to `agent.log` and the revision to `revision.log`. The session verifier exports `solver.events.jsonl`, `critic.events.jsonl` and `revision.events.jsonl` where applicable. It checks every response model, conversation continuity, usage totals, event hashes and the reviewed patch.

Run calibration, browser probes, other Docker tests and model inference sequentially. The four Selenium tasks showed intermittent failures on known reference patches. Their grades are provisional until audit. For **every** submission on those tasks, audit runs the full visible and hidden grading path once more in a fresh sandbox. The audit checkpoints the measured second grade in `repeat_grade.json` with the trial ID and patch digest so a later audit failure cannot resample it. The primary analysis requires agreement on visible status, individual check results and reward. Report disagreements and missing confirmations as ungraded, keeping both observed rewards in the CSV. Do not choose the higher score or retry the solver. The two recorded grades also support a sensitivity analysis using first grades only. A technical pilot on a single task cannot measure failure rates across all tasks.

The audit checks the final patch on a newly prepared task, migrates the DB, and reruns the four common checkers. For account rollout it separately runs the three upstream live-data checks. Type mode also regenerates the final DSL and reruns Sorbet. The audit replays each distinct pre-fix snapshot against visible tests, verifies its digest and looks for proof of delivery. It independently reruns the checker on each pre-fix snapshot and requires a match for every reported finding. A non-reproducible alert marks the audit incomplete. The beyond-green subset requires green visible tests beforehand and a resolved finding with a positive final score. Unknown evidence stays unknown. Prose objections require human review even when scores improve. Test weakening and suppression flags are heuristics. Policy scores depend on protected paths and recorded blocks, and stay blank without evidence. The hooks cover configured file calls and synchronous shell changes to selected Ruby files. Unobserved or asynchronous edits can escape detection.

## Interpretation fixed before the main study

The primary outcome is positive reward under assignment to each mode. A full score is a separate outcome. Report confirmed solutions among 60 scheduled attempts per mode, the number graded and missing, and the mean of task-level mean rewards among observed tasks. Treat missing grades as zero **confirmed successes** for the primary contrasts and their intervals. Show worst-case bounds in both directions. Never put a fabricated numerical reward in the CSV.

Compare each of five arms against the same baseline with an exact two-sided sign-flip test on task differences and Holm adjustment. Resample matched repetitions within tasks and whole tasks separately. Report time ratios on tasks with measured times in both arms. Skill usage, hook receipt and fixes are descriptive. The study has 20 tasks and three repeats per cell. Small effects can remain undetected. A non-significant result cannot establish equivalence. Model identifiers cannot guarantee stable provider weights. Leave missing prices blank and report tokens and interrupted costs separately.
