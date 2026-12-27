# frozen_string_literal: true

require "tmpdir"
require_relative "../modes/checks/type_check"
require_relative "../lib/process_metrics"

# File-table JSON omits the counter for a checked file with zero usages.
# Exercise the same snapshot selection and CSV columns as the runner.
def usage_column(rows, covered: 2, error: nil, unchanged: true)
  scope = { "applicable" => 2, "covered" => covered, "rbi" => "fresh",
    "levels" => { "a.rb" => "true", "b.rb" => "strict" }, "actual" => rows }
  tool = { "checker" => "sorbet", "coverage" => scope, "error" => error }
  event = { "snapshot_id" => "draft", "unchanged_during_check" => unchanged, "checkers" => [tool] }
  columns = ProcessMetrics.columns({}, [], [event], { "first" => "draft" }, [], {})
  raise "Unexpected final measurement" unless columns.fetch("final_sorbet_untyped_usages").nil?
  columns.fetch("first_sorbet_untyped_usages")
end

rows = { "a.rb" => { "path" => "./a.rb", "sigil" => "False", "strict" => "True" },
         "b.rb" => { "path" => "./b.rb", "strict" => "Strict" } }
raise "Omitted zeros were lost" unless usage_column(rows) == 0
rows["b.rb"]["untyped_usages"] = 3
raise "Omitted zero hid measured counts" unless usage_column(rows) == 3
raise if usage_column(rows, covered: 1) || usage_column(rows, error: "timeout") || usage_column(rows, unchanged: false)
raise if usage_column(rows.except("a.rb")) || usage_column(rows.merge("a.rb" => nil))
[{}, { "strict" => "False" }, { "strict" => "Ignore" }, { "path" => "c.rb" },
 { "untyped_usages" => nil }, { "untyped_usages" => -1 }, { "untyped_usages" => "0" }].each do |invalid|
  file = invalid.empty? ? {} : rows["a.rb"].merge(invalid)
  raise "Unknown usage became a measurement" unless usage_column(rows.merge("a.rb" => file)).nil?
end
puts "Omitted zero counters, mixed usage, incomplete coverage and failed checks are distinct"

Dir.mktmpdir do |overlay|
  lock = "PATH\n  remote: /app/saas\nPATH\n  remote: /app/vendor/gems/queenbee\nPATH\n  remote: /usr/local/bundle/gems/foo\n"
  File.write("#{overlay}/Gemfile.lock", lock)
  File.write("#{overlay}/Gemfile", "# fixture")
  # Isolate the filesystem contract from Bundler on the host. Docker tests
  # exercise real local resolution for all twenty prepared applications.
  fake = File.join(overlay, "bundle")
  File.write(fake, %Q{#!/bin/sh\ntest "$*" = "lock --local" && test "$BUNDLE_FROZEN" = false\n})
  File.chmod(0o755, fake)
  saved = ENV["PATH"]
  ENV["PATH"] = "#{overlay}:#{saved}"
  TypeCheck.with_bundle(overlay, overlay) do |vars|
    gemfile = vars.fetch("BUNDLE_GEMFILE")
    raise unless File.read(gemfile) == "# fixture" && vars["BUNDLE_FROZEN"] == "true"
    raise unless File.read("#{gemfile}.lock") == lock.gsub("/app/", "#{overlay}/")
    raise if gemfile == "#{overlay}/Gemfile"
  end
  ENV["PATH"] = saved
  raise unless File.read("#{overlay}/Gemfile.lock") == lock
end
puts "Scratch bundle relocates only application paths and keeps the verifier lock intact"

Dir.mktmpdir do |dir|
  Dir.chdir(dir) do
    %w[app lib test db saas/app].each { |part| FileUtils.mkdir_p(["current/#{part}", "task/#{part}"]) }
    %w[app/a.rb lib/b.rb test/a.rb db/schema.rb saas/app/c.rb].each { |path| File.write("current/#{path}", "x\n") }
    File.write("task/lib/b.rb", "# typed: strict\n")
    File.write("task/app/removed.rb", "x\n")
    3.times { |i| File.write("current/app/added#{i}.rb", "x\n") }
    old = TypeCheck.files("task")
    report = TypeCheck.scope(old, TypeCheck.files("current"), saas: false)
    raise report.inspect unless report["changed_rb_files"] == 8 && report["applicable"] == 5 &&
      report["typed_true_or_above"].zero? && report["removed"] == ["app/removed.rb"] &&
      report.dig("levels", "lib/b.rb") == "strict" && report.fetch("downgrades") == ["lib/b.rb"]
    63.times { |i| File.write("current/app/other#{i}.rb", "T.untyped\n") }
    report = TypeCheck.scope(old, TypeCheck.files("current"), saas: true)
    raise unless report["changed_rb_files"] == 71 && report["levels"].size == 69 &&
      report["typed_true_or_above"].zero? && report["untyped"] == 63
    File.write("current/app/a.rb", "# typed: ignore\n")
    File.write("current/app/added1.rb", "# typed: strong\n")
    report = TypeCheck.scope(old, TypeCheck.files("current"), saas: true)
    raise unless report["levels"].values_at("app/a.rb", "app/added1.rb") == %w[true strong]
    raise unless TypeCheck.scope({}, {}, saas: false)["covered"].nil?
  end
end
puts "Effective floors, removals, scope and source sigils separated on 8 and 71 files"
