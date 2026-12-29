# Exercise the real verification modes and pinned Antigravity code with synthetic, in-memory agy responses.
# Run from the benchmark root with bundle exec ruby. No I/O with an agent or Docker.
require "bundler/setup"
ENV["LEMANS_ANTIGRAVITY_AUTH_FILE"] = File.expand_path(__FILE__) # credential-free test
require_relative "../../lib/series"
ID = "12345678-1234-1234-1234-123456789012"
MODEL = "gemini-helium-high"
OBJECTION = "Location: file.rb:3\nTrigger: empty input\nImpact: raises an exception\nFix: handle empty input"
Receipt = Struct.new(:output, :duration, :exit_code) do
  def success? = exit_code == 0
  def open_output
    yield StringIO.new(output) if block_given?
  end
end
module MemorySession
  def prepare(*) = nil
  def close = nil
  def collect(id, prior:)
    transcript = Array(prior&.fetch("transcript")).dup
    if Thread.current[:prompt]
      Thread.current[:prompt].each { |s| transcript << { "type" => "USER_INPUT", "content" => s } }
      Thread.current[:prompt] = nil
    end
    Array(Thread.current[:hook_messages]).each do |page|
      transcript << { "type" => "SYSTEM_MESSAGE", "status" => "DONE", "content" => page }
    end
    Thread.current[:hook_messages] = nil
    transcript << { "step_index" => transcript.size, "type" => "PLANNER_RESPONSE", "model" => MODEL,
                    "input_tokens" => 10, "cache_read_tokens" => 20, "output_tokens" => 5 }
    { "conversation_id" => id, "transcript" => transcript, "database" => Base64.strict_encode64("SQLite format 3\0"), "subagents" => {} }
  end
end
AntigravityAgent::Session.prepend(MemorySession)
module FakeCritic
  def quota(*)
    Thread.current[:probes] = Thread.current[:probes].to_i + 1
    five, week = Thread.current[:remaining] || [95, 81]
    reset = (Time.now.utc + 3600).iso8601
    short = five == "disabled" ? "disabled\t" : "#{five}%\t#{reset}"
    parse_quota("Gemini\tFive Hour Limit Remaining\t#{short}\nGemini\tWeekly Limit Remaining\t#{week}%\t#{reset}")
  end

  def review_sandbox(*)
    yield Thread.current.fetch(:env), -> {}
  end

  def sandbox(*)
    yield Thread.current.fetch(:env)
  end
end
Provider.singleton_class.prepend(FakeCritic)
class InMemoryRunner
  attr_reader :calls
  def initialize(first)
    @first = first
    @calls = []
  end
  def exec!(command, **)
    output = case command
             when /agy --version/ then "1.6.4"
             when /changed_rb_files/ then "{}"
             when /TypeCheck\.coverage/ then '{"user_rbi":{}}'
             when /Recorder\.snapshot/ then Base64.strict_encode64("diff --git a/file b/file")
             when /ls-files/ then "a" * 64
             else ""
             end
    Receipt.new(output, 0, 0)
  end
  def upload(*args)
    return unless ["/run/review-prompt", "/run/revision-input"].include?(args.last)
    line = File.readlines(args.first)
    Thread.current[:prompt] = line.map do |row|
      data = JSON.parse(row)
      raise "Invalid transport" unless data["event"] == "user"
      data.fetch("message").fetch("content")
    end
  end
  def exec(command, timeout: nil, timer: nil, **)

    if command.include?("bin_verify --report")
      phase = command.split.last
      event = { phase:, snapshot_id: "example", unchanged_during_check: true,
                checkers: [{ checker: "sorbet", ok: true, findings: [] }],
                patch_sha256: Digest::SHA256.hexdigest("diff --git a/file b/file") }
      return Receipt.new(JSON.generate(event), 1, 0)
    end
    return Receipt.new("", 0, 0) unless command.include?("agy --mode")
    kind = command.include?("/run/review-prompt") ? :critic : (command.include?("--conversation") ? :revision : :initial)
    argv = Shellwords.split(command.split(" && ").last)
    raise "Wrong model for #{kind}" unless argv.count("--model") == 1 && argv.fetch(argv.index("--model") + 1) == MODEL
    settings = JSON.parse(argv.fetch(argv.index("--settings") + 1))
    raise "Credit fallback" unless settings["useG1Credits"] == false
    raise "Wrong workspace policy" unless settings["allowNonWorkspaceAccess"] == (kind != :critic)
    raise "API fallback" unless command.include?("-u GEMINI_API_KEY")
    @calls << [kind, timeout]
    factor = kind == :revision ? 2 : 1
    usage = { input_tokens: 10*factor, output_tokens: 5*factor, cache_read_tokens: 20*factor, thinking_tokens: 1*factor, total_tokens: 15*factor }
    id = kind == :critic ? ID.sub("1234", "5678") : ID
    Thread.current[:virtual] += (kind == :initial ? @first : 300) if Thread.current[:virtual]
    lines = [JSON.generate(event: "init", conversation_id: id)]
    if Thread.current[:stall] == kind
      lines.clear if Thread.current[:no_init]
      lines.concat(Array(Thread.current[:diagnostics]))
      timer[:fired] = Thread.current.fetch(:fired, true) if timer
      if (reason = Thread.current[:finish])
        lines << JSON.generate(event: "result", result: { conversation_id: Thread.current[:other_id] || id,
          status: "ERROR", finished_reason: reason, error: "Synthetic CLI shutdown" })
      end
      return Receipt.new(lines.join("\n"), Thread.current[:early] || timeout, 124)
    end
    if Thread.current[:reply] == :"quota_#{kind}"
      error = "Unexpected provider diagnostic QZ-17"
      lines.concat(Thread.current[:failure_lines] || ["AGY_ERROR: " + JSON.generate(short_error: error,
        error_code: 429, status: "RESOURCE_EXHAUSTED", code_kind: "http")])
      lines << JSON.generate(event: "result", result: { conversation_id: id, status: "ERROR", usage: usage, error: })
      return Receipt.new(lines.join("\n"), 60, 3)
    end
    if kind == :critic && Thread.current[:reply] == :broken_review
      lines << JSON.generate(event: "result", result: { conversation_id: id, status: "ERROR",
        usage: usage, error: "Transport interrupted", response: "APPROVED" })
      return Receipt.new(lines.join("\n"), 60, 1)
    end
    if kind == :critic && Thread.current[:reply] == :timeout
      timer[:fired] = true if timer
      return Receipt.new(lines.join("\n"), timeout, 124)
    end
    if kind == :initial && @first == 5400
      timer[:fired] = true if timer
      return Receipt.new(lines.join("\n"), @first, 124)
    end
    lines << JSON.generate(event: "result", result: { conversation_id: id, status: "SUCCESS", usage: usage, response: kind == :critic ? (Thread.current[:reply] == :quota_revision ? OBJECTION : Thread.current[:reply]) : "done" })
    Receipt.new(lines.join("\n"), kind == :initial ? @first : 300, 0)
  end
end
