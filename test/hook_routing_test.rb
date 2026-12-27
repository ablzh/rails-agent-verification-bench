# frozen_string_literal: true

require "tmpdir"
require "fileutils"
require "open3"
require "json"

Dir.mktmpdir("routes") do |tmp|
  ENV["HOOK_LOG_DIR"] = "#{tmp}/logs"
  ENV["HOOK_CHECK_CMD_OVERRIDE"] = "echo 'Example: %{path}' && exit 1"
  require_relative "../modes/hooks/paths"

  root = "#{tmp}/repo"
  FileUtils.mkdir_p("#{root}/app/services")
  Dir.chdir(root) do
    File.write("seed", "1")
    raise unless system("git init -q && git add seed && git -c user.name=x -c user.email=x@y commit -qm initial")
    expected = HookPaths::FULL.sort
    %w[app/services/job.rb db/migrate/20990101110000_a.rb config/initializers/a.rb saas/app/jobs/x.rb].each do |p|
      raise p unless HookPaths.select_tools([p]).sort == expected
    end
    raise unless HookPaths.select_tools(["test/models/c.rb"]) == ["rubocop_rails"]
    raise unless HookPaths.select_tools(["app/views/edit.html.erb"]) == ["brakeman"]
    raise unless HookPaths.select_tools(%w[README.md docs/index.md x.jpg a.css]).empty?
    raise if HookPaths.select_tools(["db/schema_sqlite.rb"]).include?("rubocop_rails")
    raise unless HookPaths.select_tools(%w[Gemfile foo.unknown]).sort == expected
    raise unless HookPaths.select_tools(%w[app/services/job.rb app/views/index.erb]).sort == expected

    call = lambda do |name, owner, id = "1", **extra|
      payload = { conversationId: owner, rootConversationId: "root", stepIdx: 1, cwd: root,
        toolCall: { name: "run_command", id:, args: { CommandLine: "echo edit" } } }.merge(extra)
      stdout, err, st = Open3.capture3("ruby", File.expand_path("../modes/hooks/#{name}.rb", __dir__), stdin_data: JSON.generate(payload))
      raise err unless st.success?
      JSON.parse(stdout)
    end
    call.call("initialize_workspace", "root")
    call.call("pre_tool_use", "alice")
    call.call("pre_tool_use", "bob")
    raise "Clashing call keys" unless Dir["#{HookPaths::QUEUE}/before-*"].size == 2
    file = "app/services/x.rb"
    File.write(file, "one")
    call.call("post_tool_use", "alice")
    File.write(file, "two")
    call.call("post_tool_use", "bob")
    raise "Stale delivery" unless call.call("pre_invocation", "alice").empty?
    raise "Wrong author" unless call.call("pre_invocation", "root").empty?
    # A stop of a turn, including a fully idle turn, is not a terminal session signal.
    call.call("stop", "bob", fullyIdle: true)
    raise unless call.call("pre_invocation", "root").empty?
    deliver = call.call("pre_invocation", "bob").fetch("injectSteps")
    raise unless deliver.to_s.include?("Example")
    HookPaths.finished("root", "bob")
    raise unless call.call("pre_invocation", "root").empty?

    call.call("pre_tool_use", "alice", "2")
    File.write(file, "three")
    call.call("post_tool_use", "alice", "2")
    HookPaths.finished("root", "alice")
    raise unless call.call("pre_invocation", "root").fetch("injectSteps").to_s.include?("Example")
    raise unless call.call("pre_invocation", "root").empty?

    call.call("pre_tool_use", nil, "3")
    File.write(file, "four")
    call.call("post_tool_use", nil, "3")
    raise unless call.call("pre_invocation", "root").empty?
    call.call("pre_tool_use", "root", "4")
    File.rename(file, "app/services/renamed.rb")
    call.call("post_tool_use", "root", "4")
    File.write("app/services/renamed.rb", "background")
    raise unless call.call("pre_invocation", "root").empty?
    # Neither concurrent shell command uniquely explains the whole new tree.
    call.call("pre_tool_use", "alice", "5")
    call.call("pre_tool_use", "bob", "5")
    File.write("app/services/conflict.rb", "mixed")
    File.write("app/services/other.rb", "mixed")
    call.call("post_tool_use", "alice", "5")
    call.call("post_tool_use", "bob", "5")
    raise "Ambiguous author" unless call.call("pre_invocation", "alice").empty? && call.call("pre_invocation", "bob").empty?
    data = File.readlines("#{HookPaths::DIR}/events.jsonl").map { |line| JSON.parse(line) }
    raise data.select { |x| x["error"] }.inspect if data.any? { |e| e["event"].end_with?("_error") }
    checks = data.select { |e| e["checkers"] }
    raise unless checks.any? { |e| e["paths"].size == 2 && e["concurrent_edits"] && e["author"].nil? && e["paths"].include?("app/services/conflict.rb") }
    raise unless checks.any? { |e| e["paths"].sort == %w[app/services/renamed.rb app/services/x.rb] }
    raise unless data.any? { |e| e["reason"] == "unknown_author" } && data.any? { |e| e["reason"] == "stale" }
    raise unless data.count { |e| e["event"] == "diagnostic_sent" } == 2
  end
end
puts "Selection, call isolation, stale/unknown authors, deferred edits, rename, parent fallback and single delivery passed"
