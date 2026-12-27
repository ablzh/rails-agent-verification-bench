# frozen_string_literal: true

# Docker integration. No token upload, no model. Exercise Lemans' real switch
# from setup to allowlist, a missing verifier, and patch-only regrading.
require "bundler/setup"
ENV["LEMANS_ANTIGRAVITY_AUTH_FILE"] = File.expand_path(__FILE__) # credential-free test
require_relative "../lib/series"

STDOUT.sync = true
class LifecycleProbe < VerificationModes::Mode1Agent
  NAME = "lifecycle-probe"

  def run(task, env, **)
    raise "Unexpected policy" unless env.network.allowlist?
    command = <<~'SH'
      set -eu
      test "$(id -u)" = 10001
      test ! -d /tests
      test ! -r /opt/verify/Gemfile
      code=$(curl -s -o /dev/null -w "%{http_connect}" --max-time 10 https://github.com || true)
      test "$code" = 403
      echo 'grade exactly once' > lifecycle.txt
      bin/rails runner -e test 'abort unless ActiveRecord::Base.connection.active? || ActiveRecord::Base.connection.tables.any?'
    SH
    env.exec!(Provider.run_as_solver("/home/solver", "bash -c #{Shellwords.escape(command)}"))
    Response.new(outcome: Lemans::Result::Outcome.new(:completed), usage: Lemans::Result::Usage.zero)
  ensure
    cleanup_workspace!(env, task.environment.workdir)
  end
end
Lemans::Agents.register(LifecycleProbe::NAME, LifecycleProbe)
config = Lemans::Config.load_file(ENV.fetch("BENCH", "work/high-02/bench-ready"))
config.load_options(agent: LifecycleProbe::NAME, model: "none", concurrency: 1)
task = config.tasks.find { |t| t.name == "ft-card-reactions" }
Dir.mktmpdir do |dir|
  previous = File.join(dir, "original")
  store = Series::AttemptStore.new(previous)
  store.setup
  normal = task.verifier.command
  task.verifier.command = "mv /tests/verification_test.rb /tmp/not-installed && ruby /tests/grade.rb"
  first = Lemans::Runner::Task.new("none", task, store: store).run
  raise "#{first.status}: #{first.outcome.detail.to_s[0, 600]}" unless first.status == :verifier_error && !first.scored?
  original = store.read_artifact(first, "agent.patch")
  raise "Wrong initial patch" unless original.include?("+grade exactly once")
  puts "Solver UID, network switch, Rails test DB and invalid verifier rejection OK"
  task.verifier.command = normal
  retry_store = Series::AttemptStore.new(File.join(dir, "retry"), previous)
  retry_store.setup
  saved = retry_store.fetch.find { |r| r.id == first.id }
  second = Lemans::Runner::Task.new("none", task, store: retry_store, restart_from: saved, restart_mode: :reverify).run
  raise "#{second.status}: #{second.outcome.detail.to_s[0, 600]}" unless second.scored? && second.reward == 0
  raise "Work changed" unless retry_store.read_artifact(second, "agent.patch") == original && retry_store.fetch.size == 2
  puts "Regraded one saved patch without making a second solver attempt"
end
