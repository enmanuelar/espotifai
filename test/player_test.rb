# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require_relative '../main'
require 'ratatui_ruby/test_helper'

class PlayerTest < Minitest::Test
  include RatatuiRuby::TestHelper

  def setup
    @playback = Playback.new
    @tui = RatatuiRuby::TUI.new
    @view = PlayerView.new(@tui, @playback)
  end

  def item(title)
    { decorations: {
      identity: { name: title },
      creators: %w[One Two].map { |name| { entity: { decorations: { identity: { name: } } } } },
      parent: { entity: { decorations: { identity: { name: 'An album' } } } },
      playback: { duration_ms: 190_000 }
    } }
  end

  def snapshot
    { type: 'playback_state', item: item('A song'), status: 'playing', volume: 65,
      position: { position_ms: 83_000, speed: 1 } }
  end

  def queue_event(size)
    upcoming = (1..size).map { |i| { item: item("Song #{i}").merge(uri: "spotify:track:#{i}") } }
    { type: 'queue_changed', upcoming: }
  end

  def render(width = 80, height = 24)
    with_test_terminal(width, height) do
      @tui.draw { |frame| @view.draw(frame) }
      RatatuiRuby.get_buffer_content
    end
  end

  def test_keyboard_controls_and_shutdown
    client = Minitest::Mock.new
    client.expect(:get_state, nil)
    client.expect(:queue, nil)
    client.expect(:read, snapshot.merge(status: 'paused', volume: 99))
    client.expect(:read, nil) { sleep }
    client.expect(:volume, nil, [100])
    client.expect(:volume, nil, [0])
    client.expect(:seek, nil, [73_000])
    client.expect(:seek, nil, [93_000])
    client.expect(:seek, nil, [73_000])
    client.expect(:seek, nil, [93_000])
    client.expect(:play, nil)
    client.expect(:stop, nil)

    with_test_terminal do
      inject_keys(:up, 'm', 'h', 'l', :left, :right, '?', 'n', 'h', 'l', :esc, ' ', 'q')
      Async { |task| Player.new(client, @tui).run(task) }.wait
    end
    assert_mock client
  end

  def test_progress_pauses_resumes_and_resyncs
    @playback.update(snapshot, now: 0)
    assert_equal 85_000, @playback.position(2000)
    @playback.update({ type: 'playback_changed', status: 'paused' }, now: 3000)
    assert_equal 86_000, @playback.position(9000)
    @playback.update({ type: 'playback_changed', status: 'playing' }, now: 10_000)
    @playback.update({ type: 'position_sync', position: { position_ms: 1000, speed: 1.5 } }, now: 12_000)
    assert_equal 4000, @playback.position(14_000)
    assert_equal 190_000, @playback.position(500_000)
  end

  def test_track_change_keeps_volume_and_resets_position
    @playback.update(snapshot, now: 0)
    @playback.update({ type: 'track_changed', item: item('New song') }, now: 1000)
    assert_equal 65, @playback.volume
    assert_equal 0, @playback.position(1000)
    assert_equal 'New song', @playback.track.title
    assert_equal 'One, Two', @playback.track.artists
  end

  def queue_client(event)
    client = Minitest::Mock.new
    client.expect(:get_state, nil)
    client.expect(:queue, nil)
    client.expect(:read, snapshot)
    client.expect(:read, event)
    client.expect(:read, nil) { sleep }
    client.expect(:stop, nil)
    client
  end

  def test_queue_keys_move_the_highlight_when_all_tracks_fit
    client = queue_client(queue_event(4))
    with_test_terminal(110, 34) do
      inject_keys('k', 'j', 'j', 'k', 'q')
      Async { |task| Player.new(client, @tui).run(task) }.wait
      assert_match(/›\s+2 Song 2/, RatatuiRuby.get_buffer_content)
    end
    assert_mock client
  end

  def test_log_toggle_scrolling_and_return_to_search
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'soloist.log')
      File.write(path, (1..12).map { |i| "event #{i}" }.join("\n"))
      client = queue_client(queue_event(4))
      with_test_terminal(30, 10) do
        inject_keys(:shift_l, 'k', 'q')
        Async { |task| Player.new(client, @tui, log_path: path).run(task) }.wait
        screen = RatatuiRuby.get_buffer_content
        assert_includes screen, 'Soloist logs'
        assert_includes screen, 'HISTORY'
        assert_includes screen, 'event 11'
        refute_includes screen, 'event 12'
      end
      assert_mock client

      client = queue_client(queue_event(4))
      with_test_terminal do
        inject_keys('/', 'L', :backspace, '3', :enter, 'L', 'j', :enter, 'L', 'L', :esc, 'q')
        Async { |task| Player.new(client, @tui, log_path: path).run(task) }.wait
        screen = RatatuiRuby.get_buffer_content
        assert_match(/›\s+3 Song 3/, screen)
        assert_includes screen, '/3'
        assert_includes screen, 'L Logs'
      end
      assert_mock client
    end
  end

  def test_log_view_follows_writes_until_scrolled_and_handles_truncation
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'soloist.log')
      logs = @view.logs = LogViewer.new(path)
      logs.refresh(now: 0)
      assert_includes render, 'Cannot read soloist.log'
      File.write(path, '')
      logs.refresh(now: 1)
      assert_includes render, 'Waiting for logs'
      File.write(path, (1..205).map { |i| "entry #{i}\n" }.join)
      logs.refresh(now: 2)
      assert_includes render, 'entry 205'
      logs.scroll('home')
      File.open(path, 'a') { |file| file.puts 'latest entry' }
      refute logs.refresh(now: 3)
      assert_includes render, 'entry 6'
      logs.scroll('end')
      assert logs.refresh(now: 4)
      assert_includes render, 'latest entry'
      File.write(path, 'restarted')
      logs.refresh(now: 5)
      screen = render
      assert_includes screen, 'LIVE'
      assert_includes screen, 'restarted'
      refute_includes screen, 'latest entry'
    end
  end

  def test_log_output_wraps_and_sanitizes_terminal_controls_and_invalid_bytes
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'soloist.log')
      File.binwrite(path, "\0" * 70_000 + "\e[31mError\e[0m \xff\n" + '歌' * 14 + 'details')
      @view.logs = LogViewer.new(path)
      @view.logs.refresh
      screen = render(30, 10)
      assert_includes screen, 'Error �'
      refute_includes screen, '[31m'
      assert_includes screen, 'details'
      assert_includes render, '歌' * 14 + 'details'
    end
  end

  def test_search_scrolls_to_a_title_and_confirms_without_playing
    client = queue_client(queue_event(20))
    with_test_terminal(80, 24) do
      inject_keys('/', *'sOnG 21'.chars, :backspace, '0', :enter, 'q')
      Async { |task| Player.new(client, @tui).run(task) }.wait
      screen = RatatuiRuby.get_buffer_content
      assert_match(/›\s+20 Song 20/, screen)
      assert_includes screen, '14–20 of 20 tracks'
      assert_includes screen, '1/1'
      assert_includes screen, 'n/N'
    end
    assert_mock client
  end

  def test_artist_matches_wrap_in_both_directions_and_enter_plays_the_result
    client = queue_client(queue_event(4))
    client.expect(:play, nil, [], uri: 'spotify:track:4')
    client.expect(:next_track, nil)
    with_test_terminal do
      inject_keys('/', *'TWO'.chars, :enter, :shift_n, 'n', 'N', :enter, 'n', 'q')
      Async { |task| Player.new(client, @tui).run(task) }.wait
      assert_match(/›\s+4 Song 4/, RatatuiRuby.get_buffer_content)
      assert_includes RatatuiRuby.get_buffer_content, '/ Search'
    end
    assert_mock client
  end

  def test_escape_cancels_a_preview_and_clears_a_confirmed_search
    client = queue_client(queue_event(4))
    client.expect(:next_track, nil)
    with_test_terminal do
      inject_keys('/', '3', :enter, :esc, 'n', '/', '1', :esc, 'q')
      Async { |task| Player.new(client, @tui).run(task) }.wait
      assert_match(/›\s+3 Song 3/, RatatuiRuby.get_buffer_content)
    end
    assert_mock client
  end

  def test_no_match_keeps_prompt_open_and_captures_shortcut_keys
    client = queue_client(queue_event(4))
    with_test_terminal(30, 10) do
      inject_keys('/', 'q', 's', 'h', 'n', '?', ' ', '[', :enter, :ctrl_c)
      Async { |task| Player.new(client, @tui).run(task) }.wait
      assert_includes RatatuiRuby.get_buffer_content, '/qshn? ['
      assert_includes RatatuiRuby.get_buffer_content, 'No matches'
    end
    assert_mock client
  end

  def test_empty_search_restores_selection_and_normal_shortcuts
    client = queue_client(queue_event(4))
    client.expect(:next_track, nil)
    with_test_terminal do
      inject_keys('j', '/', '4', :backspace, :enter, 'n', 'q')
      Async { |task| Player.new(client, @tui).run(task) }.wait
      assert_match(/›\s+2 Song 2/, RatatuiRuby.get_buffer_content)
    end
    assert_mock client
  end

  def test_long_search_keeps_the_end_visible_in_a_compact_terminal
    @playback.update(queue_event(4))
    @view.search = QueueSearch.new(0)
    @view.search.update(@playback.queue, 0, 'Very long song title')
    footer = render(30, 10).lines.last
    assert_match(%r{/….*title\s+No matches\s+Esc}, footer)
    assert_includes render, '/Very long song title'
  end

  def test_search_matches_literal_pasted_text
    event = queue_event(3)
    event[:upcoming].last[:item] = item('Pink + White')
    client = queue_client(event)
    with_test_terminal do
      inject_keys('/')
      inject_event(RatatuiRuby::Event::Paste.new(content: 'pink + white'))
      inject_keys(:enter, :enter, 'q')
      Async { |task| Player.new(client, @tui).run(task) }.wait
      assert_match(/›\s+3 Pink \+ White/, RatatuiRuby.get_buffer_content)
      assert_includes RatatuiRuby.get_buffer_content, 'Track has no Spotify URI'
    end
    assert_mock client
  end

  def test_search_recomputes_duplicate_matches_when_the_queue_changes
    @playback.update(queue_event(4))
    first, second = @playback.queue
    search = QueueSearch.new(2)
    assert_equal 0, search.update([first, first, second], 2, 'Song 1')
    assert_equal [0, 1], search.matches
    search.confirm
    assert_equal 1, search.update([second, first], 0, search.query)
    assert_equal [1], search.matches
    search.update([second], 1, search.query)
    assert_empty search.matches
  end

  def test_queue_requests_twenty_tracks_and_expands_capped_broadcasts_once
    socket = Minitest::Mock.new
    [20, 10, 10, 4].each { |size| socket.expect(:read, queue_event(size)) }
    2.times do
      socket.expect(:write, nil) do |message|
        message.to_h == { type: 'command', command: 'get_queue', limit: 20 }
      end
      socket.expect(:flush, nil)
    end

    Async::WebSocket::Client.stub(:connect, socket) do
      client = SoloistClient.new('http://127.0.0.1:9090')
      client.queue
      assert_equal 20, client.read[:upcoming].size
      assert_equal 10, client.read[:upcoming].size # Broadcast
      assert_equal 10, client.read[:upcoming].size # Reply with only ten tracks left
      assert_equal 4, client.read[:upcoming].size
    end
    assert_mock socket
  end

  def test_enter_plays_the_highlighted_track_after_scrolling
    client = queue_client(queue_event(20))
    client.expect(:play, nil, [], uri: 'spotify:track:20')

    with_test_terminal(80, 24) do
      inject_keys(:end, 'k', 'j', '?', :enter, :esc, :enter, 'q')
      Async { |task| Player.new(client, @tui).run(task) }.wait
      assert_includes RatatuiRuby.get_buffer_content, 'Enter Play'
      assert_includes RatatuiRuby.get_buffer_content, '14–20 of 20 tracks'
      assert_match(/›\s+20 Song 20/, RatatuiRuby.get_buffer_content)
    end
    assert_mock client
  end

  def test_enter_never_resumes_playback_for_an_empty_or_unplayable_selection
    missing_uri = { type: 'queue_changed', upcoming: [{ item: item('Unavailable') }] }
    [queue_event(0), missing_uri].each do |event|
      client = queue_client(event)
      with_test_terminal do
        inject_keys(:enter, 'q')
        Async { |task| Player.new(client, @tui).run(task) }.wait
        message = event[:upcoming].empty? ? 'Your queue is empty' : 'Track has no Spotify URI'
        assert_includes RatatuiRuby.get_buffer_content, message
      end
      assert_mock client
    end
  end

  def test_queue_scroll_and_resize
    @playback.update(snapshot.merge(status: 'paused'))
    @playback.update(queue_event(12))
    screen = render
    assert_includes screen, 'PAUSED'
    assert_includes screen, '1:23'
    assert_includes screen, '3:10'
    assert_includes screen, '1–7 of 12 tracks'
    assert_includes screen, 'Space Play'
    refute_includes screen, 'Song 12'
    assert_match(/›\s+1 Song 1 /, screen)
    @view.select_track(6)
    assert_includes render, '1–7 of 12 tracks'
    @view.select_track(7)
    assert_includes render, '2–8 of 12 tracks'
    @view.select_track(100)
    assert_match(/›\s+12 Song 12/, render)
    wide = render(120, 40)
    assert_includes wide, 'ALBUM'
    assert_includes wide, 'Song 1 '
    assert_match(/›\s+12 Song 12/, wide)
    assert_equal 0, @view.offset
    assert_match(/›\s+12 Song 12/, render(30, 10))
    @view.select_track(8)
    assert_includes render(30, 10), '9–11 / 12'
    @playback.update(queue_event(2))
    assert_match(/›\s+2 Song 2/, render)
    @playback.update({ type: 'queue_changed', upcoming: nil })
    assert_includes render, 'Your queue is empty'
    assert_equal 0, @view.offset
    assert_equal 0, @view.selected_index
  end

  def test_help_logo_is_centered_above_the_shortcuts
    @view.help = true
    [80, 47].each do |width|
      lines = render(width, 19).lines(chomp: true)
      left = (width - PlayerView::HELP_LOGO_WIDTH) / 2
      PlayerView::HELP_LOGO.each_with_index do |line, i|
        assert_equal ' ' * left + line, lines[i].rstrip
      end
      assert_includes lines[6], 'Keyboard shortcuts'
      assert_includes lines[8], 'Play / pause'
      assert_includes lines.last, 'Close / quit'
    end
  end

  def test_help_uses_a_compact_heading_when_the_logo_does_not_fit
    @view.help = true
    [[30, 24], [80, 18]].each do |width, height|
      screen = render(width, height)
      assert_includes screen, 'Espotifai'
      refute_includes screen, '______'
      assert_includes screen, 'Play / pause'
      assert_includes screen, 'Close / quit'
    end
  end

  def test_compact_layout_and_help
    @playback.update(snapshot.merge(item: item('歌' * 40)))
    @playback.update(queue_event(12))
    screen = render(30, 10)
    assert_includes screen, '歌'
    assert_includes screen, '…'
    assert_includes screen, '3:10'
    assert_includes screen, 'q Quit'
    @view.help = true
    assert_includes render(30, 10), 'h/l or ←/→'
    assert_includes render(30, 10), 'Volume ±5%'
    assert_includes render(30, 10), 'Play selection'
    assert_includes render(27, 8), 'Resize'
  end

  def test_empty_and_disconnected_states
    assert_includes render, 'Connecting'
    @playback.update(snapshot.merge(item: nil, status: 'idle'))
    assert_includes render, 'Select Espotifai'
    @playback.update({ type: 'disconnected' })
    assert_includes render, 'Connection lost'
    refute_includes render, 'Space Play'
  end
end
