# frozen_string_literal: true

require "tmpdir"
require_relative "../modes/checks/type_check"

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
