# frozen_string_literal: true

require "io/console"
require "time"

# Foreground-only projection of safe scheduling events. No filesystem,
# provider calls or polling of solver output, even during a long trial.
class Dashboard
  MODES = %w[Baseline Skills Sorbet Batch Hooks Critic].freeze
  PHASES = { "checking" => "Checking quota", "starting" => "Starting attempt",
             "environment_setup" => "Environment setup", "agent" => "Solve",
             "review_setup" => "Review setup", "first_check" => "First submission checks", "final_check" => "Final checks",
             "critic" => "Critic", "revision" => "Revision", "submission" => "Submission",
             "verifier" => "Grading", "saving" => "Saving artifacts" }.freeze
  SPINNER = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"
  ENTER = "\e[?1049h\e[?25l"
  LEAVE = "\e[0m\e[?25h\e[?1049l"

  def initialize(enabled:, budget:, io: $stdout, pilot: false)
    @pilot = pilot
    @io, @budget = io, budget
    @tty = enabled && io.tty? && ENV["TERM"] != "dumb"
    @start = clock
    @wait = 0
    @activity = []
    @phase = "Checking inputs"
    @state = "RUNNING"
    @stats = { total: pilot ? 6 : 360, modes: [0] * 6,
               seconds: 0, retries: 0, interruptions: 0, errors: 0 }
  end

  def event(name, data = {})
    now = clock
    message = case name
    when :history
      @stats = data
      @model = data[:model]
      @tty ? "RUNNING · #{count}" : "RUNNING · #{count} · Ctrl+C to stop safely"
    when :trial
      @trial = data
      @agent_start = @elapsed = nil
      @handoff = []
      @phase = case data[:action]
      when "reverify" then "Regrade saved patch"
      else "Preparing"
      end
      "#{trial} · #{@phase}"
    when :phase
      end_wait(now)
      key = data.fetch(:phase).to_s
      @agent_start ||= now if key == "agent"
      @elapsed = now - @agent_start if key == "submission" && @agent_start
      @phase = PHASES.fetch(key, "Working")
      @handoff << @phase if @handoff.last != @phase && @trial&.dig(:mode) == 6 && %w[agent critic revision].include?(key)
      @phase
    when :quota
      @windows = data[:windows]
      @measured = Time.at(data[:measured]).utc.strftime("%H:%M:%S")
      "Gemini quota · #{quota}"
    when :waiting
      @wait_start = now
      @resume = data[:until_at]
      @phase = data[:reason] == "retry" ? "Retry delay" : "Quota reset"
      "#{state} · #{@phase} · check at #{Time.at(@resume).utc.iso8601}"
    when :saved
      reason = if data[:interruptions] > @stats[:interruptions]
        "Quota interruption"
      elsif data[:errors] > @stats[:errors]
        "Ungraded error"
      else
        "Grade saved"
      end
      @stats = data
      @phase = "Saved"
      @tty ? "#{reason} · #{count}" : "#{reason} · #{count}"
    when :stopping
      @state = "GRACEFUL STOP REQUESTED"
    when :error
      @state = "FAILED"
      @error = data.fetch(:message)
    end
    return unless message
    @dirty = true
    @activity << "#{Time.now.utc.strftime("%H:%M:%S")}  #{message}"
    @activity.shift while @activity.size > 8
    log(@activity.last) unless @tty
  end

  def resize
    @dirty = true
    @previous = nil
  end

  # The controller sleeps in select until the next frame, event or stop.
  def refresh
    return unless @tty
    now = clock
    every = @wait_start && !@dirty ? 30 : 1
    if !@last || now - @last >= every
      height, width = @io.winsize
      height, width = 24, 80 unless height.positive? && width.positive?
      lines = frame(now, height, width - 1)
      if @previous && @size == [height, width] && @previous.size <= lines.size
        changes = lines.each_index.filter_map do |i|
          "\e[#{i + 1};1H#{lines[i]}\e[K" if lines[i] != @previous[i]
        end
        @io.write(changes.join) unless changes.empty?
      else
        start = @entered ? "" : ENTER
        @entered = true
        @io.write("#{start}\e[H#{lines.join("\e[K\r\n")}\e[K\e[J")
      end
      @size, @previous = [height, width], lines
      @last, @dirty = now, false
      every = @wait_start ? 30 : 1
    end
    [@last + every - clock, 0].max
  rescue StandardError
    restore
    @tty = false
    log("Dashboard unavailable. #{state} · #{count}")
    log(@activity.last)
    nil
  end

  def finish(result)
    restore
    status = { stopped: "STOPPED SAFELY", completed: "COMPLETED", failed: "FAILED" }.fetch(result)
    log(@error) if @tty && @error
    log("Worker exited unexpectedly. Inspect the last attempt before resuming.") if result == :failed && !@error
    return log(status) unless @model
    log("#{status} · #{count} · #{attempts}")
    log(times(clock))
    log("Resume with the same run_matrix command.") if result == :stopped
  end

  private

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  def state = @state == "RUNNING" && @wait_start ? "WAITING FOR QUOTA" : @state
  def done = @stats[:modes].sum
  def count = "#{done}/#{@stats[:total]} graded · #{@stats[:total] - done} left"
  def attempts = "Retries #{@stats[:retries]} · Interruptions #{@stats[:interruptions]} · Errors #{@stats[:errors]}"
  def paint(s, color = 81) = "\e[38;5;#{color}m#{s}\e[0m"
  def title(s) = paint(s, 117)
  def duration(s) = format("%02d:%02d:%02d", s.to_i / 3600, s.to_i / 60 % 60, s.to_i % 60)

  def end_wait(now)
    @wait += now - @wait_start if @wait_start
    @wait_start = @resume = nil
  end

  def times(now)
    wait = @wait + (@wait_start ? now - @wait_start : 0)
    mean = done.zero? ? "--" : duration(@stats[:seconds].to_f / done)
    "Active #{duration(now - @start - wait)} · Quota wait #{duration(wait)} · Mean #{mean}"
  end

  def trial
    return "Loading schedule" unless @trial
    "#{@trial[:task]} · Mode #{@trial[:mode]} · Rep #{@trial[:rep]}/#{@pilot ? 1 : 3} · Attempt #{@trial[:attempt]}"
  end

  def phase(now)
    if @wait_start
      "#{@phase} · check in #{duration([@resume - Time.now.to_i, 0].max)}"
    elsif @agent_start
      elapsed = @elapsed || now - @agent_start
      step = !@elapsed && @handoff.any? ? @handoff.join(" → ") : @phase
      "#{step} · Agent budget #{duration(elapsed)} / #{duration(@budget)}"
    else
      @phase
    end
  end

  def quota
    return "No reading yet" unless @windows
    @windows.map do |w|
      next "#{w[:label]} disabled" if w[:disabled]
      "#{w[:label]} #{w[:remaining_pct]}% ↻ #{Time.iso8601(w[:reset_at]).utc.strftime("%b %d %H:%M")}"
    end.join("   ")
  end

  def bar(value, maximum, width, color)
    n = (width * value.to_f / maximum).round.clamp(0, width)
    paint("█" * n, color) + paint("░" * (width - n), 239)
  end

  def frame(now, height, width)
    compact = height < 24 || width < 64
    spin = SPINNER[(now - @start).floor % SPINNER.size]
    label = @pilot ? "Stage 1 · Technical Pilot" : "Stage 1 · Verification Effectiveness"
    status = paint("#{spin} #{state}", state == "RUNNING" ? 78 : 221)
    header = width < label.size + state.size + 5 ? status : title(label.ljust(width - state.size - 2)) + status
    w = (width - 43).clamp(5, 38)
    lines = [header, "#{title("Overall Progress")}  #{bar(done, @stats[:total], w, 78)}  #{count}"]
    lines << attempts << times(now) if height >= 16
    if compact
      lines << @stats[:modes].each_with_index.map { |n, i| "M#{i + 1} #{n}" }.join("  ") if height >= 12
    else
      lines << title("Verification Modes")
      MODES.each_with_index do |mode, i|
        n = @stats[:modes][i]
        active = @trial && @trial[:mode] == i + 1
        prefix = "#{active ? "›" : " "} #{i + 1}  #{mode.ljust(10)}"
        lines << "#{active ? paint(prefix, 221) : prefix}  #{bar(n, @stats[:total] / 6, w, active ? 221 : 75)}  #{n}/#{@stats[:total] / 6}"
      end
    end
    lines << [title("Current Trial"), @model].compact.join(" · ") if height >= 16
    lines << trial << paint(phase(now), 221)
    lines << "#{title("Gemini Quota")}  #{@measured ? "as of #{@measured} UTC · ↻ reset UTC" : ""}"
    lines << quota
    hint = if @state != "RUNNING"
      "Waiting for cleanup · keep this terminal open"
    elsif @pilot
      "Ctrl+C or ruby bin/run_matrix --stop --schedule <pilot-dir>/schedule.json"
    else
      "Ctrl+C or ruby bin/run_matrix --stop  ·  finish current trial and stop"
    end
    available = height - lines.size - 2
    lines << title("Recent Activity · UTC") if available.positive?
    lines.concat(@activity.last([available, 0].max))
    lines = lines.take([height - 1, 1].max)
    lines << paint(hint, 110) if height > 1
    lines.map do |line|
      plain = line.gsub(/\e\[[\d;]*m/, "")
      plain.size > width ? plain[0, width] : line
    end
  end

  def restore
    @io.write(LEAVE) if @entered
  rescue StandardError
    nil
  ensure
    @entered = false
  end

  def log(message)
    @io.puts(message) if message
  rescue StandardError
    nil
  end
end
