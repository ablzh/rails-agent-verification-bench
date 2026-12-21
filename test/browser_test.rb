# frozen_string_literal: true
# Run the unmodified browser tests with the order of a known failure, then
# with the study seed. Use independent DB and browser state every time.
require "bundler/setup"
require_relative "../lib/replay"

STDOUT.sync = true
config = Lemans::Config.load_file(ENV.fetch("BENCH", "work/bench-ready"))
browser = config.tasks.select { |task| task.dir.join("verification_test.rb").read.include?("application_system_test_case") }
raise "Expected four browser tasks" unless browser.size == 4
clock = browser.find { |t| t.name == "ft-local-time-human-clock" }
runs = [[clock, 42_204], [clock, 42_204]] + browser.map { |t| [t, 295] }
drop = browser.find { |t| t.name == "ft-card-drop-settled-landing" }
runs = [[drop, 295], [drop, 295]] + runs
failures = 0
runs.each do |task, seed|
  task.verifier.command = "ruby -Itest -report-lemans /tests/verification_test.rb --seed #{seed}"
  records = nil
  Replay.with_submission(task, task.dir.join("solution.patch").binread) do |env, patch|
    res = Lemans::Trial::Verifier.new(task, env, patch).verify! do |file, name|
      if name == "checks.json"
        records = JSON.parse(file.read).fetch("checks")
      elsif name == "verifier.log"
        text = file.read
        raise "Different test seed" unless text.include?("--seed #{seed}")
        puts "Offline Selenium warnings #{text.lines.grep(/WARN Selenium/).size}"
        puts text.lines.grep(/Failure:|Error:|^VerifierTest#/).map { |s| s[/\[[^\]]+\]/] }.compact
        puts text.lines.grep(/expected|Capybara::/i).map { |s| s.gsub(/[a-zA-Z0-9_-]{32,}/, "...")[0, 150] }.first(3)
      end
    end
    puts "#{task.name} seed=#{seed} score=#{res.reward} checks=#{records&.values&.tally}"
    failures += 1 unless res.reward == 1.0 && records &&
      records.keys.sort == Lemans::Trial::Verifier::TestScanner.for(task).tests.sort && records.values.all?("pass")
  end
end
abort "#{failures} unstable checks" if failures.positive?
