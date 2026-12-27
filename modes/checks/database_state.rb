# frozen_string_literal: true

require "open3"
require "digest"

# Read-only. In particular, do not bring the solver's test database up to date.
module DatabaseState
  module_function

  def read(live: File.file?("/run/verification-base"))
    return { "method" => "fixture", "ready" => true } unless live
    databases = { "primary" => ["storage/test.sqlite3", "db/migrate", "db/schema_sqlite.rb"] }
    databases["saas"] = ["storage/test_saas.sqlite3", "saas/db/migrate", "saas/db/saas_schema_sqlite.rb"] if ENV["SAAS"] == "1"
    states = databases.transform_values do |path, folder, schema|
      next { "ready" => false, "reason" => "missing" } unless File.file?(path)
      text, _, ok = Open3.capture3("sqlite3", "-readonly", path,
        "SELECT version FROM schema_migrations ORDER BY version; SELECT '---'; SELECT sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY name;")
      next { "ready" => false, "reason" => "unavailable" } unless ok.success?
      versions, ddl = text.split("---\n", 2)
      applied = versions.lines(chomp: true)
      needed = Dir.glob("#{folder}/[0-9]*_*.rb").map { |p| File.basename(p).split("_").first }
      pending = needed - applied
      { "ready" => pending.empty?, "pending" => pending.sort, "applied" => Digest::SHA256.hexdigest(versions),
        "structure" => Digest::SHA256.hexdigest(ddl), "dump" => (Digest::SHA256.file(schema).hexdigest if File.file?(schema)) }
    end
    { "method" => "live_test_read_only", "ready" => states.values.all? { |s| s["ready"] }, "databases" => states }
  end
end
