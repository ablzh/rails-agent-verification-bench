# frozen_string_literal: true

require "bundler/setup"
load File.expand_path("../bin/analyze", __dir__)
data = {}
60.times do |n|
  (1..6).each do |mode|
    solved = n < { 4 => 36, 5 => 39 }.fetch(mode, 30)
    data[["t#{n/3}", mode, n%3 + 1]] = { solved:, reward: solved ? 1.0 : 0.0, agent_seconds: mode, policy_clean: true }
  end
end
res = analyze_cells(data, draws: 500)
raise unless res[:contrasts].size == 5 && res[:contrasts].values.all? { |item| item[:holm_p] }
extra = res.fetch(:hooks_minus_batch)
raise unless (extra.fetch(:delta) - 0.05).abs < 1e-10 && extra[:missing_bounds] == [0.05, 0.05] &&
  !extra.key?(:holm_p) && extra[:task_ci]
raise unless render_markdown(res).include?("+5.0 pp")
data.delete(["t19", 4, 2])
data.delete(["t19", 5, 1])
extra = analyze_cells(data, draws: 100).fetch(:hooks_minus_batch)
raise unless extra[:missing_bounds] == [2.fdiv(60), 4.fdiv(60)]
puts "Five primary contrasts and separate paired Hooks minus Batch +5 pp including missing bounds passed"

require "stringio"
table = CSV.parse(<<~DATA, headers: true)
  mode_number,status,first_sorbet_state,final_sorbet_state,first_sorbet_count,final_sorbet_count,revision_patch_change
  3,terminal,warnings,clean,11,0,changed
  3,terminal,clean,suppression_risk,0,0,not_applicable
  3,terminal,warnings,unknown,1,,no_final_difference
  3,interrupted,warnings,warnings,100,100,changed
DATA
original = $stdout
begin
  $stdout = StringIO.new
  render_diagnostics(table, 4)
  output = $stdout.string
ensure
  $stdout = original
end
line = output.lines.find { |s| s.start_with?("| Type Checks | sorbet |") }
raise unless output.include?("| Type Checks | 1 | 1 | 1 | 1 |")
raise line unless line.include?("1/3 | 1/1 | 12 | 0 | 1 | 1 | 0 | 1 / 3")
raise unless output.include?("absent_cell (1)") && output.include?("suppression_risk (1)")
puts "Warning totals use measured states only and exclude interrupted attempts"
