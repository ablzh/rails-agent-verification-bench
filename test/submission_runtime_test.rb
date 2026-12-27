# frozen_string_literal: true

# Run the submission path with real Docker checkers and a synthetic CLI.
# The offline runner has no network, subscription file or model access.
require_relative "support/agy_fixture"
require_relative "../lib/hook_readiness"

STDOUT.sync = true

module OfflineResponse
  attr_accessor :mode, :calls, :reruns

  def shell(command, allow_findings: false)
    result = exec(Provider.run_as_solver("/home/solver", "bash -ec #{Shellwords.escape(command)}"), timeout: 180)
    raise result.output[0, 400] unless result.success? || (allow_findings && result.exit_code == 1)
    result.output
  end

  def edit(command)
    if mode == 5
      event = { conversationId: ID, rootConversationId: ID, stepIdx: calls.calls.length, invocationNum: calls.calls.length,
        toolCall: { name: "run_command", id: "edit-#{calls.calls.length}", args: { CommandLine: command } } }
      input = Shellwords.escape(JSON.generate(event))
      shell("echo #{input} | ruby /opt/verify/hooks/pre_tool_use.rb")
    end
    shell(command)
    if mode == 5
      shell("echo #{input} | ruby /opt/verify/hooks/post_tool_use.rb")
      output = JSON.parse(shell("echo #{input} | ruby /opt/verify/hooks/pre_invocation.rb"))
      Thread.current[:hook_messages] = Array(output["injectSteps"]).map { |s| s.dig("systemMessage", "systemMessage") }
    end
  end

  def exec(command, **options)
    return super unless command.include?("agy --mode")
    if command.include?("--conversation")
      message = JSON.parse(exec!("cat /run/revision-input").output)
      Thread.current[:prompt] = [message.fetch("message").fetch("content")]
      reruns.times { shell("bin/verify > /tmp/voluntary", allow_findings: true) }
      edit("rm app/models/report_probe.rb")
    else
      source = mode == 3 ? 'def a = 1 + "bad"; def b = 2 + "bad"' : 'def a(x); 1; end; def b(y); 2; end'
      edit("echo 'class ReportProbe; #{source}; end' >app/models/report_probe.rb")
    end
    calls.exec(command, **options)
  end
end

config = Lemans::Config.load_file(ENV.fetch("BENCH", "work/high-02/bench-ready"))
task = config.tasks.find { |t| t.name == "ft-card-reactions" }
[3, 4, 5].each do |mode|
  CheckEnvironment.offline(task) do |env|
    Lemans::Trial::Patch.new(task, env).seal!
    env.extend(OfflineResponse)
    env.calls = InMemoryRunner.new(1)
    env.mode, env.reruns = mode, mode - 3
    agent = VerificationModes.const_get("Mode#{mode}Agent").new(profile: config.agent, model: MODEL)
    agent.define_singleton_method(:model_price) { |_| nil }
    agent.install(task, env)
    response = agent.run(task, env) {}
    raise response.error.to_s if response.error?
    Dir.mktmpdir do |dir|
      response.artifacts.merge("agent.result.json" => response.raw_result).each do |name, data|
        path = File.join(dir, name)
        FileUtils.mkdir_p(File.dirname(path))
        File.binwrite(path, data)
      end
      phases = SessionEvidence.verify_phases!(dir, mode, MODEL)
      reports = Results.events("#{dir}/verify/events.jsonl")
      raise "Unexpected calls" unless env.calls.calls.map(&:first) == %i[initial revision] &&
        reports.map { |r| r["phase"] } == ["first", *(["manual"] * env.reruns), "final"]
      raise "Stale final report" unless phases["delivered"] && reports.last["ok"] &&
        phases["first_sha256"] != phases["final_sha256"] && File.zero?("#{dir}/final.patch")
      rows = Results.read("#{dir}/delivery.json").select { |r| r["phase"] == "first" }
      raise "Incomplete automatic feedback" unless rows.size >= 2 && rows.all? { |r| r["receipts"].one? }
      columns = ProcessMetrics.columns({}, [], reports, phases, rows, { "mode_number" => mode }, dir: dir)
      raise "Unmeasured revision" unless columns[:revision_patch_change] == "changed"
      raise "Submission changed the CSV schema" unless columns.keys == ProcessMetrics.columns({}, [], [], {}, [], {}).keys
      initial = columns.fetch("first_sorbet_untyped_usages")
      raise "Unexpected type usage" unless initial == (mode == 3 ? 0 : nil)
      raise "No applicable files must have no total" unless columns.fetch("final_sorbet_untyped_usages").nil?
      if mode == 5
        events = Results.events("#{dir}/hooks/events.jsonl")
        logs = events.select { |e| e["checkers"] }
        raise "Expected an edit hook in each phase" unless logs.size == 2 && logs.last["event"] == "hook_clean"
        evidence = HookReadiness.evaluate(events, Results.read("#{dir}/delivery.json"), root: ID, first_at: phases["first_at"])
        raise evidence.inspect unless evidence.values_at(:execution, :delivery) == %w[PASS PASS] && evidence[:early_runs] == 4
      end
      puts "Mode #{mode}: #{rows.size} first diagnostics delivered once, #{env.reruns} voluntary runs, fresh final scan"
    end
  end
end
