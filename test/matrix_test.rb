# frozen_string_literal: true

require "tmpdir"
require "open3"
require "fileutils"
require "json"
require "csv"
require "timeout"
require "digest"

ROOT = File.expand_path("..", __dir__)
def sandbox
  Dir.mktmpdir("matrix") do |dir|
    FileUtils.cp_r(%w[Gemfile Gemfile.lock bin lib modes versions.yml test docs].map { |p| "#{ROOT}/#{p}" }, dir)
    Dir.chdir(dir) { yield }
  end
end

def cli(*args, ok: true, **config)
  File.write("simulation.json", JSON.generate(config))
  out, status = Open3.capture2e(RbConfig.ruby, "test/support/matrix_fixture.rb", *args)
  raise "Invalid exit #{status} #{out[0, 600]}" unless status.success? == ok
  raise "Output leak" if out.match?(/SECRET|reward|private patch/i)
  out
end

def records = File.readlines("trace", chomp: true)
def rows = CSV.read("work/runs.csv", headers: true)
def attempts = CSV.read("work/runs-attempts.csv", headers: true)
def plan = JSON.parse(File.read("work/schedule.json"))

# Produce the incident using the unamended scheduler in a disposable clone.
# This registration is local to this fixture and never reads study artifacts.
def incident
  text = cli("--main", "--limit", "8", outcomes: ["completed"] * 7 + ["incomplete_review"], ok: false)
  raise text unless text.include?("Unresolved agent_error") && text.include?("7/360 graded")
  raise unless rows[7]["cell_id"] == "r1__ft-i18n-support__mode6-critic" && rows[7]["scored"] == "false"
  schedule = "work/schedule.json"
  paths = Dir.glob("work/matrix-runs/**/*").select { |f| File.file?(f) } + [schedule]
  snapshot = paths.to_h { |f| [f, Digest::SHA256.file(f).hexdigest] }
  Dir.mkdir("work/incident-008")
  file = "work/incident-008/evidence.sha256"
  File.write(file, snapshot.map { |f, sha| "#{sha}  #{f}\n" }.join)
  File.write("docs/protocol-v1.0-addendum-02.json", JSON.generate(
    original_series: "fixed", continuation_series: "amended", schedule_sha256: snapshot.fetch(schedule),
    evidence_sha256: Digest::SHA256.file(file).hexdigest))
  snapshot
end

sandbox do
  snapshot = incident
  old_ids = attempts["trial"]
  text = cli("--main", "--limit", "1", series: "amended")
  raise text unless text.include?("Attempt 2") && text.include?("8/360 graded") && text.include?("critic delivery error")
  raise unless records.count("solve") == 9 && records.count("quota") == 9 && records.count("grade") == 8
  raise unless attempts["trial"].first(8) == old_ids && attempts["trial"].uniq.size == 9
  raise unless attempts["action"].last == "critic_transport" && attempts["cell_id"].last(2).uniq == [rows[7]["cell_id"]]
  raise unless rows["trial"].first(7) == old_ids.first(7) && rows[7]["trial"] == attempts["trial"].last
  second = JSON.parse(File.read(Dir["work/**/attempt-002/attempt.json"].fetch(0)))
  raise unless second["parent_trial"] == old_ids.last && second["series"] == "amended"
  raise "Missing execution identity" unless attempts["execution_series"] == ["fixed"] * 8 + ["amended"] &&
    rows["execution_series"].compact == ["fixed"] * 7 + ["amended"] && rows["series"].uniq == ["fixed"]
  raise unless attempts["input_tokens"].last(2) == ["100", "100"]
  before = Dir["work/*.csv"].to_h { |f| [f, File.binread(f)] }
  cli("--export-only", series: "amended")
  raise unless before.all? { |f, bytes| File.binread(f) == bytes }
  cli("--main", "--limit", "1", series: "amended")
  raise unless attempts["cell_id"].last == rows[8]["cell_id"] && records.count("solve") == 10
  cli("--main", series: "amended")
  raise unless rows.size == 360 && rows["scored"].count("true") == 360 &&
    rows["execution_series"] == ["fixed"] * 7 + ["amended"] * 353 &&
    attempts.size == 361 && attempts["cell_id"].uniq.size == 360
  cli("--main", series: "amended")
  raise unless records.count("quota") == 361 && records.count("grade") == 360
  raise unless snapshot.all? { |path, sha| Digest::SHA256.file(path).hexdigest == sha }
  puts "Preserved the original eight attempts through 360 unique grades and 361 attempts"
  path = Dir["work/**/attempt-002/attempt.json"].fetch(0)
  File.write(path, JSON.generate(second.merge("series" => "fixed")))
  cli("--main", series: "amended", ok: false)
  cli("--export-only", series: "amended", ok: false)
  raise unless records.count("solve") == 361
end

sandbox do
  incident
  cli("--main", "--limit", "1", series: "wrong", ok: false)
  note = Dir["work/**/ft-i18n-support/**/critic_session.json"].fetch(0)
  bytes = File.binread(note)
  File.write(note, "{}")
  cli("--main", "--limit", "1", series: "amended", ok: false)
  cli("--export-only", series: "amended", ok: false)
  cli("--dry-run", "--no-quota-check", series: "amended", ok: false)
  File.binwrite(note, bytes)
  text = cli("--dry-run", "--no-quota-check", series: "amended")
  raise text unless text.include?("done=7") && text.include?("pending=353") && text.include?("critic_transport")
  raise unless records.count("quota") == 8 && records.count("solve") == 8
  File.open("work/incident-008/evidence.sha256", "a") { |f| f.puts("unexpected") }
  cli("--main", "--limit", "1", series: "amended", ok: false)
  raise unless records.count("quota") == 8
  puts "Changed inputs, transcript and private inventory blocked recovery before quota or export"
end

sandbox do
  incident
  cli("--main", "--rep", "2", "--limit", "1", series: "amended", ok: false)
  file = File.join(File.dirname(Dir["work/**/ft-i18n-support/**/critic_session.json"].fetch(0)), "evidence.json")
  File.write(file, "{}")
  cli("--main", "--limit", "1", series: "amended", ok: false)
  raise unless records.count("quota") == 8 && attempts.size == 8
  puts "Neither a different repetition nor conflicting grading evidence can bypass the stop"
end

sandbox do
  incident
  cli("--main", "--limit", "1", series: "amended", outcomes: ["incomplete_review"], ok: false)
  text = cli("--main", "--limit", "1", series: "amended", ok: false)
  raise text unless text.include?("Unresolved agent_error after 2 attempts") &&
    attempts["scored"].last(2) == %w[false false] && records.count("solve") == 9 && records.count("grade") == 7
  puts "A second incomplete review stays ungraded and cannot consume another transport retry"
end

sandbox do
  incident
  cli("--main", "--limit", "1", series: "amended", outcomes: %w[quota verifier_error completed], fast: true)
  raise unless attempts["action"].last(4) == %w[start critic_transport quota reverify]
  raise unless attempts["execution_series"].last(4) == %w[fixed amended amended amended]
  raise unless attempts["input_tokens"].last(4) == ["100", "100", "100", nil]
  raise unless attempts["cell_id"].last(4).uniq.size == 1 && attempts["scored"].last(4) == %w[false false false true]
  raise unless records.count("solve") == 10 && records.count("grade") == 9 && records.count("quota") == 10
  puts "Transport, quota and verifier recovery shared the retry budget and kept one grade"
end

sandbox do
  raise unless cli("--stop").include?("No active") && !File.exist?("work")
  text = cli("--main", "--limit", "2", "--no-dashboard", outcomes: %w[agent_timeout completed])
  raise text unless text.include?("RUNNING") && !text.include?("\e")
  raise unless plan["total"] == 360 && rows.size == 360 && attempts.size == 2
  raise unless rows[0]["outcome_name"] == "agent_timeout" && rows[0]["scored"] == "true"
  raise unless records.count("quota") == 3 && records.count("clean") == 2
  first = File.binread("work/schedule.json")
  raise unless cli("--main", "--limit", "1", series: "changed", ok: false).match?(/inputs/i)
  cli("--main", "--limit", "1")
  raise unless File.binread("work/schedule.json") == first && records.count("solve") == 3
  raise unless attempts["cell_id"] == plan["cells"].first(3).map { |c| c["cell_id"] }
  note = Dir["work/**/timeout_quota.json"].fetch(0)
  checks = JSON.parse(File.read(note))
  raise unless rows[0]["reward"] == "0.0" && checks.first["decision"] == "ordinary"
  checks.first["decision"] = "ambiguous"
  File.write(note, JSON.generate(checks))
  cli("--export-only", ok: false)
  puts "Synthetic start, timeout, first scored grades, input identity and resume passed"
end

sandbox do
  text = cli("--main", "--limit", "1", quota: [[50, 1], [45, 0]], outcomes: ["agent_timeout"], ok: false)
  raise text unless text.include?("timeout_quota.json") && !records.include?("grade")
  raise unless attempts["scored"] == ["false"] && rows[0]["reward"].nil? && attempts["input_tokens"] == ["100"]
  note = Dir["work/**/timeout_quota.json"].fetch(0)
  raise unless JSON.parse(File.read(note)).first["decision"] == "ambiguous"
  raise unless cli("--main", ok: false).include?("timeout_quota.json") && records.count("solve") == 1
  File.write(note, "[]")
  raise "Changed quota evidence accepted" unless cli("--main", ok: false).include?("Incomplete")
  puts "Ambiguous timeout blocked grading and resume, including altered evidence"
end

sandbox do
  cli("--main", "--limit", "1", fast: true, outcomes: %w[agent_timeout_quota completed],
    quota: [[1, 10], [0, 9], [100, 9]])
  raise unless attempts["action"] == %w[start quota] && attempts["scored"] == %w[false true]
  raise unless attempts["cell_id"].uniq.size == 1 && records.count("grade") == 1 && records.count("quota") == 3
  raise unless Dir["work/**/agent.patch"].map { |path| File.read(path) }.uniq.size == 2
  puts "Confirmed timeout retries the same cell with a new solver and only one grade"
end

sandbox do
  cli("--main", "--limit", "1", fast: true, outcomes: %w[quota verifier_error completed])
  raise unless attempts["action"] == %w[start quota reverify]
  raise unless attempts["input_tokens"] == ["100", "100", nil] && rows[0]["reward"] == "0.0"
  raise unless records.count("quota") == 2 && records.count("setup") == 2 && records.count("grade") == 2
  patches = Dir["work/**/agent.patch"].sort.map { |p| File.read(p) }
  raise unless patches[0] != patches[1] && patches[1] == patches[2]
  raise unless records.count("clean") == 3 && attempts["trial"].uniq.size == 3
  before = Dir["work/*.csv"].to_h { |f| [f, File.binread(f)] }
  cli("--export-only")
  raise "Cached export differed" unless before.size == 2 && before.all? { |f, bytes| File.binread(f) == bytes }
  cli("--main", "--limit", "1", outcomes: ["uncertain"], ok: false)
  raise unless records.count("solve") == 3 && attempts.size == 4
  puts "Quota retries, interruption usage, unchanged regrade patch and ambiguous failures passed"
end

sandbox do
  out = cli("--main", "--limit", "1", fast: true, outcomes: ["quota"] * 5, ok: false)
  raise out unless out.include?("after 4 attempts") && attempts.size == 4
  cli("--main", "--limit", "1", ok: false)
  raise unless records.count("solve") == 4
  puts "Persistent retry limit passed"
end

sandbox do
  cli("--main", "--limit", "1", quota: [["N/A", 98]], ok: false)
  raise if records.include?("solve")
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  cli("--main", "--limit", "1", fast: true, quota: [[0, 0], [0, 1], [1, 1]])
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
  raise unless elapsed >= 4.5 && records.count("quota") == 4 && records.count("solve") == 1
  puts "Unknown quota stopped. Both windows reset and were rechecked before automatic resume"
end

sandbox do
  cli("--main", "--limit", "1")
  path = File.dirname(Dir["work/**/attempt.json"].first)
  Dir.mkdir(File.join(File.dirname(path), "attempt-002"))
  out = cli("--main", "--limit", "1", ok: false)
  raise out unless out.include?("Incomplete") && records.count("solve") == 1
  puts "Ambiguous attempt after a scored result blocked resume"
end

require "pty"
require "io/console"

# Exercise the actual foreground signal path, including a resize that returns
# to the original dimensions before the next frame is due.
def check_resize(reader, out)
  small = [12, 52]
  large = [26, 100]
  [[small], [large], [small, large]].each do |sizes|
    offset = out.bytesize
    sizes.each { |size| reader.winsize = size }
    expected = sizes.last == small ? ["M1 ", "M6 "] : ["Verification Modes", "Current Trial", "Recent Activity"]
    loop do
      frame = out.byteslice(offset..).b.scan(/\e\[H(.*?)\e\[J/m).flatten.last
      break if frame && (expected + ["Overall Progress", "Gemini Quota"]).all? { |s| frame.include?(s) }
      sleep 0.02
    end
  end
end

# Each command below executes the fixture in a fresh temporary checkout.
def interrupt(at, method, tty: false, **config)
  sandbox do
    config[:hold] = at
    File.write("simulation.json", JSON.generate(config))
    command = [RbConfig.ruby, "test/support/matrix_fixture.rb", "--main", "--limit", "8"]
    if tty
      reader, input, pid = PTY.spawn({ "TERM" => "xterm-256color" }, *command)
      reader.winsize = [26, 100]
    else
      reader, writer = IO.pipe
      pid = spawn(*command, out: writer, err: writer, pgroup: true)
      writer.close
    end
    out = +""
    collector = Thread.new do
      loop { out << reader.readpartial(4096) }
    rescue EOFError, Errno::EIO
    end
    active = %w[solve critic revision grade].include?(at)
    Timeout.timeout(12) do
      if active
        sleep 0.02 until File.file?("child")
      else
        sleep 0.02 until out.include?(at)
      end
      check_resize(reader, out) if tty
      if method == :stop
        stop_reader, stop_writer = IO.pipe
        stopper = spawn(RbConfig.ruby, "bin/run_matrix", "--stop", out: stop_writer, err: stop_writer)
        stop_writer.close
        raise "Stop missed" unless stop_reader.gets.include?("GRACEFUL STOP REQUESTED")
      elsif tty
        input.write("\x03")
      else
        Process.kill("INT", -pid)
      end
      if active
        sleep 0.02 until out.include?("GRACEFUL STOP REQUESTED")
        raise "Released lock early" if stopper && Process.waitpid(stopper, Process::WNOHANG)
      end
      File.write("release", "")
      if stopper
        ack = stop_reader.read
        success = Process.wait2(stopper).last.success?
        raise ack unless success == !config[:crash] && ack.include?("STOPPED SAFELY") == success
        stop_reader.close
      end
      success = Process.wait2(pid).last.success?
      collector.join
      raise out[-400..] || out unless success == !config[:crash] && out.include?("STOPPED SAFELY") == success
      raise if out.match?(/SECRET|reward|private patch/i)
      raise "TTY not restored" if tty && !(out.include?("\e[?25h") && out.include?("Stage 1"))
      raise if !tty && out.include?("\e")
      raise if Dir["work/*.lock.{stop,run}"].any?
      if config[:crash]
        raise unless cli("--main", "--limit", "1", ok: false).include?("Incomplete")
      elsif active
        expected = %w[critic revision].include?(at) ? 3 : 1
        raise unless records.count("clean") == expected && attempts.size == expected
        raise unless records.include?("revision") if at == "critic"
      else
        raise unless attempts.size == (at == "Retry delay" ? 1 : 0)
      end
      puts "#{method} while #{at} (#{tty ? "PTY" : "plain"}) passed"
    end
  ensure
    File.write("release", "") if File.file?("child")
    input&.close
    reader&.close
  end
end

interrupt("solve", :stop)
interrupt("solve", :int, quota: [[1, 44], [0, 42]], outcomes: ["agent_timeout_quota"])
interrupt("critic", :int, tty: true)
interrupt("revision", :stop)
interrupt("grade", :int, outcomes: ["verifier_error"])
interrupt("solve", :stop, outcomes: ["crash"], crash: true)
interrupt("WAITING FOR QUOTA", :stop, quota: [[1, 0]])
interrupt("WAITING FOR QUOTA", :int, tty: true, quota: [[0, 4]])
interrupt("Retry delay", :stop, outcomes: ["quota"])
interrupt("Retry delay", :int, outcomes: ["quota"])

sandbox do
  text = cli("--main")
  raise text[-200..] unless text.include?("360/360") && text.include?("COMPLETED")
  raise unless rows["scored"].count("true") == 360 && text.include?("360/360 graded") && !text.include?("Audit pending")
  raise unless attempts.size == 360 && attempts["cell_id"].uniq.size == 360 && records.count("grade") == 360
  cli("--main")
  raise unless records.count("quota") == 360 && records.count("solve") == 360
  puts "Synthetic completion, 360 unique cells and zero extra requests on resume passed"
end

sandbox do
  cli("--main", "--limit", "1", outcomes: %w[agent_timeout_verifier_error completed])
  raise "Regrade lost original timeout" unless rows[0]["outcome_name"] == "agent_timeout" &&
    attempts["action"] == %w[start reverify] && records.count("solve") == 1
  notes = Dir["work/**/timeout_quota.json"]
  raise unless records.count("quota") == 2 && notes.size == 2 && FileUtils.compare_file(*notes)
  puts "Timed out submission retained its original outcome after verifier recovery"
end
