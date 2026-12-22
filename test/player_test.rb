# frozen_string_literal: true

require 'minitest/autorun'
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

  def load_queue
    upcoming = (1..12).map { |i| { item: item("Song #{i}") } }
    @playback.update({ type: 'queue_changed', upcoming: })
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
    client.expect(:seek, nil, [93_000])
    client.expect(:play, nil)
    client.expect(:stop, nil)

    with_test_terminal do
      inject_keys(:up, 'm', :right, '?', 'n', :esc, ' ', 'q')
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

  def test_queue_scroll_and_resize
    @playback.update(snapshot.merge(status: 'paused'))
    load_queue
    screen = render
    assert_includes screen, 'PAUSED'
    assert_includes screen, '1:23'
    assert_includes screen, '3:10'
    assert_includes screen, '1–7 of 12 tracks'
    assert_includes screen, 'Space Play'
    refute_includes screen, 'Song 12'
    @view.scroll(100)
    assert_includes render, 'Song 12'
    wide = render(120, 40)
    assert_includes wide, 'ALBUM'
    assert_includes wide, 'Song 1 '
    assert_equal 0, @view.offset
    @playback.update({ type: 'queue_changed', upcoming: nil })
    assert_includes render, 'Your queue is empty'
  end

  def test_compact_layout_and_help
    @playback.update(snapshot.merge(item: item('歌' * 40)))
    load_queue
    screen = render(30, 10)
    assert_includes screen, '歌'
    assert_includes screen, '…'
    assert_includes screen, '3:10'
    assert_includes screen, 'q Quit'
    @view.help = true
    assert_includes render(30, 10), 'Volume ±5%'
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
