# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "json"

Dir.mktmpdir("hook-inputs") do |tmp|
  ENV["HOOK_LOG_DIR"] = "#{tmp}/logs"
  ENV["VERIFY_ROOT"] = "#{tmp}/verify"
  ENV["HOOK_CHECK_CMD_OVERRIDE"] = "echo 'Example: %{path}' && exit 1"
  require_relative "../modes/hooks/checks"
  require_relative "../lib/delivery"

  FileUtils.mkdir_p(["#{tmp}/repo", "#{tmp}/verify/checks"])
  Dir.chdir("#{tmp}/repo") do
    FileUtils.mkdir_p(%w[test/models/account docs/api/sections app/models db])
    File.write("seed", "1")
    raise unless system("git init -q && git add seed && git -c user.name=x -c user.email=x@y commit -qm initial")
    who = { "conversationId" => "child", "rootConversationId" => "root", "cwd" => Dir.pwd }
    history = -> { File.readlines("#{HookPaths::DIR}/events.jsonl").map { |s| JSON.parse(s) } }
    HookPaths.initialise(Dir.pwd)
    edit = lambda do |path|
      call = who.merge("toolCall" => { "id" => SecureRandom.hex(3), "name" => "edit_file" })
      HookPaths.before(call)
      File.write(path, SecureRandom.hex(3))
      HookChecks.run(call)
      history.call.last
    end
    test = "test/models/account/incineratable_test.rb"
    doc = "docs/api/sections/reactions.md"
    first = edit.call(test)
    raise unless edit.call(doc)["selected"] == []
    raise unless HookPaths.drain(who.merge("conversationId" => "root")).empty?
    raise "Lost current lint after a documentation edit" unless HookPaths.drain(who).join.include?(first["diag_id"])
    raise unless HookPaths.drain(who).empty?
    ["#{tmp}/verify/checks/rubocop_behavioral.yml", "#{tmp}/verify/Gemfile.lock",
     "#{tmp}/verify/baseline.json", ".rubocop.yml", "Gemfile.lock", "db/schema.rb", test].each do |input|
      edit.call(test)
      File.write(input, input.end_with?(".json") ? "{}" : SecureRandom.hex(3))
      raise "Delivered stale lint after #{input}" unless HookPaths.drain(who).empty? && history.call.last["reason"] == "stale"
      HookPaths.initialise(Dir.pwd)
    end

    mixed = edit.call("app/models/example.rb")
    edit.call(doc)
    messages = HookPaths.drain(who)
    only = Feedback.rows(mixed).find { |r| r["checker"] == "rubocop_rails" }
    raise unless only["number"] > 1 && messages.join.lines.grep(/^\[diag-/).map(&:strip) == [only["text"]]
    native = { "conversation_id" => "root", "transcript" => [], "subagents" => {
      "child" => { "transcript" => [{ "type" => "SYSTEM_MESSAGE", "status" => "DONE", "content" => messages.join("\n") }] }
    } }
    trace = Delivery.trace(native, [mixed], hooks: history.call)
    raise unless trace.select { |r| r["intended"].any? }.map { |r| r["number"] } == [only["number"]]
    raise unless trace.count { |r| r["receipts"].any? } == 1

    # Make a second writer change inputs while the checker process is running.
    [doc, test, "Gemfile"].each do |path|
      ENV["HOOK_CHECK_CMD_OVERRIDE"] = "echo change >> #{path}; echo 'Example: %{path}'; exit 1"
      row = edit.call(test)
      raise "Expected project change" if row["unchanged_during_check"]
      raise "Wrong lint validity during check" unless HookPaths.drain(who).any? == (path == doc)
      HookPaths.initialise(Dir.pwd)
    end
    puts "Local lint survived documentation edits at both boundaries. Mixed reports retained numbering and recipient."
  end
end
