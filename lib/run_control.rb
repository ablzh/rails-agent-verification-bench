# frozen_string_literal: true

require "fileutils"
require "json"
require "socket"

# One foreground supervisor, one isolated worker. Only typed progress messages
# cross the socket. The FIFO is a one-way latch: nobody ever drains its byte.
class RunControl
  CAFFEINATE = "/usr/bin/caffeinate"
  class Failure < RuntimeError; end

  def initialize(schedule)
    @lock = "#{schedule}.lock"
    @gate = "#{@lock}.gate"
    @request = "#{@lock}.stop"
    @receipt = "#{@lock}.run"
  end

  def self.stop(schedule, &block) = new(schedule).stop(&block)

  def stop
    return :idle unless File.exist?(@gate)
    gate do
      return :idle unless File.file?(@receipt)
      # Keep this exact inode, even if another invocation starts immediately.
      @ticket = File.open(@receipt, "r")
      return :idle if @ticket.flock(File::LOCK_SH | File::LOCK_NB)
      File.open(@request, File::WRONLY | File::NONBLOCK) { |pipe| pipe.write_nonblock("!") }
    end
    yield if block_given?
    @ticket.flock(File::LOCK_SH)
    @ticket.read == "safe" ? :stopped : :failed
  rescue SystemCallError, IOError
    :failed
  ensure
    @ticket&.close
  end

  def run(view)
    FileUtils.mkdir_p(File.dirname(@lock))
    gate do
      @owner = File.open(@lock, "a")
      raise Failure, "Schedule already in use" unless @owner.flock(File::LOCK_EX | File::LOCK_NB)
      FileUtils.rm_f([@request, @receipt])
      File.mkfifo(@request, 0o600)
      @stop = File.open(@request, File::RDWR | File::NONBLOCK)
      @ticket = File.open(@receipt, "wx", 0o600)
      @ticket.flock(File::LOCK_EX)
      @old_int = Signal.trap("INT") { @stop.write_nonblock("!", exception: false) }
    end

    parent, @channel = UNIXSocket.pair
    pid = fork do
      parent.close
      Process.setpgrp
      Signal.trap("INT", "IGNORE")
      STDIN.reopen(File::NULL)
      STDOUT.reopen(File::NULL, "w")
      STDERR.reopen(File::NULL, "w")
      begin
        yield self
        event(:finished)
        exit! true
      rescue StandardError, SystemExit => e
        message = e.is_a?(Failure) ? e.message : "Worker failure. Inspect the saved attempt before resuming."
        event(:error, message:)
        exit! false
      end
    end
    @channel.close
    @awake = inhibit_sleep
    complete = monitor(parent, view)
    success = Process.wait2(pid).last.success? && complete
    pid = nil
    finish(success)
  ensure
    # Closing the socket makes a surviving worker refuse further reservations.
    parent&.close
    Process.wait(pid) if pid
    @channel&.close
    finish(false) if @stop && !@stop.closed?
    @owner&.close
  end

  def event(name, **data)
    @channel.puts(JSON.generate([name, data]))
  rescue Errno::EPIPE, Errno::ECONNRESET
    # A lost supervisor must not interrupt a measured attempt. The next
    # reservation will see EOF on the socket and refuse to start.
    nil
  end

  def stopping?(timeout = 0)
    !!IO.select([@stop, @channel], nil, nil, timeout)
  end

  # The check and creation of attempt.json form the admission boundary.
  def reserve
    gate do
      return false if stopping?
      yield
      true
    end
  end

  private

  def gate
    File.open(@gate, "a", 0o600) do |guard|
      guard.flock(File::LOCK_EX)
      yield
    end
  end

  def monitor(parent, view)
    watched = [parent, @stop]
    if view.respond_to?(:resize) && Signal.list.key?("WINCH")
      resize, notify = IO.pipe
      previous = Signal.trap("WINCH") { notify.write_nonblock("!", exception: false) }
      watched << resize
    end
    complete = false
    loop do
      ready = IO.select(watched, nil, nil, view.refresh)&.first || []
      if ready.include?(resize)
        resize.read_nonblock(4096, exception: false)
        view.resize
      end
      if ready.include?(@stop)
        watched.delete(@stop)
        view.event(:stopping)
      end
      next unless ready.include?(parent)
      line = parent.gets
      break unless line
      name, data = JSON.parse(line, symbolize_names: true)
      if name == "finished"
        complete = true
      else
        view.event(name.to_sym, data)
      end
    end
    complete
  ensure
    Signal.trap("WINCH", previous) if previous
    resize&.close
    notify&.close
  end

  def inhibit_sleep
    return unless File.executable?(CAFFEINATE)
    Process.spawn(CAFFEINATE, "-i", "-w", Process.pid.to_s, pgroup: true,
                  in: File::NULL, out: File::NULL, err: File::NULL)
  rescue SystemCallError
    nil
  end

  def release_sleep
    Process.kill("TERM", @awake)
  rescue Errno::ESRCH
    nil
  ensure
    Process.wait(@awake)
    @awake = nil
  end

  def finish(success)
    release_sleep if @awake
    gate do
      requested = IO.select([@stop], nil, nil, 0)
      Signal.trap("INT", @old_int) if @old_int
      @stop.close
      FileUtils.rm_f([@request, @receipt])
      @owner.close
      @ticket&.write("safe") if success
      return :failed unless success
      requested ? :stopped : :completed
    ensure
      @ticket&.close
    end
  end
end
