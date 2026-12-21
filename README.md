# rails-agent-verification-bench

Reproducible verification layers, frozen prompts/skills, hooks, and statistical analysis for comparing **6 external verification modes** on autonomous AI coding agents solving all **20 Rails Foundation Stage 2 feature tasks** on [`basecamp/fizzy`](https://github.com/basecamp/fizzy) (`8112b3d`).

Built to plug into [`rails/lemans`](https://github.com/rails/lemans) v2 (`solved` / fractional `reward` grading in a separate sandbox).

## Honest caveat on the CLI runner (`agy`)

The primary benchmark runs use **`agy` (Antigravity CLI)** via `lemans`'s Antigravity adapter, and `modes/hooks/` implements the `agy` lifecycle hook contract (`PreToolUse`, `PostToolUse`, `PreInvocation`).

Everything else — the Docker verification layer (`docker/`), `bin/verify` (`modes/checks/`), curated Rails 8 `SKILL.md` guides (`modes/skills/`), controlled `AGENTS.md` templates (`modes/agents_md/`), and statistical analyzer (`bin/analyze`) — is **runner-agnostic** and can be reused with Claude Code, Codex CLI, or your own CI.

## The 6 verification modes

| # | Mode | Mechanism |
|---|------|-----------|
| 1 | `baseline` | Visible `bin/rails test` only, minimal `AGENTS.md`. |
| 2 | `skills` | Baseline + 2 frozen stratum-level Rails 8 `SKILL.md` guides (`modes/skills/`). |
| 3 | `sorbet` | Baseline + pre-generated Tapioca RBIs and `bin/verify` running `srb tc`. |
| 4 | `batch` | Baseline + `bin/verify` running `database_consistency`, `ArchSpec 1.2.2`, behavioral `RuboCop-Rails` (no `Style`/`Layout`), and `Brakeman`. |
| 5 | `hooks` | Baseline + `agy` `PreToolUse` write guard on protected configs and `PostToolUse` → `PreInvocation` per-file diagnostics (60 s hang guard) with delivery-ID tracking. |
| 6 | `critic` | Baseline + fresh diff-only critic session at handoff (75 min cutoff inside shared 90 min timeout) and at most one revision pass. |

## Repository layout

```text
├── Gemfile                 # Pins rails/lemans 2.0.0.rc.1 from git source (df6de103)
├── versions.yml            # Pinned SHAs, gem versions, and frozen SHA-256 digests
├── lib/
│   └── modes.rb            # lemans v2 extension registering mode1-baseline .. mode6-critic
├── docker/
│   ├── Dockerfile.verify   # Parameterized verification layer over Fizzy base or billing image
│   └── Gemfile.verify      # Isolated overlay Gemfile (does not touch /app/Gemfile)
├── modes/
│   ├── strata.yml          # 20 official Stage 2 ft-* tasks -> 4 strata -> Mode 2 skills
│   ├── agents_md/          # 6 frozen root AGENTS.md templates
│   ├── skills/             # 8 frozen, ticket-agnostic Rails 8 SKILL.md guides
│   ├── checks/             # bin_verify + RuboCop, database_consistency, ArchSpec configs
│   └── hooks/              # agy Mode 5 hooks (hooks.json + PreToolUse/PostToolUse/PreInvocation)
├── bin/
│   ├── setup_bench         # Builds local gitignored work/bench for all 20 Fizzy tasks
│   ├── analyze             # Stdlib Ruby statistical analysis (sign-flip, Holm-Bonferroni, bootstrap CIs)
│   └── freeze_manifest     # Computes/verifies SHA-256 digests of frozen AGENTS.md and SKILL.md
└── test/
    └── smoke_test.rb       # Zero-dependency Ruby self-checks for manifest, hooks, bin_verify, analyze, modes
```

## Quick checks (host, Ruby 3.4+ / 4.0+, zero gems required)

```sh
# Verify all scripts, hooks, snapshot capture, manifest hashes, and stats math
ruby test/smoke_test.rb

# Verify frozen AGENTS.md and SKILL.md SHA-256 digests against versions.yml
ruby bin/freeze_manifest --verify

# Run statistical report on a runs.csv (or built-in synthetic 360-run check)
ruby bin/analyze --self-test
ruby bin/analyze results/runs.csv
```

## Building the Docker verification layers

External repos (`basecamp/fizzy` and `rails/ai-evals`) are intentionally **not vendored** here (respecting licenses and the `rails/ai-evals` benchmark canary). Layer `docker/Dockerfile.verify` directly onto the pinned Fizzy base image or the `ft-saas-billing` image:

```sh
# 1. Base verification image (19 standard Fizzy tasks)
docker build -f docker/Dockerfile.verify \
  --build-arg BASE_IMAGE=ghcr.io/evilmartians/lemans-fizzy@sha256:606372223ae2b1184a5973a8bbf4faa6fdfa16e039d3256b1234e9eeabf489a1 \
  --build-arg BASE_GEMFILE=Gemfile \
  --build-arg SORBET_INCLUDE_SAAS=false \
  -t fizzy-verify-base:8112b3d .

# 2. SaaS billing verification image (ft-saas-billing; includes saas/ in Sorbet)
# First build the upstream billing image from rails/ai-evals/tasks/ft-saas-billing/environment/
docker build -f docker/Dockerfile.verify \
  --build-arg BASE_IMAGE=fizzy-saas-billing-upstream:8112b3d \
  --build-arg BASE_GEMFILE=Gemfile.saas \
  --build-arg SORBET_INCLUDE_SAAS=true \
  -t fizzy-verify-billing:8112b3d .
```

## Running calibration and single-mode tests via `lemans` v2

```sh
bundle install

# Generate local work/bench pointing at your rails/ai-evals checkout (at 5d79e25c+)
ruby bin/setup_bench --ai-evals ../ai-evals
bundle exec lemans tasks --bench work/bench

# 1. Calibrate verifier with nop (expect 0.00) and oracle (expect 1.00)
bundle exec lemans run --bench work/bench --agent nop --task ft-card-reactions
bundle exec lemans run --bench work/bench --agent oracle --task ft-card-reactions

# 2. Run a verification mode (mode1-baseline .. mode6-critic)
bundle exec lemans -r ./lib/modes.rb run --bench work/bench \
  --agent mode4-batch --model gemini-4-neon#high --task ft-card-reactions
```

## Status

- [x] Frozen `AGENTS.md` templates, stratum-level Mode 2 `SKILL.md` guides, and SHA-256 manifest
- [x] Checker configs, `bin/verify` with pre-fix diff snapshots, Mode 5 `agy` hooks, parameterized Docker layer
- [x] `lemans 2.0.0.rc.1` (from git source `df6de103`) + 6-mode extension (`lib/modes.rb`) + `bin/setup_bench`
- [x] Stdlib Ruby statistical analyzer (`bin/analyze`) synced with `lemans v2` (`solved` / `reward`)
- [ ] Build `fizzy-verify-base` / `fizzy-verify-billing` images and run `nop` / `oracle` validation across all 20 tasks
- [ ] Batch scheduler (360 shuffled cells + quota pause/retry + `runs.csv` export) and automated post-audit script
