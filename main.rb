# frozen_string_literal: true

require_relative 'Espotifai'
require_relative 'SoloistClient'
require_relative 'playback'
require_relative 'player_view'
require_relative 'queue_search'
require_relative 'log_viewer'
require_relative 'key_prompt'

class Player
  CONNECTION_ERRORS = [IOError, SystemCallError, Protocol::WebSocket::Error].freeze

  def initialize(client, tui, log_path: Espotifai::LOG_PATH, soloist: nil, session_state: nil)
    @client = client
    @soloist = soloist
    @log_path = log_path
    @playback = Playback.new
    @attached = !session_state.nil?
    @playback.update(session_state) if @attached
    @view = PlayerView.new(tui, @playback)
    @tui = tui
  end

  def run(task)
    listener = task.async do
      @attached ? @client.queue : refresh
      while (event = @client.read)
        previous = @playback.track
        @playback.update(event)
        if event[:type] == 'error'
          if Espotifai.key_error?([event[:code], event[:message]].join(' '))
            if @attached
              @view.notice = 'Existing Soloist rejected its key. Change it with , and restart Soloist.'
              @dirty = true
              next
            end
            @invalid_key = true
            break
          end
          message = @soloist&.safe_message(event[:message]) || 'Command failed'
          @view.notice = "Soloist · #{message}"
        end
        if @view.search && event[:type] == 'queue_changed'
          update_search(@view.search.query)
        elsif !@view.search && previous != @playback.track
          @view.select_track(0)
        end
        refresh if event[:type] == 'device_changed' && event[:is_active]
        @dirty = true
      end
      disconnect
    rescue *CONNECTION_ERRORS
      disconnect
    end

    loop do
      break :invalid if @invalid_key
      failure = @soloist&.failure
      break failure if failure

      @dirty = true if @view.logs&.refresh
      second = @playback.position / 1000
      if @dirty || @second != second
        @tui.draw { |frame| @view.draw(frame) }
        @dirty = false
        @second = second
      end
      event = @tui.poll_event(timeout: 0.0)
      @dirty = true if event.resize? || event.key?
      if event.key?
        break if event.interrupt?

        if @view.search&.editing?
          edit_search(event)
        elsif event.code == ','
          replacement = change_key
          break replacement if replacement
        else
          break if event.code == 'q'

          code = event.code
          handle_key(event.shift? && %w[l n].include?(code) ? code.upcase : code)
        end
      elsif event.paste? && @view.search&.editing?
        update_search(@view.search.query + event.content.gsub(/[[:cntrl:]]+/, ' '))
        @dirty = true
      end
      task.sleep(0.04)
    end
  ensure
    listener&.stop
    @client.stop unless @attached || @playback.status == 'disconnected'
  end

  private

  def change_key
    replacement = KeyPrompt.new(@tui).read(@attached ? :attached : :change)
    return replacement unless @attached && replacement.is_a?(String)

    @soloist.setup(replacement)
    @view.notice = 'Key saved locally. Restart Soloist to apply it.'
    nil
  rescue Espotifai::StartupError, SystemCallError, IOError
    @view.notice = 'Could not save key. Check your local Soloist installation.'
    nil
  end

  def refresh
    @client.get_state
    @client.queue
  end

  def disconnect
    @playback.update({ type: 'disconnected' })
    @view.notice = nil
    @view.search = nil
    @dirty = true
  end

  def update_search(query)
    index = @view.search.update(@playback.queue, @view.selected_index, query)
    @view.select_track(index)
  end

  def edit_search(event)
    search = @view.search
    case event.code
    when 'esc', 'escape'
      @view.select_track(search.origin)
      @view.search = nil
    when 'enter'
      if search.query.empty?
        @view.search = nil
      else
        search.confirm
      end
    when 'backspace'
      update_search(search.query.sub(/\X\z/, ''))
    when 'space'
      update_search(search.query + ' ')
    else
      update_search(search.query + event.char) if event.text? && !event.ctrl? && !event.alt?
    end
  end

  def handle_key(code)
    if @view.help
      @view.help = false if %w[? esc escape].include?(code)
      return
    end

    if code == 'L'
      @view.logs = @view.logs ? nil : LogViewer.new(@log_path)
      return
    end

    if @view.logs
      @view.logs.scroll(code)
      @view.logs = nil if %w[esc escape].include?(code)
      return
    end

    @view.notice = nil
    if @view.search && %w[n N].include?(code)
      @view.select_track(@view.search.jump(@view.selected_index, backwards: code == 'N'))
      return
    end

    case code
    when '?' then @view.help = true
    when '/' then @view.search = QueueSearch.new(@view.selected_index) unless @playback.status == 'disconnected'
    when 'esc', 'escape' then @view.search = nil
    when 'j' then @view.select_track(@view.selected_index + 1)
    when 'k' then @view.select_track(@view.selected_index - 1)
    when 'home' then @view.select_track(0)
    when 'end' then @view.select_track(@playback.queue.size - 1)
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
    when 'enter'
      return if @view.search&.matches&.empty?

      track = @playback.queue[@view.selected_index]
      return unless track

      if track.uri.to_s.strip.empty?
        @view.notice = 'Track has no Spotify URI'
      else
        @client.play(uri: track.uri)
        @view.search = nil
      end
    when 's' then @client.pause
    when 'n' then @client.next_track
    when 'p' then @client.previous_track
    when '+', 'up' then @client.volume([volume + 5, 100].min) if volume
    when '-', 'down' then @client.volume([volume - 5, 0].max) if volume
    when 'm'
      return unless volume

      @restore_volume = volume if volume.positive?
      @client.volume(volume.zero? ? (@restore_volume || 5) : 0)
    when 'h', 'left' then seek_by(-10_000)
    when 'l', 'right' then seek_by(10_000)
    end
  end

  def seek_by(delta)
    duration = @playback.track&.duration
    return unless duration&.positive?

    @client.seek((@playback.position + delta).clamp(0, duration))
  end
end

class Application
  def initialize(tui, soloist)
    @tui = tui
    @soloist = soloist
  end

  def run
    return play(attach: true) if @soloist.port_in_use?

    @soloist.check_installation
    action = @soloist.configured? ? :start : :missing
    loop do
      case action
      when :missing, :invalid
        action = KeyPrompt.new(@tui).read(action)
      when :expired
        raise Espotifai::StartupError, Espotifai::EXPIRED
      when :start, String
        action = session(action)
      else
        return
      end
    end
  end

  private

  def session(action)
    @soloist.setup(action) if action.is_a?(String)
    @soloist.start
    play(attach: false)
  rescue Espotifai::InvalidKey
    :invalid
  ensure
    @soloist.stop
  end

  def play(attach:)
    Sync do |task|
      client = nil
      url = "http://#{@soloist.host}:#{@soloist.port}"
      if attach
        begin
          state = task.with_timeout(2) do
            client = SoloistClient.new(url)
            client.session_state
          end
        rescue Async::TimeoutError, Protocol::HTTP::Error, IOError, SystemCallError, JSON::ParserError, TypeError
          state = nil
        end
        unless state
          raise Espotifai::StartupError, "Port #{@soloist.port} is in use, but Soloist did not respond."
        end
      else
        client = SoloistClient.new(url)
      end
      Player.new(client, @tui, soloist: @soloist, session_state: state).run(task)
    ensure
      client&.close
    end
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    RatatuiRuby.run { |tui| Application.new(tui, Espotifai.new('127.0.0.1', 9090)).run }
  rescue Espotifai::StartupError => e
    abort e.message
  rescue *Player::CONNECTION_ERRORS
    abort 'Could not launch or connect to Soloist. Check its permissions and soloist.log.'
  end
end
