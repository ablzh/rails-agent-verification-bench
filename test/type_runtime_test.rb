# frozen_string_literal: true

require "bundler/setup"
require_relative "../lib/replay"
require_relative "../lib/provider"

STDOUT.sync = true
config = Lemans::Config.load_file(ENV.fetch("BENCH", "work/high-02/bench-ready"))
task = config.tasks.find { |t| t.name == "ft-card-reactions" }
sample = nil
diff = nil

CheckEnvironment.offline(task) do |env|
  CheckEnvironment.install(env, task)
  CheckEnvironment.types(env)
  env.exec!(<<~'SH')
    set -eu
    chmod 755 /opt/verify
    chmod -R a+rX /opt/verify/checks
    chmod 644 /opt/verify/baseline.json
    git init -q
    git add -A -- . ':(exclude)sorbet/'
    git -c user.name=t -c user.email=t@t commit -qm prepared --allow-empty
    mkdir -p sorbet/rbi/custom
    echo '# typed: true' >sorbet/rbi/custom/draft.rbi
    chown -R solver:solver /app
  SH
  scan = lambda do
    cmd = %q{ruby -r/opt/verify/checks/findings -e 'puts JSON.generate(Findings.run("sorbet"))'}
    JSON.parse(env.exec!(Provider.run_as_solver("/home/solver", cmd), timeout: 240).output)
  end
  path = "app/services/typed_probe.rb"
  env.exec!(<<~'SH')
    mkdir -p app/services
    cat >app/services/typed_probe.rb <<'RUBY'
    # typed: true
    class TypedProbe
      #: (Integer) -> String
      def describe(n) = n.to_s
      #: () -> Integer
      def wrong = "bad"
      #: (String?) -> String
      def nilable(x) = x.upcase
      def missing = "".unknown_method
    RUBY
    for i in {1..10}; do echo "  def issue$i = describe(\"bad$i\")"; done >> app/services/typed_probe.rb
    echo end >> app/services/typed_probe.rb
  SH
  %w[true absent false ignore strict].each do |level|
    env.exec!("sed -i '/^# typed:/d' #{path} && sed -i '1i ##{level == "absent" ? " probe" : " typed: #{level}"}' #{path}")
    result = scan.call
    raise result["error"] if result["error"]
    data = result.fetch("coverage")
    source = data.dig("changed", path, "sigil")
    actual = data.dig("actual", path, "strict").downcase
    raise unless source.to_s == (level == "absent" ? "" : level) && actual == (level == "strict" ? level : "true")
    rules = result.fetch("findings").map { |row| row.fetch("rule") }.tally
    puts "Source #{level}, checked #{actual}, rules #{rules}, untyped metrics #{data["actual"][path]}"
    raise "Signature regression" unless rules.fetch("7002", 0) >= 10 && rules.key?("7005") && rules.fetch("7003", 0) >= 2
    raise unless data["covered"] == 1 && data["rbi"] == "fresh" && data["user_rbi"].size == 1
    sample = result
  end
  diff = env.exec!(%q{git -c safe.directory=/app add -N app/services && git -c safe.directory=/app diff --binary -- app/services}).output
  env.exec!(<<~'SH')
    set -eu
    rm app/services/typed_probe.rb
    cat >db/migrate/20260913123000_add_probe_to_cards.rb <<'RUBY'
    class AddProbeToCards < ActiveRecord::Migration[8.1]
      def change
        add_column :cards, :bench_probe, :string
      end
    end
    RUBY
    printf '\nclass Card\n  has_many :bench_items, class_name: "Card"\nend\n' >> app/models/card.rb
  SH
  previous = env.exec!("sha256sum storage/*sqlite3 db/*schema*.rb").output
  result = scan.call
  raise result["error"] if result["error"]
  raise "Live state changed" unless env.exec!("sha256sum storage/*sqlite3 db/*schema*.rb").output == previous
  changed = result.dig("coverage", "dsl", "sorbet/rbi/dsl/card.rbi")
  raise unless changed && changed != sample.dig("coverage", "dsl", "sorbet/rbi/dsl/card.rbi")
  puts "New association and migration regenerated definitions in isolation"
  env.exec!("echo 'raise \"failure\"' >>config/initializers/probe.rb")
  failed = scan.call
  raise "Stale RBI accepted" unless !failed["ok"] && failed["error"] && failed.dig("coverage", "rbi") == "incomplete"
end
offline = Replay.checks(task, diff, names: ["sorbet"], declarations: sample.dig("coverage", "user_rbi"))
raise offline[:error].to_s unless offline[:status] == "measured"
fresh = offline.fetch(:checkers).first
raise "Offline mismatch" unless fresh["findings"].sort_by(&:to_s) == sample["findings"].sort_by(&:to_s) &&
  fresh["coverage"].slice("levels", "covered", "actual", "user_rbi") == sample["coverage"].slice("levels", "covered", "actual", "user_rbi")
puts "Offline effective coverage, diagnostics and custom RBI match"
