# frozen_string_literal: true

# Only local pipes, temporary files and a simulated solver.
require "tmpdir"
require "timeout"
require_relative "../lib/run_control"

RunControl.send(:remove_const, :CAFFEINATE)
RunControl.const_set(:CAFFEINATE, "/nonexistent")

class Trace
  def initialize(io) = @io = io
  def event(name, data = {}) = @io.puts([name, data[:state]].compact.join(" "))
  def refresh = nil
end

Timeout.timeout(10) do
  Dir.mktmpdir do |dir|
    schedule = "#{dir}/schedule.json"
    raise unless RunControl.stop(schedule) == :idle && Dir.empty?(dir)
    reader, writer = IO.pipe
    runner = fork do
      reader.close
      writer.sync = true
      control = RunControl.new(schedule)
      result = control.run(Trace.new(writer)) do |run|
        run.reserve { File.write("#{dir}/trial", "active") }
        run.event(:agent)
        sleep 0.3
        File.write("#{dir}/trial", "saved")
        run.reserve { raise "Stop missed" }
      end
      exit! result == :stopped
    end
    writer.close
    raise unless reader.each_line.any? { |line| line == "agent\n" }
    stopper = RunControl.stop(schedule)
    raise unless stopper == :stopped && File.read("#{dir}/trial") == "saved"
    raise unless Process.wait2(runner).last.success?
    raise unless RunControl.stop(schedule) == :idle
    File.open("#{schedule}.lock", "r") { |file| raise unless file.flock(File::LOCK_EX | File::LOCK_NB) }
  end
end
puts "Stop waited for the active attempt and released the schedule"


Timeout.timeout(12) do
  Dir.mktmpdir do |dir|
    path = "#{dir}/test"
    [:int, :crash, :resume].each do |scenario|
      reader, writer = IO.pipe
      pid = fork do
        Process.setpgrp
        reader.close
        writer.sync = true
        result = RunControl.new(path).run(Trace.new(writer)) do |run|
          raise if run.stopping?
          if scenario == :int
            child = spawn(RbConfig.ruby, "-e", 'trap("INT") { exit! 2 }; puts "running"; STDOUT.flush; sleep 0.3', out: writer)
            raise unless Process.wait2(child).last.success?
            raise unless run.stopping?(2)
          elsif scenario == :crash
            run.event(:ready)
            exit! 7 if run.stopping?(3)
          end
        end
        exit! result == { int: :stopped, crash: :failed, resume: :completed }.fetch(scenario)
      end
      writer.close
      unless scenario == :resume
        raise unless reader.gets
        begin
          RunControl.new(path).run(Trace.new($stdout)) { raise }
          raise "Allowed double start"
        rescue RunControl::Failure
        end
        if scenario == :int
          Process.kill("INT", -pid)
        else
          raise unless RunControl.stop(path) == :failed
        end
      end
      raise scenario.to_s unless Process.wait2(pid).last.success?
      reader.close
    end
  end
end
puts "Terminal group INT, double start, worker crash and restart passed"

Dir.mktmpdir do |dir|
  fake = "#{dir}/caffeinate"
  File.write(fake, <<~'RUBY')
    #!/usr/bin/env ruby
    abort unless ARGV.take(2) == ["-i", "-w"]
    trap("TERM") { File.write(__FILE__ + ".released", "yes"); exit }
    File.write(__FILE__ + ".active", "yes")
    sleep 5
  RUBY
  File.chmod(0o700, fake)
  RunControl.send(:remove_const, :CAFFEINATE)
  RunControl.const_set(:CAFFEINATE, fake)
  r = RunControl.new("#{dir}/schedule").run(Trace.new($stdout)) do
    100.times do
      break if File.exist?("#{fake}.active")
      sleep 0.01
    end
    raise unless File.exist?("#{fake}.active")
  end
  raise "Sleep inhibitor leaked" unless r == :completed && File.exist?("#{fake}.released")
end
puts "Local sleep inhibitor released before completion"

# Simulate an abandoned invocation. A late stop cannot attach to a fresh
# owner and the current request must win before the next admission.
Timeout.timeout(10) do
  Dir.mktmpdir do |dir|
    path = "#{dir}/schedule"
    File.write("#{path}.lock.run", "safe")
    File.mkfifo("#{path}.lock.stop")
    ready, report = IO.pipe
    runner = fork do
      ready.close
      report.sync = true
      result = RunControl.new(path).run(Trace.new(report)) do |run|
        raise if run.stopping?
        run.event(:between)
        raise unless run.stopping?(5)
        raise if run.reserve { File.write("#{dir}/unexpected", "") }
      end
      exit! result == :stopped
    end
    report.close
    raise unless ready.gets == "between\n"
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    raise unless RunControl.stop(path) == :stopped
    raise if Process.clock_gettime(Process::CLOCK_MONOTONIC) - start >= 1
    raise unless Process.wait2(runner).last.success? && !File.exist?("#{dir}/unexpected")
    ready.close
  end
end
puts "Abandoned requests ignored and stop prevented the next attempt"
