require 'async'
require 'async/http/endpoint'
require 'async/websocket/client'

class SoloistClient
  attr_reader :connection

  def initialize(url)
    @endpoint = Async::HTTP::Endpoint.parse(url)
    @connection = Async::WebSocket::Client.connect(@endpoint)
  end

  def close
    @connection.close
  end

  def play
    send_command('play')
  end

  def pause
    send_command('pause')
  end

  def stop
    send_command('stop')
  end

  def next_track
    send_command('skip_next')
  end

  def previous_track
    send_command('skip_prev')
  end

  def volume(value)
    send_command('set_volume', volume: value)
  end

  def seek(position_ms)
    send_command('seek', position_ms: position_ms)
  end

  def queue
    send_command('get_queue', limit: 10)
  end

  def get_state
    send_command('get_state')
  end

  def read
    @connection.read&.to_h
  end

  def send_command(command, **params)
    message = Protocol::WebSocket::TextMessage.generate({
                                                          type: 'command',
                                                          command: command,
                                                          **params
                                                        })
    @connection.write(message)
    @connection.flush
  end
end
