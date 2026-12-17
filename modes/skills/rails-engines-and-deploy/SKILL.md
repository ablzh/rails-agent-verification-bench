---
name: rails-engines-and-deploy
description: Use when working on mounted Rails engines (such as a SaaS module), alternate Gemfiles, Kamal/Docker deployment configs, or environment-gated Rails features.
---

# Rails Engines, Multi-Mode Apps & Deployment Config

## 1. Respect engine and self-hosted boundaries
- Keep engine-specific models, controllers, routes, migrations, and tests inside the engine namespace (`saas/` or `engines/`) so the core app boots and passes its test suite cleanly both when the engine is enabled (`SAAS=1`) and disabled (`SAAS=false`).
- Check which `Gemfile` and database config are active (`BUNDLE_GEMFILE`, `SAAS`, `DATABASE_ADAPTER`) before running migrations or tests, and keep engine-only gems isolated in the engine's Gemfile/gemspec.
- Guard engine hooks in the host app cleanly (e.g., `if Fizzy.saas?` or optional concern extension) rather than assuming engine tables or constants always exist.

## 2. Deployment and container configuration (Kamal / Docker)
- Keep secrets strictly in secret references (`.kamal/secrets`, environment variable names) and never hard-code credentials, API keys, or private tokens in `config/deploy.yml` or tracked files.
- Verify healthcheck endpoints (`/up`), asset/storage volume mounts, accessory definitions, and role commands (`web`, `job`) match the application's actual Procfile/entrypoint and boot checks.
- Test configuration parsing and boot paths locally (`bin/rails runner`, config YAML validation, and relevant controller/integration tests) after any deployment or initializer edit.

## Done when
Engine code stays cleanly isolated across enabled/disabled modes, deployment configs validate cleanly with zero embedded secrets, and target test suites pass under the active Gemfile.
