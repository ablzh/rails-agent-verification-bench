# frozen_string_literal: true
# Use the verifier's entry points and independent DB and browser state.
# Only the two marked controls delay an actual Turbo frame render.
require "bundler/setup"
require_relative "../lib/replay"

STDOUT.sync = true
config = Lemans::Config.load_file(ENV.fetch("BENCH", "work/high-02/bench-ready"))
browser = config.tasks.select { |task| task.dir.join("verification_test.rb").read.include?("application_system_test_case") }
raise "Expected four browser tasks" unless browser.size == 4
clock = browser.find { |t| t.name == "ft-local-time-human-clock" }
drop = browser.find { |t| t.name == "ft-card-drop-settled-landing" }
runs = [[drop, 295], [drop, 61_291]] * 3
runs += [[drop, 295, 350], [drop, 61_291, 3500], [clock, 42_204], [clock, 42_204]]
runs += (browser - [drop]).map { |t| [t, 295] }
schemas = JSON.parse(config.root.join("verification/schemas.json").read)
failures = 0
runs.each do |task, seed, delay_ms|
  schema = schemas.fetch(Digest::SHA256.file(task.dir.join("verification_test.rb")).hexdigest)
  raise "Wrong browser synchronization" unless schema.fetch("wait_for_drop_frame", false) == (task == drop)
  entry = schema["wait_for_drop_frame"] ? "/tests/drop_frame.rb" : "/tests/verification_test.rb"
  if delay_ms
    entry = "-r#{entry} /tmp/delayed_drop_frame.rb"
  end
  command = "ruby -Itest -report-lemans #{entry} --seed #{seed}"
  task.verifier.command = delay_ms ? "FRAME_DELAY_MS=#{delay_ms} #{command}" : command
  records = nil
  delayed_count = 0
  Replay.with_submission(task, task.dir.join("solution.patch").binread) do |env, patch|
    env.upload(File.join(__dir__, "support/delayed_drop_frame.rb"), "/tmp/delayed_drop_frame.rb") if delay_ms
    res = Lemans::Trial::Verifier.new(task, env, patch).verify! do |file, name|
      if name == "checks.json"
        records = JSON.parse(file.read).fetch("checks")
      elsif name == "verifier.log"
        text = file.read
        raise "Different test seed" unless text.include?("--seed #{seed}")
        delayed_count = text.scan("Delayed destination frame").size
        puts "Offline Selenium warnings #{text.lines.grep(/WARN Selenium/).size}"
        puts text.lines.grep(/Failure:|Error:|^VerifierTest#/).map { |s| s[/\[[^\]]+\]/] }.compact
        puts text.lines.grep(/expected|Capybara::/i).map { |s| s.gsub(/[a-zA-Z0-9_-]{32,}/, "...")[0, 150] }.first(3)
      end
    end
    raise "Unexpected delay coverage" unless delayed_count == (delay_ms ? 1 : 0)
    puts "#{task.name} seed=#{seed} delay_ms=#{delay_ms || 0} score=#{res.reward} checks=#{records&.values&.tally}"
    failures += 1 unless res.reward == 1.0 && records &&
      records.keys.sort == Lemans::Trial::Verifier::TestScanner.for(task).tests.sort && records.values.all?("pass")
  end
end
abort "#{failures} unstable checks" if failures.positive?

# Hold the render permanently in a disposable verifier copy. Exercise
# grade.rb too: even if Minitest reports a failure, this must be unscored.
drop.verifier.command = <<~'SH'
  set -eu
  cp -R /tests /tmp/frame-probe
  echo 'require "/tmp/delayed_drop_frame"' >> /tmp/frame-probe/drop_frame.rb
  FRAME_DELAY_MS=0 ruby /tmp/frame-probe/grade.rb
SH
Replay.with_submission(drop, drop.dir.join("solution.patch").binread) do |env, patch|
  env.upload(File.join(__dir__, "support/delayed_drop_frame.rb"), "/tmp/delayed_drop_frame.rb")
  evidence = nil
  begin
    Lemans::Trial::Verifier.new(drop, env, patch).verify! do |file, name|
      evidence = JSON.parse(file.read) if name == "evidence.json"
    end
    raise "A stalled destination received a score"
  rescue Lemans::VerifierError
    raise unless evidence && evidence["visible_exit"] == 0 && evidence["error"] == "Drop destination timed out"
    puts "Stalled frame rejected as an ungraded verifier error"
  end
end
