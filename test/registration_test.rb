# frozen_string_literal: true

require_relative "../repro/registration"

registration = JSON.parse(File.read("#{Repro::ROOT}/docs/protocol-v1.0.json"))
plan = Repro.design
raise "Unexpected design" unless plan.fetch("cells").size == 360 && !plan.key?("inputs")
raise "Unstable schedule" unless plan == Repro.design
controls = Repro.controls(plan)
raise "Control set changed" unless Digest::SHA256.hexdigest(JSON.generate(controls)) ==
  registration.fetch("private_artifact_sha256").fetch("work/controls.json")
raise "Assignment changed" unless controls.size == 60 &&
  controls.values.count { |roles| roles.include?("human") } == 24
plan["cells"].last.replace(plan["cells"].first)
begin
  Repro.controls(plan)
  raise "Duplicate cell accepted"
rescue RuntimeError => e
  raise unless e.message.include?("duplicate schedule")
end
puts "Isolated design regenerated twice, 360 unique cells and original 60/24 controls confirmed"
