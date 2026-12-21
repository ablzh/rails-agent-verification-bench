# frozen_string_literal: true

# ArchSpec 1.2.2 layer-boundary rules for Fizzy (Rails monolith + optional SaaS engine).
# Keeps controller APIs and controller classes out of models, jobs, mailers, and services.

root "/app"
todo "/opt/verify/baselines/.archspec_todo.yml"

architecture :rails, components: {
  controllers: %w[app/controllers/**/*.rb saas/app/controllers/**/*.rb],
  models: %w[app/models/**/*.rb saas/app/models/**/*.rb],
  helpers: %w[app/helpers/**/*.rb saas/app/helpers/**/*.rb],
  mailers: %w[app/mailers/**/*.rb saas/app/mailers/**/*.rb],
  jobs: %w[app/jobs/**/*.rb saas/app/jobs/**/*.rb],
  services: %w[app/services/**/*.rb saas/app/services/**/*.rb]
}
