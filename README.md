# rails-agent-verification-bench

Reproducible verification layers, frozen prompts/skills, hooks, batch scheduler, automated post-handoff auditor, and statistical analyzer for comparing **6 external verification modes** on autonomous AI coding agents solving all **20 Rails Foundation Stage 2 feature tasks** on [`basecamp/fizzy`](https://github.com/basecamp/fizzy) (`8112b3d`).

Built on [`rails/lemans`](https://github.com/rails/lemans) v2 (`2.0.0.rc.1` from git source `df6de103`, `solved` / fractional `reward` grading in a separate clean sandbox).

## Honest caveat on the CLI runner (`agy`)

The primary benchmark runs use **`agy` 1.6.1 (Antigravity CLI)** with **`gemini-helium-xhigh`** (`Gemini Helium`, Extra High) via `lemans`'s Antigravity adapter, and `modes/hooks/` implements the `agy` lifecycle hook contract (`PreToolUse`, `PostToolUse`, `PreInvocation`).

Everything else — the Docker verification layers (`docker/`), `bin/verify` (`modes/checks/`), curated Rails 8 `SKILL.md` guides (`modes/skills/`), controlled `AGENTS.md` templates (`modes/agents_md/`), automated post-handoff auditor (`bin/audit`), and statistical analyzer (`bin/analyze`) — is **runner-agnostic** and can be reused with Claude Code, Codex CLI, or your own CI.

## The 6 verification modes

| # | Mode | Mechanism |
|---|------|-----------|
| 1 | `mode1-baseline` | Visible `bin/rails test` only, minimal `AGENTS.md`. |
| 2 | `mode2-skills` | Baseline + 2 frozen stratum-level Rails 8 `SKILL.md` guides (`modes/skills/`). |
| 3 | `mode3-sorbet` | Baseline + pre-generated Tapioca RBIs and `bin/verify` running `srb tc` (covers `saas/` in `fizzy-verify-billing`). |
| 4 | `mode4-batch` | Baseline + `bin/verify` running `database_consistency`, `ArchSpec 1.2.2`, behavioral `RuboCop-Rails` (no `Style`/`Layout`), and `Brakeman`. |
| 5 | `mode5-hooks` | Baseline + `agy` `PreToolUse` write guard on protected configs and `PostToolUse` → `PreInvocation` per-file diagnostics (60 s hang guard) with delivery-ID tracking and pre-fix snapshots. |
| 6 | `mode6-critic` | Baseline + fresh diff-only critic session at handoff (75 min cutoff inside shared 90 min timeout) and at most one revision pass. |

## Repository layout

```text
├── Gemfile                 # Pins rails/lemans 2.0.0.rc.1 from git source (df6de103)
├── versions.yml            # Pinned SHAs, model, gem versions, and frozen SHA-256 digests
├── lib/
│   └── modes.rb            # lemans v2 extension registering mode1-baseline .. mode6-critic
├── docker/
│   ├── Dockerfile.verify   # Parameterized verification layer over Fizzy base or billing image
│   └── Gemfile.verify      # Isolated overlay Gemfile (does not touch /app/Gemfile)
├── modes/
│   ├── strata.yml          # 20 official Stage 2 ft-* tasks -> 4 strata -> Mode 2 skills
│   ├── agents_md/          # 6 frozen root AGENTS.md templates
│   ├── skills/             # 8 frozen, ticket-agnostic Rails 8 SKILL.md guides
│   ├── checks/             # bin_verify + RuboCop, database_consistency, ArchSpec, Tapioca/Sorbet shims
│   └── hooks/              # agy Mode 5 hooks (hooks.json + PreToolUse/PostToolUse/PreInvocation)
├── bin/
│   ├── setup_bench         # Builds local gitignored work/bench for all 20 Fizzy tasks
│   ├── run_matrix          # Sequential 360-cell shuffled runner with `agy usage` quota guard + runs.csv export
│   ├── audit               # Post-handoff 4-checker audit, test-weakening/silencing flags, snapshot replay
│   ├── analyze             # Stdlib Ruby statistical analysis (sign-flip, Holm-Bonferroni, bootstrap CIs)
│   └── freeze_manifest     # Computes/verifies SHA-256 digests of frozen AGENTS.md and SKILL.md
└── test/
    └── smoke_test.rb       # Zero-dependency Ruby self-checks for manifest, hooks, bin_verify, modes, matrix, audit, analyze
```

## Quick host checks (Ruby 3.4+ / 4.0+)

```sh
ruby test/smoke_test.rb
ruby bin/freeze_manifest --verify
ruby bin/analyze --self-test
```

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

## Calibration, batch runs, post-audit, and analysis

```sh
bundle install
ruby bin/setup_bench --ai-evals ../ai-evals

# 1. Calibrate all 20 tasks with nop (0.00) and oracle (1.00)
bundle exec lemans run --bench work/bench --agent nop --model none -c 2 --runs-dir work/calibration-20/nop
bundle exec lemans run --bench work/bench --agent oracle --model none -c 2 --runs-dir work/calibration-20/oracle

# 2. Dry-run schedule & quota check, then run rep 1 (120 trials) or full 360-cell matrix
ruby bin/run_matrix --dry-run
ruby bin/run_matrix --rep 1          # 120 shuffled trials, auto-pauses on low `agy usage`
ruby bin/run_matrix                  # resumes seamlessly across all 360 trials -> work/runs.csv

# 3. Run automated post-handoff 4-checker audit & snapshot replay, re-export CSV, and analyze
ruby bin/audit work/matrix-runs
ruby bin/run_matrix --export-only
ruby bin/analyze work/runs.csv
```
