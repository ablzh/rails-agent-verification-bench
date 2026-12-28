# frozen_string_literal: true

ENV["TERM"] = "xterm-256color"
require "stringio"
require_relative "../lib/dashboard"

class Screen < StringIO
  attr_accessor :size, :fault
  def tty? = true
  def winsize
    raise IOError if fault
    size
  end
end

def sample(view)
  view.event(:history, model: "gemini-helium-high", total: 360, modes: [19, 19, 19, 18, 19, 18],
             retries: 3, interruptions: 2, errors: 1, seconds: 112 * 810)
  view.event(:trial, task: "ft-card-reactions", mode: 6, rep: 1, attempt: 2, action: "quota")
  view.event(:phase, phase: "checking")
  view.event(:quota, windows: [{ label: "5h", remaining_pct: 3, reset_at: "2026-12-23T05:00:00Z" },
                              { label: "weekly", remaining_pct: 45, reset_at: "2026-12-26T21:00:00Z" }], measured: Time.now.to_i)
  view.event(:phase, phase: "agent")
  view.event(:phase, phase: "critic")
end

screen = Screen.new
screen.size = [26, 92]
view = Dashboard.new(enabled: true, budget: 5400, io: screen)
sample(view)
view.refresh
out = screen.string.gsub(/\e\[[0-9;?]*[a-zA-Z]/, "")
%w[RUNNING Overall Verification Current Gemini Recent 112/360 19/60 graded 248 ft-card-reactions Critic 3% gemini-helium-high].each do |part|
  raise "Missing #{part} in #{out}" unless out.include?(part)
end
raise if out.include?("Audit pending")
raise unless screen.string.include?("\e[?25l")
if ARGV.include?("--preview")
  frame = screen.string.gsub(/\e\[[?\d]*[hlHKJ]/, "")
  puts($stdout.tty? ? frame : out)
end
length = screen.string.size
view.refresh
raise "Too many renders" unless length == screen.string.size
sleep 1.02
screen.string = +""
view.event(:phase, phase: "revision")
view.refresh
raise "Repeated static panel" if screen.string.include?("Overall Progress")
raise "Missing observed handoff" unless screen.string.include?("Solve → Critic → Revision")
screen.size = [11, 44]
sleep 1.02
screen.string = +""
view.event(:waiting, until_at: Time.now.to_i + 120, reason: "quota")
delay = view.refresh
small = screen.string.gsub(/\e\[[0-9;?]*[a-zA-Z]/, "")
raise small unless small.lines.size <= 11 && small.lines.all? { |l| l.chomp.size < 44 } &&
  small.include?("WAITING FOR QUOTA") && delay > 29
screen.fault = true
view.event(:stopping)
sleep 1.02
view.refresh
view.finish(:stopped)
raise screen.string unless screen.string.include?("\e[?25h") && screen.string.include?("STOPPED SAFELY") &&
  screen.string.include?("GRACEFUL STOP REQUESTED")
puts "TTY, resize, rate limits, plain fallback and terminal restoration passed"

pilot_screen = Screen.new
pilot_screen.size = [26, 92]
pilot = Dashboard.new(enabled: true, budget: 5400, io: pilot_screen, pilot: true)
pilot.event(:trial, task: "ft-card-reactions", mode: 5, rep: 1, attempt: 1, action: "start")
pilot.refresh
raise "Pilot counts or stop command incorrect" unless %w[Technical Pilot 0/6 0/1 1/1 --schedule].all? { |s| pilot_screen.string.include?(s) }
raise if pilot_screen.string.include?("/360")
pilot.finish(:completed)
puts "Pilot labels, denominators and stop hint passed"

[true, false].each do |tty|
  screen = Screen.new
  screen.size = [26, 92]
  view = Dashboard.new(enabled: tty, budget: 5400, io: screen)
  view.event(:quota, windows: [{ label: "5h", disabled: true },
    { label: "weekly", remaining_pct: 0, reset_at: "2026-12-28T03:39:34Z" }], measured: Time.now.to_i)
  view.event(:waiting, reason: "quota", until_at: Time.now.to_i + 120)
  view.refresh
  raise unless screen.string.include?("5h disabled") && screen.string.include?("weekly 0%") &&
    screen.string.include?("WAITING FOR QUOTA") && !screen.string.include?("5h 0%")
  view.finish(:stopped)
end
puts "Disabled 5h and weekly zero render in TTY and plain output"
