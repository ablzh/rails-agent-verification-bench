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
def rows = CSV.read("work/high-02/runs.csv", headers: true)
def attempts = CSV.read("work/high-02/runs-attempts.csv", headers: true)
def plan = JSON.parse(File.read("work/high-02/schedule.json"))

sandbox do
  # Reproduce the recorded stop before the first post-error probe existed.
  out = cli("--main", "--limit", "16", fast: true, ok: false,
    outcomes: ["completed"] * 15 + ["individual_quota"], quota: [[6, 39]] * 16)
  raise "Unexpected boundary" unless attempts.size == 16 && records.count("grade") == 15 &&
    out.include?("Unresolved agent_error") && attempts[15]["scored"] == "false"
  schedule = "work/high-02/schedule.json"
  root = "work/high-02/matrix-runs"
  snapshot = -> { Dir["#{root}/**/*"].select { |p| File.file?(p) }.to_h { |p| [p, Digest::SHA256.file(p).hexdigest] } }
  original = snapshot.call
  first = rows.take(15).map(&:to_h)
  registered = File.binread(schedule)
  cell = plan["cells"].fetch(15)
  raise unless cell["cell_id"] == "r1__ft-active-storage-tracking__mode2-skills"
  require_relative "../lib/quota_continuation"
  receipt = "#{root}/r1/#{cell['task']}/#{cell['mode']}/attempt-001/saved.json"
  registration = { schedule_sha256: Digest::SHA256.hexdigest(registered),
    interrupted_receipt_sha256: Digest::SHA256.file(receipt).hexdigest,
    evidence_sha256: QuotaContinuation.evidence_sha256(plan, root), continuation_series: "amended" }
  options = { fast: true, series: "amended", amendment: registration }
  cli("--main", "--limit", "1", **options, series: "unregistered", ok: false)
  cli("--export-only", **options, series: "fixed", ok: false)
  File.write(schedule, registered + "\n")
  cli("--main", "--limit", "1", **options, ok: false)
  File.binwrite(schedule, registered)
  path = Dir["#{root}/**/attempt.json"].first
  saved = File.binread(path)
  File.write(path, saved + "\n")
  cli("--main", "--limit", "1", **options, ok: false)
  File.binwrite(path, saved)
  cli("--main", "--limit", "1", **options, amendment: registration.merge(interrupted_receipt_sha256: "wrong"), ok: false)
  raise "Touched provider on failed validation" unless records.count("quota") == 16
  preview = cli("--dry-run", "--no-quota-check", **options)
  raise preview unless preview.include?("done=15 | pending=345") && preview.include?("2 (quota)")
  cli("--main", "--limit", "1", **options, quota: [[0, 39], [99, 39]])
  retry_row = attempts[16]
  raise "Incorrect restart" unless retry_row["cell_id"] == cell["cell_id"] && retry_row["action"] == "quota" &&
    retry_row["attempt"] == "attempt-002" && retry_row["scored"] == "true" &&
    attempts[15]["input_tokens"] == "100" && attempts[15]["scored"] == "false" &&
    records.count("solve") == 17 && records.count("grade") == 16 && records.count("quota") == 18
  metadata = Dir["#{root}/**/attempt-002/attempt.json"].fetch(0)
  raise unless JSON.parse(File.read(metadata))["parent_trial"] == attempts[15]["trial"]
  cli("--main", "--limit", "1", **options)
  cli("--export-only", **options)
  raise "Changed history" unless rows.take(15).map(&:to_h) == first && File.binread(schedule) == registered &&
    snapshot.call.slice(*original.keys) == original && attempts["execution_series"] == ["fixed"] * 16 + ["amended"] * 2 &&
    rows["series"].uniq == ["fixed"] && rows["execution_series"].take(17) == ["fixed"] * 15 + ["amended"] * 2 &&
    attempts[17]["cell_id"] == plan["cells"][16]["cell_id"] && records.count("grade") == 17
  valid = File.binread(metadata)
  File.write(metadata, valid.sub("amended", "fixed"))
  cli("--export-only", **options, ok: false)
  File.binwrite(metadata, valid)
  puts "Exact amendment boundary, quota wait, clean retry, both execution IDs and subsequent resume passed"

  # The previous runner retained the rejection but lost the post-error reading.
  held = cli("--main", "--limit", "34", **options, ok: false,
    outcomes: ["completed"] * 33 + ["quota"], quota: [[52, 1]] * 34 + [["unknown", 0]])
  raise held unless held.include?("Unconfirmed CLI interruption") && attempts.size == 52 &&
    records.count("grade") == 50 && attempts[51]["scored"] == "false"
  weekly = plan["cells"].fetch(50)
  raise unless weekly["cell_id"] == "r1__ft-local-time-human-clock__mode4-batch"
  folder = "#{root}/r1/#{weekly['task']}/#{weekly['mode']}"
  boundary = { retry_cell: weekly["cell_id"], prior_series: "amended",
    interrupted_receipt_sha256: Digest::SHA256.file("#{folder}/attempt-001/saved.json").hexdigest,
    evidence_sha256: QuotaContinuation.evidence_sha256(plan, root, through: 51) }
  current = registration.merge(weekly_interruption: boundary, continuation_series: "weekly")
  latest = { fast: true, series: "weekly", amendment: current }
  previous = snapshot.call
  csv = rows.take(50).map(&:to_h)
  probes = records.count("quota")
  cli("--main", "--limit", "1", **latest, series: "amended", ok: false)
  %i[evidence_sha256 interrupted_receipt_sha256 prior_series].each do |key|
    wrong = current.merge(weekly_interruption: boundary.merge(key => "changed"))
    cli("--main", "--limit", "1", **latest, amendment: wrong, ok: false)
  end
  cli("--dry-run", "--no-quota-check", **options, ok: false)
  preview = cli("--dry-run", "--no-quota-check", **latest)
  raise preview unless preview.include?("done=50 | pending=310") && preview.include?("2 (quota)") &&
    preview.lines[3].include?(weekly["cell_id"]) && records.count("quota") == probes
  # A real weekly zero can only authorize waiting. A missing numeric 5h
  # balance after the reset must never allow a reservation.
  cli("--main", "--limit", "1", **latest, quota: [["disabled", 0], ["disabled", 80]], ok: false)
  raise unless attempts.size == 52 && records.count("solve") == 52 && snapshot.call == previous
  cli("--main", "--limit", "1", **latest, quota: [[85, 100]])
  meta = JSON.parse(File.read("#{folder}/attempt-002/attempt.json"))
  raise unless meta["parent_trial"] == attempts[51]["trial"] && meta["action"] == "quota" && meta["series"] == "weekly" &&
    attempts[52]["cell_id"] == weekly["cell_id"] && attempts[52]["scored"] == "true" &&
    attempts[51]["scored"] == "false" && records.count("grade") == 51
  cli("--main", "--limit", "1", **latest)
  cli("--export-only", **latest)
  raise unless attempts[53]["cell_id"] == plan["cells"][51]["cell_id"] && records.count("grade") == 52 &&
    attempts["execution_series"] == ["fixed"] * 16 + ["amended"] * 36 + ["weekly"] * 2 &&
    rows["execution_series"].take(52) == ["fixed"] * 15 + ["amended"] * 35 + ["weekly"] * 2 &&
    rows.take(50).map(&:to_h) == csv && snapshot.call.slice(*previous.keys) == previous && File.binread(schedule) == registered
  File.open(metadata, "a") { |file| file.puts }
  cli("--export-only", **latest, ok: false)
  puts "All 52 archived attempts, 50 grades, both retry boundaries and all three execution IDs verified"
end

sandbox do
  FileUtils.mkdir_p("work/matrix-runs")
  File.write("work/schedule.json", "archived")
  File.write("work/runs.csv", "archived")
  out = cli("--dry-run", "--no-quota-check")
  raise out unless out.include?("done=0") && out.include?("pending=360")
  raise unless plan["cells"].map { |c| c.fetch("cell_id") }.uniq.size == 360
  raise unless plan["cells"].each_slice(6).all? do |block|
    block.map { |c| c["task"] }.uniq.one? && block.map { |c| c["mode_num"] }.sort == (1..6).to_a
  end
  order = plan.fetch("cells")
  cli("--main", "--limit", "8", outcomes: ["completed"] * 7 + ["incomplete_review"], ok: false)
  cli("--main", "--limit", "1", ok: false)
  cli("--main", "--limit", "1", series: "different", ok: false)
  cli("--export-only", series: "different", ok: false)
  raise unless attempts.size == 8 && records.count("solve") == 8 && records.count("grade") == 7
  raise unless plan.fetch("cells") == order && %w[work/schedule.json work/runs.csv].all? { |p| File.read(p) == "archived" }
  puts "Isolated 360-cell schedule, no inherited transport exception or cross-revision export"
end

sandbox do
  raise unless cli("--stop").include?("No active") && !File.exist?("work")
  text = cli("--main", "--limit", "2", "--no-dashboard", outcomes: %w[agent_timeout completed])
  raise text unless text.include?("RUNNING") && !text.include?("\e")
  raise unless plan["total"] == 360 && rows.size == 360 && attempts.size == 2
  raise unless rows[0]["outcome_name"] == "agent_timeout" && rows[0]["scored"] == "true"
  raise unless records.count("quota") == 3 && records.count("clean") == 2
  first = File.binread("work/high-02/schedule.json")
  raise unless cli("--main", "--limit", "1", series: "changed", ok: false).match?(/inputs/i)
  cli("--main", "--limit", "1")
  raise unless File.binread("work/high-02/schedule.json") == first && records.count("solve") == 3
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

[[15, 42], [0, "unknown"]].each do |post_error|
  sandbox do
    text = cli("--main", "--limit", "1", fast: true, ok: false, outcomes: ["quota"],
      quota: [[22, 45], post_error])
    raise unless text.include?("timeout_quota.json") && attempts["scored"] == ["false"] &&
      records.count("quota") == 2 && records.count("solve") == 1 && !records.include?("grade")
    cli("--main", "--limit", "1", ok: false, quota: [[0, 0]])
    raise "Used a later balance as evidence" unless records.count("quota") == 2 && attempts.size == 1
  end
end
puts "Positive and unavailable post-error readings blocked retry across restarts"

sandbox do
  blocked = ["disabled", 0]
  preview = cli("--dry-run", quota: [blocked])
  raise preview unless preview.include?("5h=disabled") && preview.include?("weekly=0%")
  log = cli("--main", "--limit", "1", fast: true, outcomes: %w[quota completed],
    quota: [[52, 1], blocked, blocked, [0, 100], [10, 99]])
  raise log unless log.include?("5h disabled") && log.include?("WAITING FOR QUOTA") &&
    attempts["action"] == %w[start quota] && attempts["scored"] == %w[false true] &&
    records.count("grade") == 1 && records.count("solve") == 2 && records.count("quota") == 6
  cli("--export-only")
  raise unless attempts["trial"].uniq.size == 2 && attempts["cell_id"].uniq.size == 1
  puts "Weekly stop, masked 5h, subsequent 5h zero and eventual clean retry passed"
end

sandbox do
  cli("--main", "--limit", "1", fast: true, outcomes: %w[quota verifier_error completed],
    quota: [[6, 38], [0, 37], [96, 37]])
  raise unless attempts["action"] == %w[start quota reverify]
  raise unless attempts["input_tokens"] == ["100", "100", nil] && rows[0]["reward"] == "0.0"
  raise unless records.count("quota") == 3 && records.count("setup") == 2 && records.count("grade") == 2
  patches = Dir["work/**/agent.patch"].sort.map { |p| File.read(p) }
  raise unless patches[0] != patches[1] && patches[1] == patches[2]
  raise unless records.count("clean") == 3 && attempts["trial"].uniq.size == 3
  before = Dir["work/high-02/*.csv"].to_h { |f| [f, File.binread(f)] }
  cli("--export-only")
  raise "Cached export differed" unless before.size == 2 && before.all? { |f, bytes| File.binread(f) == bytes }
  cli("--main", "--limit", "1", outcomes: ["uncertain"], quota: [[4, 8], [0, 8]], ok: false)
  raise unless records.count("solve") == 3 && attempts.size == 4
  puts "Quota retries, interruption usage, unchanged regrade patch and ambiguous failures passed"
end

sandbox do
  out = cli("--main", "--limit", "1", fast: true, outcomes: ["quota"] * 5,
    quota: [[6, 38], [0, 37]] * 4, ok: false)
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
      raise if Dir["work/high-02/*.lock.{stop,run}"].any?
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
interrupt("WAITING FOR QUOTA", :stop, quota: [["disabled", 0]])
interrupt("WAITING FOR QUOTA", :int, tty: true, quota: [[0, 4]])
interrupt("Retry delay", :stop, outcomes: ["quota"], quota: [[10, 5], [0, 4]])
interrupt("Retry delay", :int, outcomes: ["quota"], quota: [[10, 5], [0, 4]])

sandbox do
  args = %w[--pilot ft-card-reactions --output pilot]
  cli(*args, "--limit", "4")
  read = -> { CSV.read("pilot/runs.csv", headers: true) }
  first = read.call
  raise unless first["scored"].count("true") == 4 && first[3]["mode_number"] == "3"
  raise unless first[3].values_at("first_sorbet_untyped_usages", "final_sorbet_untyped_usages") == %w[0 1]
  cli(*args)
  final = read.call
  raise unless first.headers == final.headers && first.first(4).map(&:fields) == final.first(4).map(&:fields)
  raise unless final["scored"].count("true") == 6 && final["first_sorbet_untyped_usages"].compact == ["0"]
  before = Dir["pilot/*.csv"].to_h { |file| [file, File.binread(file)] }
  cli(*args, "--export-only")
  raise unless records.count("solve") == 6 && records.count("quota") == 6 && records.count("grade") == 6
  raise unless before.size == 2 && before.all? { |file, bytes| File.binread(file) == bytes }
  puts "Synthetic pilot resumed after Sorbet, retained four rows and reproduced both exports"
end

sandbox do
  text = cli("--main")
  raise text[-200..] unless text.include?("360/360") && text.include?("COMPLETED")
  raise unless rows["scored"].count("true") == 360 && text.include?("360/360 graded") && !text.include?("Audit pending")
  raise unless attempts.size == 360 && attempts["cell_id"].uniq.size == 360 && records.count("grade") == 360
  raise unless rows["first_sorbet_untyped_usages"].compact == ["0"] * 60 && rows["final_sorbet_untyped_usages"].compact == ["1"] * 60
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
