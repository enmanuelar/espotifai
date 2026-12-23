# frozen_string_literal: true

require 'ratatui_ruby'

class LogViewer
  MAX_BYTES = 64 * 1024
  MAX_LINES = 200

  def initialize(path)
    @path = path
    @last = 0
    @next_refresh = 0
    @lines = []
  end

  def live?
    @top.nil?
  end

  def refresh(now: Process.clock_gettime(Process::CLOCK_MONOTONIC))
    return false unless live? && now >= @next_refresh

    @next_refresh = now + 0.5
    lines = read_tail
    return false if lines == @lines

    @lines = lines
    @rows = nil
    true
  end

  def scroll(key)
    case key
    when 'k', 'up' then @top = [(@top || @last) - 1, 0].max
    when 'j', 'down' then @top += 1 unless live?
    when 'home' then @top = 0
    when 'end' then @top = nil
    else return
    end
    @top = nil if @top && @top >= @last
    @next_refresh = 0 if live?
  end

  def visible_rows(width, height)
    if !@rows || @width != width
      @width = width
      @rows = @lines.flat_map { |line| wrap(line, width) }
    end
    @last = [@rows.size - height, 0].max
    @top = nil if @top && @top >= @last
    @rows.slice(@top || @last, height)
  end

  private

  def read_tail
    stat = File.stat(@path)
    version = [stat.ino, stat.size, stat.mtime]
    return @lines if @version == version

    offset = [stat.size - MAX_BYTES, 0].max
    text = File.binread(@path, MAX_BYTES, offset)
    @version = version
    return [] unless text

    text.force_encoding('UTF-8').scrub!
    # Soloist can keep writing at its old offset after the log is truncated.
    partial = offset.positive? && !text.start_with?("\0")
    text.delete!("\0")
    text.gsub!(/\e\[[0-9;]*m/, '')
    key = ENV['SOLOIST_API_KEY']
    text.gsub!(key, '[redacted]') unless key.to_s.empty?
    lines = text.lines(chomp: true)
    lines.shift if partial && lines.size > 1
    lines.last(MAX_LINES).map { |line| line.gsub(/[[:cntrl:]]/, ' ') }
  rescue SystemCallError, IOError
    @version = nil
    ['Cannot read soloist.log']
  end

  def wrap(line, width)
    return [line] if RatatuiRuby::Text.width(line) <= width

    rows = [+'']
    used = 0
    # Keep words together, splitting only tokens wider than the terminal.
    words = line.scan(/ +|[^ ]+/).flat_map do |word|
      RatatuiRuby::Text.width(word) > width ? word.grapheme_clusters : word
    end
    words.each do |word|
      size = RatatuiRuby::Text.width(word)
      if used + size > width
        rows << +''
        used = 0
        next if word.start_with?(' ')
      end
      rows.last << word
      used += size
    end
    rows
  end
end
