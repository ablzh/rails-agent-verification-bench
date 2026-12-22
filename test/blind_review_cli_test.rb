# frozen_string_literal: true

# Exercise both native protocols through temporary stand-ins on a private PATH.
require "rbconfig"
require "stringio"
require_relative "../analysis/blind_review/reviewer"

def rejected(pattern)
  yield
rescue StandardError => e
  raise unless pattern.match?(e.message)
else
  raise "Expected #{pattern}"
end

def create_cli(dir, name, code)
  path = File.join(dir, name)
  File.write(path, "#!#{RbConfig.ruby}\n" + <<~'RUBY' + code)
    require "json"
    $stdout.sync = true
    abort "leaked key" if ENV.keys.any? { |s| s.end_with?("_API_KEY", "_AUTH_TOKEN") || s.start_with?("AGY_", "GOOGLE_", "OPENAI_") }
    abort "wrong directory" if File.exist?(".git") || File.exist?("work")
    if ARGV == ["--version"]
      puts "1.2.3"
      exit
    end
    def emit(value)
      puts JSON.generate(value)
    end
    def report(text)
      packet = JSON.parse(text)
      raise unless packet.keys.sort == %w[base_files case_id patch ticket]
      { "case_id" => packet["case_id"], "status" => "reviewed", "possible_unmasking" => false,
        "notes" => "", "findings" => [] }
    end
  RUBY
  File.chmod(0o700, path)
end

account = { "type" => "chatgpt", "planType" => "plus" }
quota = { "ordinaryUsageAllowed" => true, "rateLimits" => {
  "credits" => { "hasCredits" => false, "unlimited" => false }, "primary" => { "usedPercent" => 20 } } }
check = BlindReview::Codex.method(:available)
raise unless check.call(account, quota) == [80]
rejected(/ChatGPT login/) { check.call({ "type" => "apiKey" }, quota) }
rejected(/unavailable/) { check.call(account, quota.merge("ordinaryUsageAllowed" => nil)) }
rejected(/credit fallback/) { check.call(account, quota.merge("rateLimits" => { "credits" => { "hasCredits" => true } })) }
rejected(/credit fallback/) { check.call(account, quota.merge("rateLimits" => {})) }
quota["rateLimits"]["secondary"] = { "usedPercent" => 95 }
rejected(/reserve/) { check.call(account, quota) }
limits = "Gemini\tFive Hour Limit Remaining\t70%\tlater\nGemini\tWeekly Limit Remaining\t88%\tlater\n"
raise unless BlindReview::Antigravity.available(limits, "Gemini") == [70, 88]
rejected(/quota/) { BlindReview::Antigravity.available(limits, "Claude") }
rejected(/reserve/) { BlindReview::Antigravity.available(limits.gsub("70%", "2%"), "Gemini") }

packet = { "ticket" => "ticket", "base_files" => {}, "patch" => "synthetic", "case_id" => "a" * 32 }
before = ENV.to_h
Dir.mktmpdir do |dir|
  create_cli(dir, "codex", <<~'RUBY')
    abort unless ARGV.first == "app-server" && ARGV.include?("stdio://") && ARGV.include?('forced_login_method="chatgpt"')
    while (line = STDIN.gets)
      request = JSON.parse(line)
      params = request["params"]
      id = request["id"]
      case request["method"]
      when "initialize"
        emit(id: id, result: {})
      when "initialized"
        next
      when "account/read"
        emit(id: id, result: { account: { type: "chatgpt", planType: "pro" } })
      when "account/rateLimits/read"
        emit(id: id, result: { ordinaryUsageAllowed: true, rateLimits: {
          credits: { hasCredits: false, unlimited: false }, primary: { usedPercent: 5 } } })
      when "thread/start"
        raise unless params["ephemeral"] && params["sandbox"] == "read-only" && params["approvalPolicy"] == "never"
        emit(id: id, result: { thread: { id: "abc" }, approvalPolicy: "never", model: params.fetch("model"),
          modelProvider: "openai", sandbox: { type: "readOnly" } })
      when "turn/start"
        raise unless params.dig("outputSchema", "additionalProperties") == false
        result = report(params.dig("input", 0, "text"))
        emit(id: id, result: { turn: { id: "turn" } })
        emit(method: "item/completed", params: { item: { type: "agentMessage", text: JSON.generate(result) } })
        emit(method: "thread/tokenUsage/updated", params: { tokenUsage: { total: { inputTokens: 50, outputTokens: 4 } } })
        emit(method: "turn/completed", params: { turn: { id: "turn", status: "completed" } })
      else
        abort
      end
    end
  RUBY
  create_cli(dir, "agy", <<~'RUBY')
    case ARGV.first
    when "models"
      puts "gemini-test\nclaude-test"
    when "usage"
      puts "Gemini\tFive Hour Limit Remaining\t70%\tlater\nGemini\tWeekly Limit Remaining\t88%\tlater"
      puts "Claude\tFive Hour Limit Remaining\t1%\tlater\nClaude\tWeekly Limit Remaining\t50%\tlater"
    else
      abort unless JSON.parse(ARGV.fetch(ARGV.index("--settings") + 1)).fetch("useG1Credits") == false
      abort unless File.read(".agents/hooks.json").include?("PreToolUse")
      model = ARGV.fetch(ARGV.index("--model") + 1)
      emit(event: "init", conversation_id: "a", init: { model: model })
      messages = STDIN.readlines.map { |line| JSON.parse(line).dig("message", "content") }
      text = messages.map { |part| part.sub(/\APart \d+\/\d+\..*?\n/, "") }.join
      answer = report(text.split("\n\n{").last.prepend("{"))
      messages[0...-1].each { emit(event: "result", result: { conversation_id: "a", status: "SUCCESS", response: "ACK" }) }
      emit(event: "result", result: { conversation_id: "a", status: "SUCCESS",
        response: JSON.generate(answer), structured_output: answer, usage: { input_tokens: 50, output_tokens: 4 } })
    end
  RUBY
  ENV.update("HOME" => dir, "PATH" => dir, "OPENAI_API_KEY" => "sentinel", "GEMINI_API_KEY" => "sentinel",
    "AGY_ADC_AUTH" => "true", "GOOGLE_GEMINI_BASE_URL" => "sentinel")
  %w[codex agy].each { |name| FileUtils.mkdir_p("#{dir}/.local/share/rails-blind-review/#{name}") }
  primary = BlindReview::Codex.new("primary", "gpt-test")
  gemini = BlindReview::Antigravity.new("gemini", "gemini-test")
  claude = BlindReview::Antigravity.new("claude", "claude-test")
  raise unless primary.session == [95] && gemini.session == [70, 88]
  rejected(/reserve/) { claude.session(packet) { raise "Should stop before submission" } }
  rejected(/tool/) { primary.notification("method" => "item/started", "params" => { "item" => { "type" => "commandExecution" } }) }
  rejected(/model/) { gemini.decode(StringIO.new(JSON.generate(event: "init", init: { model: "wrong" })), 1) }
  [primary, gemini].each do |client|
    sent = false
    response = client.session(packet) { sent = true }
    raise unless sent && response.dig("report", "case_id") == packet["case_id"] && response.dig("usage", "input_tokens") == 50
  end
  large = packet.merge("patch" => "я" * 140_000)
  raise unless gemini.session(large) { true }.dig("report", "case_id") == packet["case_id"]
  settings = "#{dir}/.local/share/rails-blind-review/agy/.gemini/antigravity-cli"
  FileUtils.mkdir_p(settings)
  File.write("#{settings}/settings.json", JSON.generate(modelProvider: "gemini"))
  rejected(/billing/) { gemini.session(packet) { raise "Unexpected model request" } }
ensure
  ENV.replace(before)
end
puts "Subscription CLI simulations passed"
