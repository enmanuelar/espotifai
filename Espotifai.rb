# frozen_string_literal: true

require 'socket'
require 'open3'

class Espotifai
  LOG_PATH = 'soloist.log'
  EXPIRED = 'Soloist has expired. Install a current build at ../soloist and restart Espotifai.'
  NO_ENV_KEY = { 'SOLOIST_API_KEY' => nil }.freeze
  BUILD_LIFETIME = 90 * 86_400
  class StartupError < StandardError; end
  class InvalidKey < StartupError; end

  attr_reader :host, :port

  def self.data_dir
    return File.expand_path('~/Library/Application Support/soloist') if RUBY_PLATFORM.include?('darwin')

    ENV['STATE_DIRECTORY'] || File.join(ENV['XDG_DATA_HOME'] || File.expand_path('~/.local/share'), 'soloist')
  end

  def initialize(host, port, binary: '../soloist', data_dir: self.class.data_dir, log_path: LOG_PATH)
    @host, @port = host, port
    @binary, @log_path = binary, log_path
    @directory = ['--data-dir', data_dir]
    @credential = File.join(data_dir, 'credentials', 'api_key')
  end

  def check_installation
    raise StartupError, 'Install Soloist at ../soloist and make it executable.' unless File.executable?(@binary)

    version, status = Open3.capture2e(NO_ENV_KEY, @binary, '--version')
    build = version[/\bbuild (\d{10})\b/, 1]
    if status.exitstatus == 10 || (build && Time.now.to_i >= build.to_i + BUILD_LIFETIME)
      raise StartupError, EXPIRED
    end
    raise StartupError, 'Cannot run Soloist. Check the installed build.' unless status.success?
  end

  def port_in_use?
    TCPServer.open(@host, @port, &:close)
    false
  rescue Errno::EADDRINUSE
    true
  end

  def configured?
    !!File.size?(@credential) || !ENV['SOLOIST_API_KEY'].to_s.strip.empty?
  end

  def setup(key)
    raise InvalidKey if key.empty? || key.match?(/[[:space:][:cntrl:]]/)

    # Only Soloist writes its credential. Never put user input in argv or ENV.
    output, status = Open3.capture2e(NO_ENV_KEY, @binary, 'setup-api-key', *@directory,
                                    stdin_data: "#{key}\n", umask: 0o077)
    raise StartupError, EXPIRED if status.exitstatus == 10
    raise InvalidKey if !status.success? && self.class.key_error?(output)
    unless status.success? && File.size?(@credential)
      raise StartupError, 'Could not save the API key. Check Soloist supports setup-api-key and can write its data directory.'
    end

    File.chmod(0o600, @credential)
    @secret = key
    true
  end

  def self.key_error?(message)
    text = message.to_s.tr('_-', ' ')
    text.match?(/\b(api ?key|device credential|api token)\b/i) &&
      text.match?(/\b(missing|no|invalid|expired|revoked|rejected|incorrect|required|unauthorized|not (set|valid|found|provided|configured))\b/i)
  end

  def safe_message(message)
    line = message.to_s.scrub
    line = line.gsub(@secret, '[redacted]') unless @secret.to_s.empty?
    return '[credential message hidden]' if line.match?(/\b(api[ _-]?key|authorization|bearer|token|secret)\b/i)

    line
  end

  def start
    raise StartupError, "Port #{@port} is already in use. Reopen Espotifai to connect." if port_in_use?
    @failure = nil
    # A saved key takes precedence over an old export after a settings change.
    stored = File.size?(@credential)
    @secret = ENV['SOLOIST_API_KEY'] unless stored
    env = stored ? NO_ENV_KEY : {}
    log = File.open(@log_path, File::WRONLY | File::CREAT | File::TRUNC | File::NOFOLLOW, 0o600)
    log.chmod(0o600)
    log.sync = true
    reader, writer = IO.pipe
    pid = Process.spawn(env, @binary, '--device-name', 'Espotifai', *@directory, '--ws', "#{@host}:#{@port}",
                        in: File::NULL, out: writer, err: writer, umask: 0o077)
    @child = Process.detach(pid)
    @logger = Thread.new { capture_log(reader, log) }
    writer.close
    wait_until_ready
  ensure
    unless @logger
      writer&.close
      reader&.close
      log&.close
    end
  end

  def failure
    return :expired if @child && !@child.alive? && @child.value&.exitstatus == 10

    @failure
  end

  def stop
    return unless @child

    if @child.alive?
      Process.kill('TERM', @child.pid)
      Process.kill('KILL', @child.pid) unless @child.join(2)
    end
  rescue Errno::ESRCH
    # The process exited between the check and the signal.
  ensure
    @child&.join
    @logger&.join
    @child = @logger = @secret = nil
  end

  private

  def capture_log(reader, log)
    reader.each_line do |raw|
      line = raw.force_encoding('UTF-8').scrub
      if line.match?(/\b(build of soloist|soloist build) (has |is )?expired\b/i)
        @failure = :expired
        log.puts EXPIRED
      elsif self.class.key_error?(line)
        @failure = :invalid
        log.puts 'Soloist rejected the API key.'
      else
        log.puts safe_message(line)
      end
    end
  ensure
    reader.close
    log.close
  end

  def wait_until_ready
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
    loop do
      exited = @child.join(0)
      @logger.join if exited
      raise StartupError, EXPIRED if failure == :expired
      raise InvalidKey if failure == :invalid
      raise StartupError, 'Soloist exited during startup. Check soloist.log.' if exited

      begin
        Socket.tcp(@host, @port, connect_timeout: 0.2, &:close)
        return
      rescue Errno::ECONNREFUSED, Errno::ETIMEDOUT
        raise StartupError, 'Soloist startup timed out. Check soloist.log.' if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        sleep 0.1
      end
    end
  end
end
