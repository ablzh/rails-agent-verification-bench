# frozen_string_literal: true

require "bundler/setup"
require_relative "../lib/series"

v = Series::VERSIONS.fetch("frozen_digests")
guides = v.keys.grep(%r{\Amodes/skills/})
core = v.keys.grep(%r{\Amodes/agents_md/mode[12]_})
raise "Incorrect frozen file set" unless guides.size == 8 && core.size == 2
original = YAML.safe_load(IO.popen(%w[git show 0b44d15:versions.yml], &:read)) if system("git cat-file -e 0b44d15^{commit} 2>/dev/null")
(core + guides).each do |file|
  digest = Digest::SHA256.file(file).hexdigest
  raise "Changed managed prompt" unless digest == v.fetch(file) && (!original || digest == original["frozen_digests"][file])
end

class MaterialProbe
  attr_reader :guides, :instructions
  def initialize
    @guides = []
  end

  def exec!(cmd, **)
    raise "Missing protection" if cmd.include?("/opt/verify/checks")
    Struct.new(:output).new("")
  end

  def upload(src, dest)
    @guides << File.basename(File.dirname(src)) if dest.end_with?("/SKILL.md")
    @instructions = File.binread(src) if dest == "/app/AGENTS.md"
  end
end

targets = VerificationModes::STRATA.values.flat_map do |stratum|
  stratum["tasks"].map { |task| [task["id"], stratum.fetch("skills")] }
end.to_h
raise unless targets.size == 20 && targets.values.flatten.uniq.size == 8
targets.each do |name, pair|
  raise unless pair.uniq.size == 2
  [1, 2].each do |mode|
    agent = VerificationModes.const_get("Mode#{mode}Agent").allocate
    probe = MaterialProbe.new
    stratum = VerificationModes.stratum_for(name)
    agent.send(:prepare_mode!, Struct.new(:name).new(name), probe, "/app", stratum, {})
    raise unless probe.instructions == File.binread(VerificationModes::MODE_FILES[mode])
    raise unless probe.guides == (mode == 2 ? pair : [])
  end
end
raise unless File.binread(VerificationModes::MODE_FILES[6]) == File.binread(VerificationModes::MODE_FILES[1])
puts "20 baseline and 20 Skills installations, eight guides, frozen instructions and critic solver parity passed"
