# frozen_string_literal: true

# Exercise the installed GNU timeout with a local shell in place of the CLI.
# No credentials, model, network, benchmark run or provider calls.
require "bundler/setup"
require_relative "../lib/series"
STDOUT.sync = true

config = Lemans::Config.load_file(ENV.fetch("BENCH", "work/high-02/bench-ready"))
env = Stage2Sandbox.new(image: Lemans::Config::ImageSpec.registry(config.environment.profiles.fetch("fizzy").image),
  resources: config.environment.resources, network: Lemans::Config::NetworkPolicy.new("none"))

def probe(env, command, seconds, expected)
  clock = -> { 0.0 }
  timed = VerificationModes::TimedEnvironment.new(env, seconds, clock)
  fake = Provider.run_as_solver("/home/solver", "bash -c #{Shellwords.escape(command)}")
  result = timed.exec(": 'agy --mode' && #{fake}", timeout: 5400)
  observation = timed.take_invocation
  raise unless timed.take_invocation.nil? && result == observation.result
  raise "Unexpected deadline #{observation.timer}" unless VerificationModes::TimeoutQuota.fired?(observation.timer) == expected
  result
end

begin
  env.start
  normal = probe(env, 'test ! -w /run && echo output && echo warning >&2', 2, false)
  raise unless normal.success? && normal.output.lines.map(&:strip) == %w[output warning]
  fake = probe(env, 'echo "timeout: sending signal TERM" >&2; exit 124', 2, false)
  raise unless fake.exit_code == 124 && fake.output.include?("sending signal")
  puts "Ordinary exit and early 124 with spoofed stderr kept separate"
  silent = probe(env, "sleep 5", 0.35, true)
  raise unless silent.exit_code == 124 && silent.duration < 3
  puts "Fractional deadline #{silent.duration}s with no final report"
  init = JSON.generate(event: "init", conversation_id: "synthetic")
  final = JSON.generate(event: "result", result: { conversation_id: "synthetic", status: "ERROR", finished_reason: "interrupted" })
  child = "echo '#{init}'; trap 'echo \"$record\"; exit 0' TERM; record='#{final}'; while true; do sleep 1; done"
  stopped = probe(env, child, 1, true)
  events = stopped.output.lines.grep(/^\{/).map { |s| JSON.parse(s) }
  raise unless stopped.exit_code == 124 && stopped.duration < 4 &&
    VerificationModes::TimeoutQuota.interrupted_result("conversation_id" => "synthetic", "streams" => [events])
  puts "Integer deadline #{stopped.duration}s and TERM handler final report preserved"
  raise if probe(env, "exit 124", 2, false).success?
  puts "No previous timer notice inherited"
ensure
  env.stop
end
