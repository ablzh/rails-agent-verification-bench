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

## Local prerequisites

Use an ARM64 Docker engine, Bundler and a modern Ruby on the host. The validated host uses Ruby 4.0.10. The images use Ruby 3.4.8. Pin the adjacent ai-evals checkout to the full commit in versions.yml. Keep the provider subscription in a private file and leave all benchmark and credential files out of source control.

```sh
bundle check
ruby bin/freeze_manifest --verify
ruby test/smoke_test.rb
ruby test/pipeline_test.rb
ruby test/guards_test.rb
ruby test/control_test.rb
ruby test/dashboard_test.rb --preview
ruby test/critic_test.rb
ruby test/browser_evidence_test.rb
ruby test/matrix_test.rb
ruby bin/analyze --self-test
```

The stage 1 controller tests run in temporary directories with simulated quota, trials and child processes. The preview uses invented progress. Neither requires a prepared bench, Docker or an account.

## Building the Docker verification layers

External repos (`basecamp/fizzy` and `rails/ai-evals`) are intentionally **not vendored** here (respecting licenses and the `rails/ai-evals` benchmark canary).

```sh
# 0. On Apple Silicon (linux/arm64), build native Fizzy base & billing bases from ../ai-evals:
docker build --load -t fizzy-base:8112b3d ../ai-evals/docker/fizzy
sed -e 's|^FROM .*|FROM fizzy-base:8112b3d|' -e '/apt-get/,/archives/d' \
  ../ai-evals/tasks/ft-saas-billing/environment/Dockerfile | \
  DOCKER_BUILDKIT=0 docker build -f - -t fizzy-billing-base:8112b3d \
  ../ai-evals/tasks/ft-saas-billing/environment

# 1. Base verification image (19 standard Fizzy tasks)
DOCKER_BUILDKIT=0 docker build -f docker/Dockerfile.verify \
  --build-arg BASE_IMAGE=fizzy-base:8112b3d \
  --build-arg BASE_GEMFILE=Gemfile \
  --build-arg SORBET_INCLUDE_SAAS=false \
  -t fizzy-verify-base:8112b3d .

# 2. SaaS billing verification image (ft-saas-billing; Sorbet covers saas/)
DOCKER_BUILDKIT=0 docker build -f docker/Dockerfile.verify \
  --build-arg BASE_IMAGE=fizzy-billing-base:8112b3d \
  --build-arg BASE_GEMFILE=Gemfile.saas \
  --build-arg SORBET_INCLUDE_SAAS=true \
  -t fizzy-verify-billing:8112b3d .
```

## Subscription auth for `agy` inside Docker (no API key needed)

On macOS, `agy` stores OAuth tokens in Keychain, whereas Linux containers expect a file under `~/.gemini/antigravity-cli/`. Generate the file once interactively using your Antigravity subscription:

```sh
mkdir -p ~/.gemini/antigravity-cli && chmod 700 ~/.gemini/antigravity-cli
docker run --rm -it \
  -e HOME=/tmp/agy-home \
  -v ~/.gemini/antigravity-cli:/tmp/agy-home/.gemini/antigravity-cli \
  fizzy-verify-base:8112b3d agy login --no-browser
chmod 600 ~/.gemini/antigravity-cli/antigravity-oauth-token*
```

## Runtime layer and task preparation

Build the final two images from the verified dependency images above. The dependency build checks the CLI version and the Linux ARM64 binary digest. A newer binary requires an explicit review of the pin. The runtime layer removes historical task-independent baselines and app DSL RBIs, installs the offline i18n dependency and creates the solver account. The two build steps are separate so a known dependency image can be reused.

```sh
AGY_SHA=$(ruby -ryaml -e 'puts YAML.safe_load_file("versions.yml").dig("runtime", "agy_linux_arm64_sha256")')
for variant in base billing; do
  docker build --load -f docker/Dockerfile.runtime \
    --build-arg VERIFY_IMAGE=fizzy-verify-$variant:8112b3d \
    --build-arg AGY_SHA256="$AGY_SHA" -t fizzy-stage2-$variant:v2 .
done
ruby bin/setup_bench --ai-evals ../ai-evals
ruby bin/prepare_checks
ruby test/critic_test.rb
ruby test/runtime_test.rb
ruby test/neutrality_test.rb
ruby test/lifecycle_test.rb
ruby test/replay_test.rb
ruby test/browser_test.rb
```

Setup copies the 20 tasks, pins both image IDs, prepares the test DB, and installs a grading wrapper only in the verifier. Use a fresh `--out` directory for changed inputs. Set `BENCH` for the preparation scripts or `--bench` for the runner and auditor. The six-mode test, lifecycle probe and replay test use Docker without model inference. The lifecycle probe tests a blocked destination through the allowlist.

The verifier synchronizes the simulated drag on `ft-card-drop-settled-landing` with the destination's initial Turbo render. The board can appear before its columns finish loading. Only this task uses `lib/drop_frame.rb`. It waits up to five seconds for eager destination frames with a source URL to finish, then delegates to the upstream gesture. A frame still pending at the deadline leaves a `drop_frame_timeout` marker and produces an ungraded verifier error. The existing patch-only retry limit applies. The upstream files, assertions, weights and solver budget are unchanged.

For an existing installation, preserve the old bench and run `ruby bin/setup_bench --out NEW_DIR`, then `BENCH=NEW_DIR ruby bin/prepare_checks`. Recalibrate all 20 tasks using the same directory. The verifier changes the profile digest. Previous baselines and pilot results remain tied to their original profile. Run `BENCH=NEW_DIR ruby test/browser_test.rb` to check the four browser tasks, including both known drag test orders, delayed renders and a stalled render. Only the regression probes introduce delays.

The measured agent runs as UID 10001 in a disposable sandbox. The orchestration commands use root inside Docker. Setup has no external route. Only the model phase uses a proxy with the host list from versions.yml. Grading and replay run offline in fresh containers. The CLI has access to the subscription file for its session, so this setup assumes a cooperative coding agent. Logs, grader data and the sealed patch baseline stay outside the agent's writable tree. The recorder is append-only from the solver's perspective. A tool can submit an event, so delivery is checked against the native transcript as well.

The checkers compare findings to a per-task multiset keyed by rule, path, message and available evidence. This tolerates moved lines and retains additional occurrences. The initial Sorbet DSL is generated after the task patch and DB setup, before the agent clock starts. Later regeneration counts against the budget. A timeout or failed tool is an explicit measurement failure.

## Calibration and technical pilot

```sh
ruby bin/calibrate work/calibration-ready
ruby bin/readiness --calibration work/calibration-ready
ruby bin/run_matrix --pilot ft-card-reactions --output work/pilot-ready --dry-run
ruby bin/run_matrix --pilot ft-card-reactions --output work/pilot-ready
ruby analysis/verify_sessions.rb work/pilot-ready/runs > work/pilot-ready/sessions.jsonl
ruby bin/audit work/pilot-ready/runs
ruby bin/run_matrix --pilot ft-card-reactions --output work/pilot-ready --export-only
ruby bin/analyze --pilot work/pilot-ready/runs.csv
ruby bin/readiness --calibration work/calibration-ready --pilot work/pilot-ready
```

For an isolated lower-effort infrastructure test, add `--model gemini-helium-low` to **each** `bin/run_matrix --pilot` command, including dry run, resume and export. Use a separate output directory. A TTY shows six pilot cells with one repetition. Stop with Ctrl+C or `ruby bin/run_matrix --stop --schedule <pilot-dir>/schedule.json`. This exercises the control flow and evidence collection. It cannot establish timing, resource use or behavior for the fixed main model, `gemini-helium-xhigh`.

Run the live dashboard directly in the terminal. On macOS, wrapping the command in `/usr/bin/script` can leave its inner terminal at the original size after resizing. This can hide unchanged rows. Scroll to the bottom to see the live frame. For a persistent text log use `--no-dashboard` with output redirection.

Changes under `bin/` or `lib/` change the series identity. Preserve the earlier pilot with its original revision. Before starting v1, recheck the pinned image and CLI, the OAuth and quota preflight inside the sandbox, the Docker lifecycle and browser probes, and the existing calibration with `bin/readiness --calibration`. Repeat calibration if the calibration inputs no longer match. Use a **new** output directory for a separately authorized six-mode technical pilot and repeat the pilot session checks, audit, export, pilot analysis and readiness check above. Never relabel previous trials.

The controls require 20 scored empty patches at zero and 20 full-credit reference patches with all 179 hidden checks passing. A visible failure legitimately short-circuits hidden tests. A missing verifier or incomplete inventory after a visible pass invalidates grading. The pilot has one six-mode block in an independent directory. Its scores never enter the main comparison.

The critic receives the ticket and complete proposed patch in a new sandbox. The transport uses agy's stream-JSON input, one user event per part. Each payload is at most 128,000 UTF-8 bytes. For larger reviews the same conversation receives ordered parts and is told to defer its verdict until the last one. All responses count towards the shared budget. Transcript checks require the full prompt, the requested model and zero tool calls. The initial session gets at most 75 minutes. The overall 90-minute budget includes the review and a single possible revision. Critic failures remain ungraded. Empty patches skip review. The original patch and revised patch are graded separately for the audit. The agent and reviewer have separate native usage records, and the main result includes both.

## Main study

### Before the first main result

Use the following procedure only after separate authorization. Start with a clean committed revision. Archive that revision privately, including this analysis plan, `docs/research-plan.md`, `bin/analyze`, the blind rubric, schema, evidence rules and seed-295 selection code. The following one-time offline commands create the initial schedule and preserve the controls without reading any trials. Keep the files under `work/` private.

```sh
ruby bin/run_matrix --dry-run --no-quota-check
git rev-parse HEAD > work/protocol-revision.txt
git archive --format=tar HEAD > work/protocol.tar
ruby -r./analysis/blind_review/batch -e '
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

Run `ruby bin/run_matrix --main` in an open terminal. Repeat that command to resume the same schedule. For concise English logs use `ruby bin/run_matrix --main --no-dashboard`. Redirected output, dumb terminals and rendering errors also select text logs. On macOS the foreground supervisor uses `caffeinate -i` when available. Keep the terminal open until exit.

Press **Ctrl+C** once or run `ruby bin/run_matrix --stop` in a second terminal. For a custom schedule, supply the same `--schedule PATH`. A stop wakes quota waits and retry delays immediately. An in-flight preflight finishes cleanup. A reserved attempt finishes the solver, any internal critique and revision, grading, artifact writes and CSV export. A stop never schedules a retry. The caller waits for cleanup and release of the schedule lock. Only a clean exit acknowledges **STOPPED SAFELY**. A stopped run needs an explicit restart. A second invocation cannot take over the same lock.

The dashboard counts unique cells with a first grade, including scored timeouts and provisional browser results. Confirmed grades follow the CSV inclusion rule. Audit pending counts Selenium cells awaiting their second grade. Unconfirmed covers disagreement or unavailable confirmation. The mean uses recorded durations of first-graded cells. Active and quota wait clocks cover this invocation, including quota retry delays in wait time. The agent clock shows elapsed shared budget, never evidence of model activity. Phase names follow observed transitions only. The panel updates at most once per second and counts down quota waits every 30 seconds. No live score or comparative performance is displayed.

The schedule groups six modes within each task and repetition, shuffled with seed 295. Resume checks identity against the task files, profile, image IDs, CLI, model, harness and checker baselines. Every attempt has its own directory. `attempt.json` reserves it. After the worker returns, `saved.json` records the trial ID and SHA-256 digests of the result and any saved patch. A missing receipt, partial write, changed input, duplicate or ambiguous outcome stops execution. Preserve the whole directory and inspect it privately before recovery. Never delete or hand-edit attempts to force a retry.

The agent, internal critic and revision require native subscription OAuth, the pinned CLI and [credit fallback disabled](https://antigravity.google/docs/cli/credits/) via `useG1Credits: false`. The runner removes API-key routes from the solver environment. Independently verify the account's billing settings before live use. Local flags cannot certify the provider's billing. A preflight checks both Gemini remaining percentages and reset times before each new solver attempt. The default reserve is zero. Unknown or stale data stops execution. At zero, wait for the latest exhausted window to reset plus one minute, then recheck both. An explicit mid-trial quota rejection keeps available usage and artifacts ungraded. After a one-minute delay, check quota again and retry that cell from scratch. An ambiguous throttle stops for investigation. Verifier errors retry only the same archived patch, without another solver or quota call. The shared limit is three retries per cell across restarts. Regrade token columns stay blank in the attempts CSV.

### After completing the series

```sh
ruby analysis/verify_sessions.rb work/matrix-runs > work/sessions.jsonl
ruby bin/audit work/matrix-runs
ruby bin/run_matrix --export-only
ruby bin/analyze work/runs.csv
```

Reconcile all attempts and missing measurements. Preserve the bound schedule, protocol archive, all trial directories, both CSVs, session checks, audit and analysis outputs in a private checksummed archive. Store an independent copy before preparing aggregate results. The blind review and its rehearsal belong to stage 2.

The authoritative session data lives in `agent.result.json` and `critic_session.json`. The solver writes the first call to `agent.log` and the revision to `revision.log`. The session verifier exports `solver.events.jsonl`, `critic.events.jsonl` and `revision.events.jsonl` where applicable. It checks every response model, conversation continuity, usage totals, event hashes and the reviewed patch.

Run calibration, browser probes, other Docker tests and model inference sequentially. The four Selenium tasks showed intermittent failures on known reference patches. Their grades are provisional until audit. For **every** submission on those tasks, audit runs the full visible and hidden grading path once more in a fresh sandbox. The audit checkpoints the measured second grade in `repeat_grade.json` with the trial ID and patch digest so a later audit failure cannot resample it. The primary analysis requires agreement on visible status, individual check results and reward. Report disagreements and missing confirmations as ungraded, keeping both observed rewards in the CSV. Do not choose the higher score or retry the solver. The two recorded grades also support a sensitivity analysis using first grades only. A technical pilot on a single task cannot measure failure rates across all tasks.

The audit checks the final patch on a newly prepared task, migrates the DB, and reruns the four common checkers. For account rollout it separately runs the three upstream live-data checks. Type mode also regenerates the final DSL and reruns Sorbet. The audit replays each distinct pre-fix snapshot against visible tests, verifies its digest and looks for proof of delivery. It independently reruns the checker on each pre-fix snapshot and requires a match for every reported finding. A non-reproducible alert marks the audit incomplete. The beyond-green subset requires green visible tests beforehand and a resolved finding with a positive final score. Unknown evidence stays unknown. Prose objections require human review even when scores improve. Test weakening and suppression flags are heuristics. Policy scores depend on protected paths and recorded blocks, and stay blank without evidence. The hooks cover configured file calls and synchronous shell changes to selected Ruby files. Unobserved or asynchronous edits can escape detection.

## Interpretation fixed before the main study

The primary outcome is positive reward under assignment to each mode. A full score is a separate outcome. Report confirmed solutions among 60 scheduled attempts per mode, the number graded and missing, and the mean of task-level mean rewards among observed tasks. Treat missing grades as zero **confirmed successes** for the primary contrasts and their intervals. Show worst-case bounds in both directions. Never put a fabricated numerical reward in the CSV.

Compare each of five arms against the same baseline with an exact two-sided sign-flip test on task differences and Holm adjustment. Resample matched repetitions within tasks and whole tasks separately. Report time ratios on tasks with measured times in both arms. Skill usage, hook receipt and fixes are descriptive. The study has 20 tasks and three repeats per cell. Small effects can remain undetected. A non-significant result cannot establish equivalence. Model identifiers cannot guarantee stable provider weights. Leave missing prices blank and report tokens and interrupted costs separately.
