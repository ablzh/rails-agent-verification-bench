#!/usr/bin/env ruby
# frozen_string_literal: true

require "bundler/setup" if ARGV.first == "prepare"
require "optparse"
require_relative "blind_review/evidence"

command = ARGV.shift
args = {}
parser = OptionParser.new do |o|
  o.banner = "Usage: ruby analysis/blind_review.rb COMMAND --batch NAME [options]"
  o.separator "Commands: prepare, status, human-queue, human-import, quota, review, decide, summary"
  o.on("--batch NAME", "Local directory name under work/blind-review") { |v| args[:batch] = v }
  o.on("--scope SCOPE", %w[main pilot], "Required for preparation and provider calls") { |v| args[:scope] = v }
  o.on("--schedule FILE", "Bound schedule.json") { |v| args[:schedule] = v }
  o.on("--runs DIR", "Matching trial tree") { |v| args[:runs] = v }
  o.on("--bench DIR", "Prepared bench matching the schedule") { |v| args[:bench] = v }
  o.on("--primary MODEL", "Exact GPT snapshot") { |v| args[:primary] = v }
  o.on("--gemini MODEL", "Enable the Antigravity Gemini comparison") { |v| args[:gemini] = v }
  o.on("--claude MODEL", "Optional Claude comparison via Antigravity") { |v| args[:claude] = v }
  o.on("--role ROLE", BlindReview::HARNESS.keys, "Review queue") { |v| args[:role] = v }
  o.on("--limit N", Integer, "Maximum number of cases") { |v| args[:limit] = v }
  o.on("--send", "Enable external calls for the review command only") { args[:send] = true }
  o.on("--file PATH", "Human report JSON or independent evidence text") { |v| args[:file] = v }
  o.on("--case ID", "Masked case ID") { |v| args[:id] = v }
  o.on("--finding N", Integer, "One-based finding number") { |v| args[:finding] = v }
  o.on("--verdict LABEL") { |v| args[:verdict] = v }
  o.on("--cause SLUG") { |v| args[:cause] = v }
  o.on("--unblind", "Write a private summary with the original cell IDs") { args[:unblind] = true }
end

if command.nil? || %w[--help -h].include?(command)
  puts parser
  exit
end

begin
  parser.parse!
  required = {
    "prepare" => %i[scope schedule runs bench primary] + (args.keys & %i[gemini claude]),
    "status" => [], "human-queue" => [], "human-import" => [:file],
    "quota" => %i[scope role], "review" => %i[scope role limit send], "decide" => %i[id finding verdict cause file],
    "summary" => [:unblind]
  }.fetch(command) + [:batch]
  raise "Expected only #{required.join(", ")}" unless required.sort == args.keys.sort && ARGV.empty?
  name = args.fetch(:batch)
  raise "Invalid batch name" unless name.match?(/\A[a-zA-Z0-9][a-zA-Z0-9_-]*\z/)
  root = "#{BlindReview::ROOT}/work/blind-review/#{name}"
  raise "Linked review path" if [root, File.dirname(root), "#{BlindReview::ROOT}/work"].any? { |p| File.symlink?(p) }
  if command == "prepare"
    require_relative "blind_review/source"
    source = BlindReview::Source.new(args[:schedule], args[:runs], args[:bench])
    batch = BlindReview::Batch.prepare(root, source, args[:scope], args[:primary], gemini: args[:gemini], claude: args[:claude])
    puts JSON.pretty_generate(batch.status)
    exit
  end

  batch = BlindReview::Batch.new(root)
  File.open("#{root}/private/index.json") do |file|
    raise "Batch already in use" unless file.flock(File::LOCK_EX | File::LOCK_NB)
    case command
    when "status"
      puts JSON.pretty_generate(batch.status)
    when "human-queue"
      batch.jobs("human").each do |job|
        batch.packet(job)
        puts "#{root}/packets/#{job.fetch("id")}.json" unless batch.result(job)
      end
    when "human-import"
      batch.import_human(BlindReview.read(args[:file]))
    when "quota", "review"
      raise "Wrong batch scope" unless args[:scope] == batch.index.fetch("scope")
      if command == "quota"
        client = batch.reviewer(args[:role])
        puts JSON.generate(harness: client.harness, version: client.version, remaining_percent: client.session)
      else
        puts "Reviewed #{batch.review(args[:role], args[:limit])} cases"
      end
    when "decide"
      batch.decide(args[:id], args[:finding], args[:verdict], args[:cause], File.read(args[:file]))
    when "summary"
      path = "#{root}/private/summary-#{Time.now.utc.strftime("%Y%m%dT%H%M%S%6N")}.json"
      BlindReview.write(path, batch.summary)
      puts path
    end
  end
rescue BlindReview::Paused => e
  warn "Paused: #{e.message}. Resume the same batch after quota reset."
  exit 75
rescue StandardError => e
  abort "Blind review stopped: #{e.message}"
end
