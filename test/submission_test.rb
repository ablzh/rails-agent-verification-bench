# frozen_string_literal: true

require_relative "support/agy_fixture"
require "pathname"

class Submitted < InMemoryRunner
  attr_reader :reports, :uploads
  def initialize
    super(600)
    @reports, @uploads = [], {}
  end

  def upload(local, path)
    @uploads[path] = File.binread(local) if File.file?(local)
  end

  def exec(cmd, **opts)
    if cmd.include?("/opt/verify/checks/bin_verify") && !cmd.include?("agy --mode")
      phase = @reports.empty? ? "first" : "final"
      @reports << phase
      return Receipt.new("", opts[:timeout], 124) if Thread.current[:check] == :timeout
      issue = Thread.current[:check] == :dirty
      scan = { "checker" => "sorbet", "ok" => !issue, "findings" => issue ?
        [{ "path" => "a.rb", "line" => 9, "message" => "Unexpected String", "rule" => "7002" }] : [] }
      scan.merge!("ok" => false, "error" => "incomplete") if Thread.current[:check] == :incomplete
      snapshot = { "phase" => phase, "snapshot_id" => "verify-#{phase}", "checkers" => [scan],
        "patch_sha256" => Digest::SHA256.hexdigest("diff --git a/file b/file"), "unchanged_during_check" => true }
      return Receipt.new(JSON.generate(snapshot), 2, 0)
    end
    if cmd.include?("agy --mode") && cmd.include?("--conversation")
      Thread.current[:prompt] = [JSON.parse(@uploads.fetch("/run/revision-input")).dig("message", "content")]
      Thread.current[:prompt].first.chop! if Thread.current[:corrupt]
    end
    super
  end
end

profile = Struct.new(:timeout, :step_limit, :exec_timeout, :max_output_tokens, :cost_limit).new(5400)
task = Struct.new(:name, :environment, :instruction).new("ft-card-reactions", Struct.new(:workdir).new("/app"), "Synthetic ticket")
(3..5).each do |mode|
  %i[clean dirty timeout corrupt incomplete].each do |kind|
    env = Submitted.new
    Thread.current[:check] = kind == :corrupt ? :dirty : kind
    Thread.current[:corrupt] = kind == :corrupt
    agent = VerificationModes.const_get("Mode#{mode}Agent").new(profile:, model: MODEL)
    agent.define_singleton_method(:model_price) { |_| nil }
    agent.define_singleton_method(:prepare_mode!) { |*| }
    agent.install(task, env)
    res = agent.run(task, env) {}
    phases = JSON.parse(res.artifacts.fetch("phases.json"))
    raise unless res.artifacts["first.patch"] && res.artifacts["final.patch"]
    case kind
    when :clean
      raise unless env.calls.size == 1 && phases["reason"] == "clean" && env.reports == ["first"]
    when :dirty
      raise res.error.to_s unless !res.error? && env.calls.map(&:first) == %i[initial revision] &&
        phases["delivered"] && env.reports == %w[first final] && res.usage.steps == 2
    when :incomplete
      raise unless !res.error? && env.calls.size == 1 && phases["reason"] == "incomplete" &&
        env.reports == %w[first final] && phases["final_status"] == "incomplete"
    when :timeout
      raise unless !res.error? && env.calls.size == 1 && phases["reason"] == "check_timeout"
    when :corrupt
      raise unless res.error? && phases["delivered"] == false && env.calls.size == 2
    end
  end
end
puts "One automatic return for modes 3–5, clean reuse, failed transfer and exhausted check budget passed"
