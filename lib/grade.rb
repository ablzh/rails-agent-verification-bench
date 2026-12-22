# frozen_string_literal: true

# Installed only in /tests in the isolated verifier. 1 means a test failure.
# Any incomplete grading evidence uses 2 so Lemans marks the attempt invalid.
require "digest"
require "json"

logs = ENV.fetch("LOGS")
test_file = File.join(__dir__, "verification_test.rb")
evidence = {}
begin
  expected = JSON.parse(File.read(File.join(__dir__, "schemas.json"))).fetch(Digest::SHA256.file(test_file).hexdigest)
  system("bin/rails", "test")
  evidence["visible_exit"] = $?.exitstatus
  raise "visible suite interrupted" unless [0, 1].include?(evidence["visible_exit"])
  exit 1 if evidence["visible_exit"] == 1
  entry = expected["wait_for_drop_frame"] ? File.join(__dir__, "drop_frame.rb") : test_file
  system("ruby", "-Itest", "-report-lemans", entry)
  evidence["hidden_exit"] = $?.exitstatus
  if expected["wait_for_drop_frame"] && File.file?(File.join(logs, "drop_frame_timeout"))
    raise "Drop destination timed out"
  end
  raise "hidden tests interrupted" unless [0, 1].include?(evidence["hidden_exit"])
  checks = JSON.parse(File.read(File.join(logs, "checks.json")))
  actual = checks.fetch("checks")
  raise "missing or unexpected checks" unless actual.keys.sort == expected.fetch("tests")
  raise "invalid test status" unless (actual.values - ["pass", "fail", "fail (allowed)", "error", "skip"]).empty?
  raise "unexpected reward file" if File.exist?(File.join(logs, "reward.txt"))
  if evidence["hidden_exit"].zero?
    grading = checks.fetch("grading")
    raise "grading changed" unless grading["base_reward"] == expected["base_reward"] &&
                                   grading.fetch("points", {}) == expected["points"]
  end
  evidence["checks"] = actual.size
  exit evidence.fetch("hidden_exit")
rescue StandardError => e
  evidence["error"] = e.message
  warn "Incomplete grading evidence: #{e.message}"
  exit 2
ensure
  File.write(File.join(logs, "evidence.json"), JSON.generate(evidence))
end
