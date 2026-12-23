require 'async'
require 'async/http/endpoint'
require 'async/websocket/client'

class SoloistClient
  QUEUE_LIMIT = 20
  QUEUE_BROADCAST_LIMIT = 10

  attr_reader :connection

  def initialize(url)
    @endpoint = Async::HTTP::Endpoint.parse(url)
    @connection = Async::WebSocket::Client.connect(@endpoint)
  end

  def close
    @connection.close
  end

  def play(uri: nil)
    uri ? send_command('play', uri:) : send_command('play')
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
    @queue_pending = true
    send_command('get_queue', limit: QUEUE_LIMIT)
  end

  def get_state
    send_command('get_state')
  end

  # Verify an existing listener on the same socket the player will use. Soloist
  # can send auth_state first, even when there is no paired Spotify account.
  def session_state
    get_state
    8.times do
      event = @connection.read&.parse
      case event
      in { type: 'auth_state', logged_in: true | false }
        return event
      in { type: 'playback_state', status: String }
        return event
      in { type: String }
        next
      else
        return nil
      end
    end
    nil
  end

  def read
    event = @connection.read&.to_h
    case event&.dig(:type)
    when 'queue_changed'
      # Soloist caps broadcasts at 10 and uses the same event for get_queue replies.
      refresh = !@queue_pending && event[:upcoming]&.size == QUEUE_BROADCAST_LIMIT
      @queue_pending = false
      queue if refresh
    when 'error'
      @queue_pending = false
    end
    event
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
