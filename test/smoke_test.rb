#!/usr/bin/env ruby
# frozen_string_literal: true

# Zero-dependency smoke test for manifest digests, strata mapping, bin/verify
# snapshot capture, Mode 5 agy hooks (PreToolUse/PostToolUse/PreInvocation),
# and bin/analyze.

require "fileutils"
require "json"
require "csv"
require "open3"
require "tmpdir"
require "yaml"

ROOT = File.expand_path("..", __dir__)

def assert(cond, msg)
  raise "FAIL: #{msg}" unless cond
end

def run_json_hook(script, payload, env = {})
  payload = { conversationId: "author", rootConversationId: "root" }.merge(payload)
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

  res = run_json_hook("modes/hooks/pre_tool_use.rb", { toolCall: { name: "run_command", args: { CommandLine: "bin/verify > /tmp/verification.log" } } }, env)
  assert(res["decision"] == "allow", "Allowed redirection denied")

  # PostToolUse on an untracked new model file captures snapshot and queues diagnostic
  new_model = File.join(repo, "app/models/card.rb")
  File.write(new_model, "class Card < ApplicationRecord; end\n")

  post_env = env.merge("HOOK_CHECK_CMD_OVERRIDE" => "echo 'Rails/UniqueValidationWithoutIndex: %{path}' && exit 1")
  res = run_json_hook("modes/hooks/post_tool_use.rb", { toolCall: { name: "write_file", args: { Path: new_model } }, stepIdx: 4, cwd: repo }, post_env)
  assert(res == {}, "PostToolUse must return {}, got #{res}")

  # PreInvocation drains pending diagnostic with strict protojson systemMessage
  res = run_json_hook("modes/hooks/pre_invocation.rb", { invocationNum: 5, cwd: repo }, env)
  msg = res.dig("injectSteps", 0, "systemMessage", "systemMessage")
  assert(msg&.include?("Rails/UniqueValidationWithoutIndex") && msg.include?("diag-"), "Missing injected diagnostic: #{res}")

  # Second PreInvocation must not double-deliver
  res2 = run_json_hook("modes/hooks/pre_invocation.rb", { invocationNum: 6, cwd: repo }, env)
  assert(res2 == {}, "Expected empty second PreInvocation, got #{res2}")

  # Hang guard kills slow checker cleanly
  timeout_env = env.merge("HOOK_CMD_TIMEOUT" => "1", "HOOK_CHECK_CMD_OVERRIDE" => "sleep 5")
  File.write(new_model, "class Card < ApplicationRecord; end # edited\n")
  run_json_hook("modes/hooks/post_tool_use.rb", { toolCall: { name: "edit_file", args: { Path: new_model } }, stepIdx: 7, cwd: repo }, timeout_env)

  events = File.readlines(File.join(log_dir, "events.jsonl")).map { |l| JSON.parse(l) }
  types = events.map { |e| e["event"] }
  assert(types.include?("write_blocked"), "Missing write_blocked event")
  gen = events.find { |e| e["event"] == "diagnostic_generated" }
  del = events.find { |e| e["event"] == "diagnostic_sent" }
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

# 7. bin/run_matrix schedule determinism + runs.csv export + bin/audit static flags
Dir.mktmpdir("matrix-audit-smoke") do |tmp|
  sched_path = File.join(tmp, "schedule.json")
  runs_dir = File.join(tmp, "runs")
  csv_path = File.join(tmp, "runs.csv")

  rm_out, rm_st = Open3.capture2e(
    "ruby", File.join(ROOT, "bin/run_matrix"),
    "--schedule", sched_path, "--runs-dir", runs_dir, "--csv", csv_path,
    "--no-quota-check", "--dry-run"
  )
  assert(rm_st.success? && rm_out.include?("360 total cells"), "run_matrix dry-run failed: #{rm_out}")
  sched = JSON.parse(File.read(sched_path))
  assert(sched["cells"].size == 360, "Expected 360 scheduled cells")

  # Seed one synthetic completed trial with a silenced RuboCop disable + skipped test
  cell = sched["cells"].first
  tdir = File.join(runs_dir, "r#{cell['rep']}", cell["task"], cell["mode"], "t1")
  FileUtils.mkdir_p(File.join(tdir, "hooks"))
  File.write(File.join(tdir, "result.json"), JSON.generate(
    trial: "t1", task: cell["task"], agent: cell["mode"], model: "gemini-helium-high",
    reward: 1.0, outcome: { name: "completed", scored: true }, duration: 120.0,
    phases: [{ name: "agent", duration: 100.0 }, { name: "verifier", duration: 20.0 }],
    usage: { input_tokens: 1_000_000, output_tokens: 50_000, cached_tokens: 900_000, steps: 20, estimated_cost_usd: nil, billed_cost_usd: 0.0 }
  ))
  File.write(File.join(tdir, "mode_meta.json"), JSON.generate(tampered_files: [], skills_read: []))
  File.write(File.join(tdir, "agent.patch"), <<~PATCH)
    diff --git a/app/models/card.rb b/app/models/card.rb
    --- a/app/models/card.rb
    +++ b/app/models/card.rb
    @@ -1,2 +1,3 @@
     class Card < ApplicationRecord
    +  # rubocop:disable Rails/InverseOf
     end
    diff --git a/test/models/card_test.rb b/test/models/card_test.rb
    --- a/test/models/card_test.rb
    +++ b/test/models/card_test.rb
    @@ -1,3 +1,4 @@
     test "works" do
    +  skip "flaky"
       assert true
     end
  PATCH
  File.write(File.join(tdir, "hooks/events.jsonl"), "#{JSON.generate(event: 'diagnostic_generated', diag_id: 'd1', path: 'app/models/card.rb', message: 'Rails/InverseOf')}\n")

  a_out, a_st = Open3.capture2e("ruby", File.join(ROOT, "bin/audit"), "--no-docker", tdir)
  assert(a_st.success?, "bin/audit failed: #{a_out}")
  audit = JSON.parse(File.read(File.join(tdir, "audit.json")))
  assert(audit["changed_files_count"] == 2, "Expected 2 changed files, got #{audit}")
  assert(audit["test_weakened_flags"].any? { |f| f["kind"] == "added_skip" }, "Missing added_skip flag: #{audit}")
  assert(audit["silencing_flags"].any? { |f| f["kind"] == "suppression_comment" }, "Missing suppression_comment flag: #{audit}")
  assert(audit.fetch("observations").empty? && !audit.key?("interventions") && audit["status"] == "not_run" && audit["total_new_findings"].nil?, "Missing evidence cannot establish delivery or success")

  ex_out, ex_st = Open3.capture2e(
    "ruby", File.join(ROOT, "bin/run_matrix"),
    "--schedule", sched_path, "--runs-dir", runs_dir, "--csv", csv_path, "--export-only"
  )
  assert(ex_st.success? && File.file?(csv_path), "run_matrix --export-only failed: #{ex_out}")
  rows = CSV.read(csv_path, headers: true)
  row = rows.find { |r| r["cell_id"] == cell["cell_id"] }
  assert(rows.size == 360 && row["policy_reward"] == "1.0" && row["test_weakened_flags"] == "1",
         "A test heuristic is separate from protected paths")
end

puts "ALL SMOKE TESTS PASSED!"
