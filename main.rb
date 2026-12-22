# frozen_string_literal: true

require_relative 'Espotifai'
require_relative 'SoloistClient'
require_relative 'playback'
require_relative 'player_view'

class Player
  CONNECTION_ERRORS = [IOError, SystemCallError, Protocol::WebSocket::Error].freeze

  def initialize(client, tui)
    @client = client
    @playback = Playback.new
    @view = PlayerView.new(tui, @playback)
    @tui = tui
  end

  def run(task)
    listener = task.async do
      refresh
      while (event = @client.read)
        previous = @playback.track
        @playback.update(event)
        @view.scroll(0) if previous != @playback.track
        refresh if event[:type] == 'device_changed' && event[:is_active]
        @dirty = true
      end
      disconnect
    rescue *CONNECTION_ERRORS
      disconnect
    end

    loop do
      second = @playback.position / 1000
      if @dirty || @second != second
        @tui.draw { |frame| @view.draw(frame) }
        @dirty = false
        @second = second
      end
      event = @tui.poll_event(timeout: 0.0)
      @dirty = true if event.resize? || event.key?
      if event.key?
        break if event.code == 'q' || event.interrupt?

        handle_key(event.code)
      end
      task.sleep(0.04)
    end
  ensure
    listener&.stop
    @client.stop unless @playback.status == 'disconnected'
  end

  private

  def refresh
    @client.get_state
    @client.queue
  end

  def disconnect
    @playback.update({ type: 'disconnected' })
    @dirty = true
  end

  def handle_key(code)
    if @view.help
      @view.help = false if %w[? esc escape].include?(code)
      return
    end

    case code
    when '?' then @view.help = true
    when 'j' then @view.scroll(@view.offset + 1)
    when 'k' then @view.scroll(@view.offset - 1)
    when 'home' then @view.scroll(0)
    when 'end' then @view.scroll(@playback.queue.size)
    else
      control(code) unless @playback.status == 'disconnected'
    end
  rescue *CONNECTION_ERRORS
    disconnect
  end

  def control(code)
    volume = @playback.volume
    case code
    when ' ', 'space' then @playback.playing? ? @client.pause : @client.play
    when 's' then @client.pause
    when 'n' then @client.next_track
    when 'p' then @client.previous_track
    when '+', 'up' then @client.volume([volume + 5, 100].min) if volume
    when '-', 'down' then @client.volume([volume - 5, 0].max) if volume
    when 'm'
      return unless volume

      @restore_volume = volume if volume.positive?
      @client.volume(volume.zero? ? (@restore_volume || 5) : 0)
    when 'left', 'right'
      duration = @playback.track&.duration
      return unless duration&.positive?

      delta = code == 'left' ? -10_000 : 10_000
      @client.seek((@playback.position + delta).clamp(0, duration))
    end
  end
end

if $PROGRAM_NAME == __FILE__
  host = '127.0.0.1'
  port = 9090
  Espotifai.new(host, port).start

  Async do |task|
    client = SoloistClient.new("http://#{host}:#{port}")
    RatatuiRuby.run { |tui| Player.new(client, tui).run(task) }
  ensure
    client&.close
  end
end
