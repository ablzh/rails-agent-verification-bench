# frozen_string_literal: true

require_relative "check"
require_relative "../lib/series"

module Repro
  # Derived from the prepared v1 bench. Only a single digest leaves work/.
  # Series.inputs first validates each baseline against its own image and task.
  # This comparison never binds a schedule or writes to either environment.
  BENCH_SHA256 = "6c462599250a220efa338e19babf575864e081bb4b36bf6f56e8bab1a8b9fbdd"
  module_function

  def findings(baseline)
    baseline.except("id").sort.to_h.transform_values do |rows|
      rows.map { |row| JSON.generate(row.sort.to_h) }.sort
    end
  end

  def bench_digest(root)
    config = Lemans::Config.load_file(root)
    inputs = Series.inputs(config, { "model" => Series::VERSIONS.fetch("runtime").fetch("model") })
    files = inputs.fetch("bench").dup
    settings = YAML.safe_load_file(File.join(root, "bench.yml"))
    settings.fetch("environment").fetch("profiles").each_value { |profile| profile.delete("image") }
    files["bench.yml"] = settings
    files.keys.grep(%r{\Abaselines/}).each do |path|
      files[path] = findings(JSON.parse(File.read(File.join(root, path))))
    end
    Digest::SHA256.hexdigest(JSON.generate([files, inputs.fetch("lemans"), inputs.fetch("code")]))
  end
end

if $PROGRAM_NAME == __FILE__
  abort "Usage: bundle exec ruby repro/bench.rb [bench directory]" if ARGV.size > 1
  Repro.check!
  digest = Repro.bench_digest(ARGV.fetch(0, "work/high-02/bench-ready"))
  abort "Prepared inputs differ from v1: #{digest}" unless digest == Repro::BENCH_SHA256
  puts "Prepared tasks, verifier, settings and findings match v1 (#{digest})"
end
