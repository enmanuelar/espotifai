require 'socket'

class Espotifai
  LOG_PATH = 'soloist.log'.freeze

  attr_accessor :pid, :host, :port

  def initialize(host, port)
    @host = host
    @port = port
  end

  def start
    puts "Initializing soloist on ws:#{@host}:#{@port}"
    pid = Process.spawn(
      '.././soloist',
      '--device-name', 'Espotifai',
      '--api-key', ENV.fetch('SOLOIST_API_KEY'),
      '--ws', "#{@host}:#{@port}",
      in: File::NULL,
      out: LOG_PATH,
      err: %i[child out]
    )

    Process.detach(pid)
    wait_until_ready
    pid
  end

  def wait_until_ready(timeout: 10)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout

    loop do
      Socket.tcp(@host, @port, connect_timeout: 1) {}
      return
    rescue Errno::ECONNREFUSED, Errno.timeout
      raise 'Soloist startup timed out' if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

      sleep 0.2
    end
  end
end
