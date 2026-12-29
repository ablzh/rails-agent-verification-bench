# frozen_string_literal: true

# Loaded only in a disposable copy. Stub the provider and the Lemans trial,
# retaining the real CLI, locks, scheduler, task runner, store and CSV export.
require "bundler/setup"
require "tmpdir"
raise unless File.realpath(".").start_with?(File.realpath(Dir.tmpdir) + "/") && File.file?("simulation.json")
require_relative "../../lib/series"
RunControl.send(:remove_const, :CAFFEINATE)
RunControl.const_set(:CAFFEINATE, "/nonexistent")
SIM = JSON.parse(File.read("simulation.json"))
if SIM["amendment"]
  # Only this temporary fixture uses synthetic schedule and execution IDs.
  QuotaContinuation.send(:remove_const, :ORIGINAL)
  QuotaContinuation.const_set(:ORIGINAL, "fixed")
  QuotaContinuation.define_singleton_method(:registration) { SIM.fetch("amendment") }
end
MODEL = VerificationModes::RUNTIME.fetch("model")
TASKS = VerificationModes::STRATA.values.flat_map { |s| s["tasks"].map { |t| t["id"] } }
def trace(value)
  File.open("trace", "a") { |f| f.puts value }
end

if SIM["fast"]
  %i[RETRY_DELAY RESET_GRACE].each do |name|
    Series.send(:remove_const, name)
    Series.const_set(name, 0)
  end
end

class Stage2Sandbox
  def start = raise("Docker is forbidden")
end
def Provider.auth_file = raise("Credentials are forbidden")
def Provider.quota(*)
  @calls = @calls.to_i + 1
  trace("quota")
  five, week = SIM.fetch("quota", [[1, 4]]).fetch(@calls - 1, [100, 100])
  reset = ->(t) { (Time.now.utc + t).iso8601 }
  short = five == "disabled" ? "disabled\t" : "#{five}%\t#{reset.call(2)}"
  parse_quota("Gemini\tWeekly Limit Remaining\t#{week}%\t#{reset.call(4)}\nGemini\tFive Hour Limit Remaining\t#{short}\n")
end

FakeTask = Struct.new(:name, :config) do
  def digest = "digest"
  def tags = []
  def metadata = {}
  def multistep? = false
  def steps = 1
end
Lemans::Agents.define_singleton_method(:build) { |name, **| Struct.new(:name).new(name) }
class FakeBench
  def agent = nil
  attr_reader :agent_name
  def load_options(agent:, **) = @agent_name = agent
  def tasks = TASKS.map { |id| FakeTask.new(id, self) }
  def models = [MODEL]
  def digest = "profile"
  def revision = nil
end
class Lemans::Config
  def self.load_file(*) = FakeBench.new
end

def Series.inputs(_, plan)
  { "series" => SIM.fetch("series", "fixed"), "tasks" => TASKS.to_h { |id| [id, "digest"] },
    "profile" => "profile", "agy" => "1.6.4", "code" => { "lib/timeout_quota.rb" => "fixture" },
    "browser_tasks" => plan["cells"].map { |c| c["task"] }.uniq.first(4) }
end

class Lemans::Trial
  def stage(label)
    trace(label)
    return unless SIM["hold"] == label
    child = spawn(RbConfig.ruby, "-e", <<~'RUBY')
      trap("INT") { exit! 2 }
      File.write("child", Process.pid)
      sleep 0.02 until File.exist?("release")
    RUBY
    raise "Lost local child" unless Process.wait2(child).last.success?
  end

  def save(name, content)
    store.save_artifact(result, content.is_a?(String) ? content : JSON.generate(content), path: name)
  end

  def run
    puts "SECRET RAW RESPONSE"
    warn "SECRET CHECK OUTPUT"
    result.started_at = Time.now.utc
    @@index = defined?(@@index) ? @@index + 1 : 0
    kind = SIM.fetch("outcomes", []).fetch(@@index, "completed")
    n = agent_name[/\d/].to_i
    if restart_from
      raise unless restart_mode == :reverify
      restart!
      trace("reverify")
    else
      phase(:environment_setup) { trace("setup") }
      phase(:agent) do
        stage("solve")
        sleep SIM.fetch("seconds", 0)
        if n == 6
          (kind == "incomplete_review" ? [:critic] : [:critic, :revision]).each do |name|
            VerificationModes.phase(name)
            stage(name.to_s)
          end
        end
      end
      save("agent.patch", "private patch #{result.id}")
      save("agent.result.json", { outcome: kind.start_with?("agent_timeout") ? "agent_timeout" : "completed", streams: [[{ event: "init" }]] })
      quota = %w[agent_timeout_quota quota].include?(kind)
      diagnostic = if quota
        "AGY_ERROR: " + JSON.generate(error_code: 429, code_kind: "http", status: "RESOURCE_EXHAUSTED", short_error: "QZ-17")
      elsif kind == "uncertain"
        "Individual quota reached."
      else
        "private"
      end
      save("agent.log", diagnostic)
      save("mode_meta.json", { models: [MODEL], cli_version: "1.6.4", task: task.name,
        mode_number: n, mode_name: agent_name, tampered_files: [] })
      if n == 3
        save("phases.json", { first: "a", final: "b" })
        reports = %w[a b].map.with_index do |id, i|
          file = { path: "./app/model.rb", strict: "True" }
          file[:untyped_usages] = i if i.positive?
          coverage = { applicable: 1, covered: 1, rbi: "fresh", levels: { "app/model.rb" => "true" },
            actual: { "app/model.rb" => file } }
          JSON.generate(snapshot_id: id, unchanged_during_check: true, checkers: [{ checker: "sorbet", coverage: }])
        end
        save("verify/events.jsonl", reports.join("\n") + "\n")
      end
      usage = Lemans::Result::Usage.new(100, 30, 20, 3, nil, 0)
      if n == 6
        save("critic_initial.patch", kind == "incomplete_review" ? "private patch #{result.id}" : "initial")
        save("critic_session.json", { streams: [] })
        if kind == "incomplete_review"
          detail = "Critic unavailable: Incomplete reviewer prompt"
          save("critic.json", { status: "review_error", complete_prompt: false, critic_error: detail })
          return result.failed!(:agent_error, detail, usage:)
        end
        save("revision.log", "private")
        save("critic.json", { status: "revision_triggered", models: [MODEL], cli_version: "1.6.4",
          complete_prompt: true, tool_calls: 0, usage: { steps: 1 } })
      end
      if kind.start_with?("agent_timeout") || %w[quota uncertain].include?(kind)
        save("preflight.json", Thread.current.fetch(:verification_preflight))
        timeout = kind.start_with?("agent_timeout")
        error = timeout ? nil : (quota ? "QZ-17" : "Individual quota reached.")
        response = Lemans::Agent::Response.new(outcome: Lemans::Result::Outcome.new(timeout ? :agent_timeout : :agent_error),
          usage:, error:)
        timer = { limit_s: 5400, elapsed_s: 5400, fired: timeout }
        invocation = Struct.new(:output, :exit_code, :timer).new(diagnostic, timeout ? 124 : 3, timer)
        artifacts = {}
        response = VerificationModes::TimeoutQuota.check(response, task, invocation, artifacts, :solver)
        artifacts.each { |name, bytes| save(name, bytes) }
        return result.failed!(:agent_error, response.error, usage:) if response.error?
      end
      case kind
      when "individual_quota"
        detail = "antigravity: no successful result (exit 3): Individual quota reached. Resets in 2h40m20s."
        return result.failed!(:agent_error, detail, usage:)
      when "crash"
        exit! 9
      end
      result.completed!(kind.start_with?("agent_timeout") ? :agent_timeout : :completed, usage)
    end
    phase(:verifier) { stage("grade") }
    return result.failed!(:verifier_error, "SECRET") if kind.end_with?("verifier_error")
    save("evidence.json", { visible_exit: 1 })
    result.graded!(0.0)
  ensure
    result.finished_at = Time.now.utc
    trace("clean")
  end
end

load "./bin/run_matrix"
