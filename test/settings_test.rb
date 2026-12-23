# frozen_string_literal: true

require 'minitest/autorun'
require 'tmpdir'
require_relative '../main'
require 'ratatui_ruby/test_helper'

class SettingsTest < Minitest::Test
  include RatatuiRuby::TestHelper

  def setup
    @tui = RatatuiRuby::TUI.new
    @previous = ENV.delete('SOLOIST_API_KEY')
    @dir = Dir.mktmpdir
    @binary = File.join(@dir, 'soloist')
    @log = File.join(@dir, 'test.log')
    @credential = File.join(@dir, 'credentials', 'api_key')
    port = TCPServer.open('127.0.0.1', 0) { |server| server.addr[1] }
    @soloist = Espotifai.new('127.0.0.1', port, binary: @binary, data_dir: @dir, log_path: @log)
    @app = Application.new(@tui, @soloist)
    File.write(@binary, <<~'SCRIPT')
      #!/usr/bin/env ruby
      require 'socket'
      $stdout.sync = true
      Dir.chdir(__dir__)
      abort 'unexpected command line' if ARGV.any? { |a| a.include?('test-key') || a == '--api-key' }
      if ARGV.first == '--version'
        puts "soloist 2.0 build #{File.exist?('old') ? 1600000000 : Time.now.to_i}"
        exit
      end
      if ARGV.first == 'setup-api-key'
        abort if ENV.key?('SOLOIST_API_KEY')
        key = STDIN.read.chomp
        warn key # Setup diagnostics must never reach the log or terminal.
        abort 'Invalid API key' if key == 'bad-test-key'
        Dir.mkdir('credentials') unless Dir.exist?('credentials')
        File.write('credentials/api_key', key)
        exit
      end
      exit 10 if File.exist?('expired')
      abort 'Audio device missing' if File.exist?('broken')
      key = ENV['SOLOIST_API_KEY'] || File.read('credentials/api_key')
      abort "API key revoked: #{key}" if key == 'revoked-test-key'
      puts "API key: #{key}"
      puts "ready #{key}" if File.exist?('echo')
      server = TCPServer.new('127.0.0.1', ARGV.last.split(':').last.to_i)
      loop { server.accept.close }
    SCRIPT
    File.chmod(0o700, @binary)
  end

  def teardown
    @soloist.stop
    ENV['SOLOIST_API_KEY'] = @previous
    FileUtils.remove_entry(@dir)
  end

  def flag(name)
    File.write(File.join(@dir, name), '')
  end

  def test_settings_and_setup_center_the_logo_above_the_key_prompt
    KeyPrompt::TITLES.each do |reason, title|
      with_test_terminal(80, 24) do
        inject_keys(:esc)
        KeyPrompt.new(@tui).read(reason)
        rows = RatatuiRuby.get_buffer_content.lines.map(&:rstrip)
        first = rows.index { |row| !row.empty? }
        left = ' ' * ((80 - Theme::LOGO_WIDTH) / 2)
        assert_equal Theme::LOGO.map { |line| left + line }, rows.slice(first, Theme::LOGO.size)
        assert_equal title, rows[first + Theme::LOGO.size + 1].strip
        assert_includes rows.map(&:strip), 'Enter Save    Esc Cancel'
      end
    end
  end

  def test_prompt_is_masked_rejects_blank_input_and_accepts_paste
    with_test_terminal(30, 10) do
      inject_keys(:enter)
      inject_event(RatatuiRuby::Event::Paste.new(content: "  test-key\n"))
      inject_keys('q', :backspace, :enter)
      assert_equal 'test-key', KeyPrompt.new(@tui).read(:missing)
      assert_includes RatatuiRuby.get_buffer_content, '▂▅▇▃ Espotifai'
      assert_includes RatatuiRuby.get_buffer_content, '••••••••'
      refute_includes RatatuiRuby.get_buffer_content, 'test-key'
    end
  end

  def test_first_launch_cancel_never_starts_or_stores_a_key
    ENV['SOLOIST_API_KEY'] = '  '
    with_test_terminal do
      inject_keys(:esc)
      @app.run
      assert_includes RatatuiRuby.get_buffer_content, 'Set up Soloist'
    end
    refute File.exist?(@credential)
    refute File.exist?(@log)
  end

  def test_setup_uses_stdin_private_permissions_and_redacts_output
    ENV['SOLOIST_API_KEY'] = 'revoked-test-key'
    assert @soloist.configured?
    flag('echo')
    @soloist.setup('new-test-key')
    assert_equal 'revoked-test-key', ENV['SOLOIST_API_KEY']
    assert_equal 'new-test-key', File.read(@credential)
    assert_equal 0o600, File.stat(@credential).mode & 0o777
    @soloist.start
    @soloist.stop
    assert_equal 0o600, File.stat(@log).mode & 0o777
    assert_includes File.read(@log), 'ready [redacted]'
    refute_includes File.read(@log), 'test-key'
    ENV.delete('SOLOIST_API_KEY')
    assert @soloist.configured?
  end

  def test_stored_key_skips_prompt_and_settings_restart_with_replacement
    @soloist.setup('original-test-key')
    @soloist.stop
    clients = Array.new(2) do
      client = Minitest::Mock.new
      client.expect(:get_state, nil)
      client.expect(:queue, nil)
      client.expect(:read, nil) { sleep }
      client.expect(:stop, nil)
      client.expect(:close, nil)
      client
    end
    calls = clients.dup
    SoloistClient.stub(:new, ->(_url) { calls.shift }) do
      with_test_terminal(timeout: 5) do
        inject_keys(',', 'x', :esc, ',', *'fresh-test-key'.chars, :enter, 'q')
        @app.run
        assert_includes RatatuiRuby.get_buffer_content, ', Settings'
        refute_includes RatatuiRuby.get_buffer_content, 'test-key'
      end
    end
    clients.each { |client| assert_mock client }
    assert_equal 'fresh-test-key', File.read(@credential)
  end

  def test_rejected_export_and_bad_replacement_prompt_again
    ENV['SOLOIST_API_KEY'] = 'revoked-test-key'
    with_test_terminal do
      inject_keys(*'bad-test-key'.chars, :enter, :esc)
      @app.run
      assert_includes RatatuiRuby.get_buffer_content, 'API key rejected'
      refute_includes RatatuiRuby.get_buffer_content, 'test-key'
    end
    refute_includes File.read(@log), 'test-key'
    refute File.exist?(@credential)
  end

  def test_explicit_key_errors_during_playback_open_the_prompt_without_echoing_the_error
    ENV['SOLOIST_API_KEY'] = 'test-key'
    client = Minitest::Mock.new
    client.expect(:get_state, nil)
    client.expect(:queue, nil)
    client.expect(:read, { type: 'error', code: 'invalid_api_key', message: 'test-key' })
    client.expect(:close, nil)
    SoloistClient.stub(:new, ->(_url) { client }) do
      with_test_terminal do
        inject_keys(:esc)
        @app.run
        assert_includes RatatuiRuby.get_buffer_content, 'API key rejected'
        refute_includes RatatuiRuby.get_buffer_content, 'test-key'
      end
    end
    assert_mock client
    refute Espotifai.key_error?('not logged in')
    refute Espotifai.key_error?('session expired')
    refute Espotifai.key_error?('no active device')
  end

  def test_reuses_a_running_soloist_without_a_local_installation_or_key
    File.delete(@binary)
    File.write(@log, 'existing log')
    socket = Minitest::Mock.new
    expect_command(socket, 'get_state')
    state = { type: 'playback_state', status: 'paused', item: { uri: 'spotify:track:existing' } }
    socket.expect(:read, Protocol::WebSocket::TextMessage.generate(state))
    expect_command(socket, 'get_queue')
    socket.expect(:read, nil) { sleep }
    socket.expect(:close, nil)

    TCPServer.open(@soloist.host, @soloist.port) do |server|
      Async::WebSocket::Client.stub(:connect, socket) do
        with_test_terminal do
          inject_keys('q')
          @app.run
          screen = RatatuiRuby.get_buffer_content
          assert_includes screen, 'PAUSED'
          assert_includes screen, 'spotify:track:existing'
          assert_includes screen.lines.last, 'Space Play'
        end
      end
      refute server.closed?
    end
    assert_mock socket
    assert_equal 'existing log', File.read(@log)
    refute File.exist?(@credential)
  end

  def test_attached_settings_save_locally_without_stopping_or_sending_a_key_to_the_session
    socket = Minitest::Mock.new
    expect_command(socket, 'get_state')
    socket.expect(:read, Protocol::WebSocket::TextMessage.generate({ type: 'auth_state', logged_in: false }))
    expect_command(socket, 'get_queue')
    socket.expect(:read, nil) { sleep }
    socket.expect(:close, nil)
    TCPServer.open(@soloist.host, @soloist.port) do
      Async::WebSocket::Client.stub(:connect, socket) do
        with_test_terminal do
          inject_keys(',', *'new-test-key'.chars, :enter, 'q')
          @app.run
          assert_includes RatatuiRuby.get_buffer_content, 'Key saved locally'
          refute_includes RatatuiRuby.get_buffer_content, 'new-test-key'
        end
      end
    end
    assert_equal 'new-test-key', File.read(@credential)
    assert_mock socket
  end

  def test_unrelated_websocket_is_rejected_without_playback_commands
    socket = Minitest::Mock.new
    expect_command(socket, 'get_state')
    socket.expect(:read, Protocol::WebSocket::TextMessage.generate({ type: 'hello' }))
    socket.expect(:read, nil)
    socket.expect(:close, nil)
    TCPServer.open(@soloist.host, @soloist.port) do
      Async::WebSocket::Client.stub(:connect, socket) do
        assert_raises(Espotifai::StartupError) { @app.run }
      end
    end
    assert_mock socket
  end

  def expect_command(socket, command)
    socket.expect(:write, nil) { |msg| msg.to_h[:command] == command }
    socket.expect(:flush, nil)
  end

  def test_unresponsive_listener_is_left_alone
    TCPServer.open(@soloist.host, @soloist.port) do |server|
      error = assert_raises(Espotifai::StartupError) { @app.run }
      assert_includes error.message, 'in use'
      refute server.closed?
      refute File.exist?(@log)
    end
  end

  def test_expired_build_and_general_failures_do_not_request_credentials
    flag('old')
    assert_equal Espotifai::EXPIRED, assert_raises(Espotifai::StartupError) { @app.run }.message
    File.delete(File.join(@dir, 'old'))
    ENV['SOLOIST_API_KEY'] = 'test-key'
    flag('expired')
    assert_equal Espotifai::EXPIRED, assert_raises(Espotifai::StartupError) { @app.run }.message
    File.delete(File.join(@dir, 'expired'))
    flag('broken')
    assert_match(/exited during startup/, assert_raises(Espotifai::StartupError) { @app.run }.message)
  end
end
