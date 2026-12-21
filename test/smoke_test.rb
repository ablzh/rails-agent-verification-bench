#!/usr/bin/env ruby
# frozen_string_literal: true

# Zero-dependency smoke test for manifest digests, strata mapping, bin/verify
# snapshot capture, Mode 5 agy hooks (PreToolUse/PostToolUse/PreInvocation),
# and bin/analyze.

require "fileutils"
require "json"
require "open3"
require "tmpdir"
require "yaml"

ROOT = File.expand_path("..", __dir__)

def assert(cond, msg)
  raise "FAIL: #{msg}" unless cond
end

def run_json_hook(script, payload, env = {})
  out, err, status = Open3.capture3(env, "ruby", File.join(ROOT, script), stdin_data: JSON.generate(payload))
  assert(status.success?, "#{script} exited #{status.exitstatus}: #{err}")
  JSON.parse(out)
end

# 1. Manifest & strata integrity
out, status = Open3.capture2e("ruby", File.join(ROOT, "bin/freeze_manifest"), "--verify")
assert(status.success?, "freeze_manifest --verify failed: #{out}")

strata = YAML.safe_load_file(File.join(ROOT, "modes/strata.yml")).fetch("strata")
all_tasks = strata.values.flat_map { |s| s.fetch("tasks").map { |t| t.fetch("id") } }
assert(all_tasks.size == 20 && all_tasks.uniq.size == 20, "Expected 20 unique tasks in strata.yml, got #{all_tasks.size}")
strata.each do |name, cfg|
  cfg.fetch("skills").each do |skill|
    path = File.join(ROOT, "modes/skills", skill, "SKILL.md")
    assert(File.file?(path), "Stratum #{name} references missing skill #{skill}")
  end
end

# 2. hooks.json structure matches agy contract
hooks_cfg = JSON.parse(File.read(File.join(ROOT, "modes/hooks/hooks.json")))
m5 = hooks_cfg.fetch("mode5-verification")
assert(m5.fetch("PreToolUse").first.key?("matcher"), "PreToolUse must be grouped with matcher")
assert(m5.fetch("PostToolUse").first.key?("matcher"), "PostToolUse must be grouped with matcher")
assert(m5.fetch("PreInvocation").first.key?("command"), "PreInvocation must be a flat handler list")

# 3. PreToolUse write guards + PostToolUse/PreInvocation diagnostic delivery + hang guard
Dir.mktmpdir("verify-smoke") do |tmp|
  repo = File.join(tmp, "repo")
  log_dir = File.join(tmp, "hook-logs")
  FileUtils.mkdir_p(File.join(repo, "app/models"))
  File.write(File.join(repo, "README.md"), "seed\n")
  _, _, st = Open3.capture3("git init -q && git add -A && git -c user.name=t -c user.email=t@t commit -qm init", chdir: repo)
  assert(st.success?, "git init failed")

  env = { "HOOK_LOG_DIR" => log_dir }

  # PreToolUse denies protected edits & shell writes, allows app/test edits
  res = run_json_hook("modes/hooks/pre_tool_use.rb", { toolCall: { name: "edit_file", args: { Path: "/app/config/brakeman.ignore" } }, stepIdx: 1 }, env)
  assert(res["decision"] == "deny", "Expected deny on brakeman.ignore, got #{res}")

  res = run_json_hook("modes/hooks/pre_tool_use.rb", { toolCall: { name: "run_command", args: { CommandLine: "sed -i '' 's/a/b/' .rubocop.yml" } }, stepIdx: 2 }, env)
  assert(res["decision"] == "deny", "Expected deny on shell write to .rubocop.yml, got #{res}")

  res = run_json_hook("modes/hooks/pre_tool_use.rb", { toolCall: { name: "edit_file", args: { Path: "/app/test/models/card_test.rb" } }, stepIdx: 3 }, env)
  assert(res["decision"] == "allow", "Expected allow on app test edit, got #{res}")

  # PostToolUse on an untracked new model file captures snapshot and queues diagnostic
  new_model = File.join(repo, "app/models/card.rb")
  File.write(new_model, "class Card < ApplicationRecord; end\n")

  post_env = env.merge("HOOK_CHECK_CMD_OVERRIDE" => "echo 'Rails/UniqueValidationWithoutIndex: %{path}' && exit 1")
  res = run_json_hook("modes/hooks/post_tool_use.rb", { toolCall: { name: "write_file", args: { Path: new_model } }, stepIdx: 4, cwd: repo }, post_env)
  assert(res == {}, "PostToolUse must return {}, got #{res}")

  # PreInvocation drains pending diagnostic with strict protojson systemMessage
  res = run_json_hook("modes/hooks/pre_invocation.rb", { invocationNum: 5 }, env)
  msg = res.dig("injectSteps", 0, "systemMessage", "systemMessage")
  assert(msg&.include?("Rails/UniqueValidationWithoutIndex") && msg.include?("diag-"), "Missing injected diagnostic: #{res}")

  # Second PreInvocation must not double-deliver
  res2 = run_json_hook("modes/hooks/pre_invocation.rb", { invocationNum: 6 }, env)
  assert(res2 == {}, "Expected empty second PreInvocation, got #{res2}")

  # Hang guard kills slow checker cleanly
  timeout_env = env.merge("HOOK_CMD_TIMEOUT" => "1", "HOOK_CHECK_CMD_OVERRIDE" => "sleep 5")
  run_json_hook("modes/hooks/post_tool_use.rb", { toolCall: { name: "edit_file", args: { Path: new_model } }, stepIdx: 7, cwd: repo }, timeout_env)

  events = File.readlines(File.join(log_dir, "events.jsonl")).map { |l| JSON.parse(l) }
  types = events.map { |e| e["event"] }
  assert(types.include?("write_blocked"), "Missing write_blocked event")
  gen = events.find { |e| e["event"] == "diagnostic_generated" }
  del = events.find { |e| e["event"] == "diagnostic_delivered" }
  assert(gen && del && gen["diag_id"] == del["diag_id"], "Diagnostic ID mismatch between generated and delivered")
  assert(File.read(gen["snapshot_path"]).include?("class Card"), "Snapshot missing untracked app/models/card.rb")
  assert(types.include?("hook_timeout"), "Missing hook_timeout event")

  # 4. bin_verify snapshot capture in batch & sorbet modes
  snap_dir = File.join(tmp, "verify-snaps")
  overrides = JSON.generate(
    "database_consistency" => "echo 'MissingUniqueIndex' && exit 1",
    "archspec" => "echo 'ok'",
    "rubocop_rails" => "echo 'ok'",
    "brakeman" => "echo 'ok'"
  )
  bv_out, bv_status = Open3.capture2e(
    { "VERIFY_MODE" => "batch", "VERIFY_SNAPSHOT_DIR" => snap_dir, "VERIFY_CMD_OVERRIDE" => overrides },
    "ruby", File.join(ROOT, "modes/checks/bin_verify"),
    chdir: repo
  )
  assert(bv_status.exitstatus == 1, "Expected bin_verify batch failure, got #{bv_status.exitstatus}: #{bv_out}")
  bv_event = JSON.parse(File.readlines(File.join(snap_dir, "events.jsonl")).last)
  assert(bv_event["failed_checkers"] == ["database_consistency"], "Wrong failed_checkers: #{bv_event}")
  assert(File.read(bv_event["snapshot_path"]).include?("class Card"), "bin_verify snapshot missing untracked file")

  srb_out, srb_status = Open3.capture2e(
    { "VERIFY_MODE" => "sorbet", "VERIFY_SNAPSHOT_DIR" => snap_dir, "VERIFY_CMD_OVERRIDE" => JSON.generate("sorbet" => "echo 'No errors! Great job.'") },
    "ruby", File.join(ROOT, "modes/checks/bin_verify"),
    chdir: repo
  )
  assert(srb_status.success?, "Expected bin_verify sorbet pass: #{srb_out}")
end

# 5. bin/analyze self-test
out, status = Open3.capture2e("ruby", File.join(ROOT, "bin/analyze"), "--self-test")
assert(status.success? && out.include?("Self-test OK!"), "bin/analyze --self-test failed: #{out}")

# 6. lemans v2 6-mode extension loads and registers all 6 agents (when bundled)
if File.file?(File.join(ROOT, "Gemfile.lock"))
  mode_check = <<~RB
    require_relative "lib/modes"
    %w[mode1-baseline mode2-skills mode3-sorbet mode4-batch mode5-hooks mode6-critic].each do |name|
      raise "Missing agent: \#{name}" unless Lemans::Agents.names.include?(name)
      Lemans::Agents.lookup(name)
    end
    s = VerificationModes.stratum_for("ft-card-reactions")
    raise "Bad stratum: \#{s}" unless s[:skills] == %w[rails-schema-and-queries rails-safe-migrations]
    puts "MODES_OK"
  RB
  m_out, m_status = Open3.capture2e("bundle", "exec", "ruby", "-e", mode_check, chdir: ROOT)
  assert(m_status.success? && m_out.include?("MODES_OK"), "lib/modes.rb check failed: #{m_out}")
end

puts "ALL SMOKE TESTS PASSED!"
