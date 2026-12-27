# frozen_string_literal: true

require "bundler/setup"
ENV["LEMANS_ANTIGRAVITY_AUTH_FILE"] = File.expand_path(__FILE__)
require_relative "../lib/modes"

STDOUT.sync = true
config = Lemans::Config.load_file(ENV.fetch("BENCH", "work/high-02/bench-ready"))
task = config.tasks.find { |t| t.name == "ft-card-reactions" }
CheckEnvironment.offline(task) do |env|
  patch = Lemans::Trial::Patch.new(task, env)
  patch.seal!
  agent = VerificationModes::Mode5Agent.new(profile: config.agent, model: VerificationModes::RUNTIME.fetch("model"))
  agent.install(task, env)
  solver = lambda do |cmd|
    env.exec!(Provider.run_as_solver("/home/solver", "bash -ec #{Shellwords.escape(cmd)}"), timeout: 180).output
  end
  hook = lambda do |name, index|
    payload = { conversationId: "root", rootConversationId: "root", stepIdx: index,
      toolCall: { name: "run_command", id: "call-#{index}", args: { CommandLine: "edit" } } }
    JSON.parse(solver.call("echo #{Shellwords.escape(JSON.generate(payload))} | ruby /opt/verify/hooks/#{name}.rb"))
  end
  rows = -> { env.exec!("cat /run/verify-hooks/events.jsonl").output.lines.map { |l| JSON.parse(l) } }
  apply = lambda do |index, cmd|
    hook.call("pre_tool_use", index)
    solver.call(cmd)
    hook.call("post_tool_use", index)
    last = rows.call.reverse.find { |r| r["checkers"] && r["step"] == index }
    raise rows.call.last.slice("event", "error", "deferred").inspect unless last && last["unchanged_during_check"]
    raise last.fetch("checkers").map { |c| c["error"] }.inspect if last["checkers"].any? { |c| c["error"] }
    last
  end
  cases = [
    ["echo '<p>Example</p>' >app/views/fixture.html.erb", %w[brakeman]],
    ["echo 'class Extra; def foo(unused); 1; end; end' >test/fixture_test.rb", %w[rubocop_rails]],
    ["echo '# fixture' >config/initializers/probe.rb", %w[archspec brakeman database_consistency rubocop_rails]],
    ["mkdir -p app/services; echo 'class Probe; end' >app/services/probe.rb; echo 'class Other; end' >app/services/other.rb", %w[archspec brakeman database_consistency rubocop_rails]]
  ]
  cases.each_with_index do |(cmd, tools), i|
    report = apply.call(i, cmd)
    raise report["selected"].inspect unless report["selected"].sort == tools.sort
    digest = solver.call("sha256sum storage/test.sqlite3")
    full = JSON.parse(solver.call("VERIFY_MODE=batch ruby -r/opt/verify/checks/findings -e 'puts JSON.generate(%w[archspec brakeman database_consistency rubocop_rails].map { |n| Findings.run(n) })'"))
    raise if digest != solver.call("sha256sum storage/test.sqlite3")
    report["checkers"].each do |early|
      complete = full.find { |item| item["checker"] == early["checker"] }
      found = complete.fetch("findings")
      found = found.select { |f| early["scope"].include?(f["path"]) } if early["scope"].is_a?(Array)
      raise "Scope mismatch" unless !complete["error"] && found.map(&:to_s).sort == early["findings"].map(&:to_s).sort
    end
    puts "Change #{i + 1} checks matched the corresponding full scan in #{report["duration_s"]}s"
  end
  deferred = apply.call(5, <<~'SH')
    cat >db/migrate/20260913123000_add_probe_to_cards.rb <<'RUBY'
    class AddProbeToCards < ActiveRecord::Migration[8.1]
      def change
        add_column :cards, :bench_probe, :string
      end
    end
    RUBY
  SH
  raise deferred["database"].inspect unless deferred["deferred"] == ["database_consistency"]
  raise if solver.call("sqlite3 -readonly storage/test.sqlite3 '.schema cards'").include?("bench_probe")
  resumed = apply.call(6, "RAILS_ENV=test bin/rails db:migrate >/tmp/migration")
  raise unless resumed["database"]["ready"] && resumed["selected"].include?("database_consistency")
  puts "Deferred database scan resumed after explicit migration"
  raise if solver.call("test ! -w .rubocop.yml && test ! -w .agents/hooks.json && test ! -w /opt/verify/checks/bin_verify; echo ok").empty?
  agent.send(:cleanup_workspace!, env, "/app")
end
