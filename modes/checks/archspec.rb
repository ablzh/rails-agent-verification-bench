# frozen_string_literal: true

# ArchSpec layer-boundary rules for Fizzy (Rails monolith).
# Enforces directional separation: domain models and background jobs must not
# couple back to HTTP controllers or view helpers.

ArchSpec.configure do |config|
  config.todo_file = "/opt/verify/baselines/.archspec_todo.yml" if File.exist?("/opt/verify/baselines/.archspec_todo.yml")

  config.layer :models, paths: ["app/models/**/*.rb", "saas/app/models/**/*.rb"]
  config.layer :controllers, paths: ["app/controllers/**/*.rb", "saas/app/controllers/**/*.rb"]
  config.layer :jobs, paths: ["app/jobs/**/*.rb", "saas/app/jobs/**/*.rb"]
  config.layer :mailers, paths: ["app/mailers/**/*.rb", "saas/app/mailers/**/*.rb"]
  config.layer :helpers, paths: ["app/helpers/**/*.rb", "saas/app/helpers/**/*.rb"]

  config.rule "models_do_not_depend_on_controllers" do
    from :models
    forbid :controllers
  end

  config.rule "jobs_do_not_depend_on_controllers" do
    from :jobs
    forbid :controllers
  end

  config.rule "mailers_do_not_depend_on_controllers" do
    from :mailers
    forbid :controllers
  end

  config.rule "helpers_do_not_depend_on_controllers" do
    from :helpers
    forbid :controllers
  end
end
