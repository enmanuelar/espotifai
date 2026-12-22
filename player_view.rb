# frozen_string_literal: true

require 'ratatui_ruby'
require_relative 'theme'
require_relative 'record'

class PlayerView
  include Theme

  HELP = [
    ['Space', 'Play / pause'], ['p / n', 'Previous / next track'],
    ['← / →', 'Seek 10 seconds'], ['↑/↓ or +/-', 'Volume ±5%'],
    ['m', 'Mute / restore volume'], ['j / k', 'Scroll queue'],
    ['Home / End', 'Top / bottom'], ['? / Esc', 'Close help'], ['q', 'Quit']
  ].freeze

  attr_accessor :help
  attr_reader :offset

  def initialize(tui, playback)
    @tui = tui
    @playback = playback
    @offset = @max_offset = 0
  end

  def scroll(offset)
    @offset = offset.clamp(0, @max_offset)
  end

  def draw(frame)
    @frame = frame
    @height = frame.area.height
    @margin = frame.area.width >= 60 ? 2 : 1
    @width = frame.area.width - 2 * @margin
    frame.render_widget(@tui.block(borders: [], style: @tui.style(bg: BACKGROUND)), frame.area)
    if @width < 28 || @height < 10
      frame.render_widget(@tui.paragraph(text: 'Resize to 30×10 • q quit'), frame.area)
      return
    end
    return draw_help if @help

    top = @height >= 28 ? 1 : 0
    draw_header(top)
    top += @height >= 18 ? 2 : 1
    max_height = ((@width - 34) / 2).clamp(7, 15)
    size = @height < 14 ? 4 : (@height * 0.38).round.clamp(6, max_height)
    draw_player(top, size)
    draw_queue(top + size + (@height >= 18 ? 1 : 0))
    draw_footer
  end

  private

  def span(text, color = TEXT, bold: false)
    @tui.span(content: text, style: @tui.style(fg: color, modifiers: bold ? [:bold] : []))
  end

  def row(y, *spans, x: 0, width: @width, align: :left)
    area = @tui.rect(x: @margin + x, y:, width:, height: 1)
    text = @tui.line(spans:, alignment: align)
    @frame.render_widget(@tui.paragraph(text:), area)
  end

  def fit(text, width)
    text = text.to_s.gsub(/[[:cntrl:]]/, ' ')
    return text if @tui.text_width(text) <= width

    used = 0
    text.each_grapheme_cluster.take_while { |c| (used += @tui.text_width(c)) < width }.join + '…'
  end

  def draw_header(y)
    row(y, span('▂▅▇▃ ', ACCENT), span('Espotifai', TEXT, bold: true))
    volume = @playback.volume
    meter = [span(@width < 44 ? 'Vol ' : 'Volume  ', MUTED)]
    if @width >= 50 && volume
      filled = (volume * 0.12).round
      meter << span('━' * filled, ACCENT) << span('━' * (12 - filled) + '  ', BORDER)
    end
    meter << span(volume ? "#{volume}%" : '—', volume == 0 ? AMBER : TEXT, bold: true)
    row(y, *meter, align: :right)
  end

  def draw_player(y, height)
    @frame.render_widget(@tui.block(borders: [], style: @tui.style(bg: SURFACE)),
                         @tui.rect(x: @margin, y:, width: @width, height:))
    track = @playback.track unless @playback.status == 'inactive'
    art_width = draw_cover(y, height, track&.album)
    pad = @width >= 60 ? 3 : 1
    area = { x: art_width + pad, width: @width - art_width - pad * 2 }
    inset = [(height - 7) / 2, 0].max
    draw_metadata(y + inset, height, track, **area)
    return unless track&.duration&.positive?

    draw_timeline(y + height - 1 - inset, track.duration, **area)
  end

  def draw_cover(y, height, album)
    art_width = 0
    if height >= 7 && @width - height * 2 >= 34
      art_width = height * 2
      key = [height, album]
      @cover = Record.new(@tui, *key).widget if @cover_key != key
      @cover_key = key
      @frame.render_widget(@cover, @tui.rect(x: @margin, y:, width: art_width, height:))
    end
    art_width
  end

  def draw_metadata(start, height, track, x:, width:)
    area = { x:, width: }
    label, color = case @playback.status
                   when 'playing' then ['▶  NOW PLAYING', ACCENT]
                   when 'paused' then ['Ⅱ  PAUSED', AMBER]
                   when 'disconnected' then ['●  DISCONNECTED', AMBER]
                   when 'inactive' then ['○  INACTIVE', MUTED]
                   else ["●  #{@playback.status.upcase}", CYAN]
                   end
    row(start, span(label, color, bold: true), **area)
    if @playback.status == 'disconnected'
      title, artist = 'Connection lost', 'Restart to reconnect'
    elsif @playback.status == 'connecting'
      title, artist = 'Connecting to Soloist…', ''
    elsif track
      title, artist = track.title, track.artists
    else
      title, artist = 'Open Spotify Devices', 'Select Espotifai to listen'
    end
    middle = start + (height >= 7 ? 2 : 1)
    row(middle, span(fit(title, width), TEXT, bold: true), **area)
    row(middle + 1, span(fit(artist, width), CYAN), **area)
    row(middle + 2, span(fit(track.album, width), MUTED), **area) if height >= 6 && track
  end

  def draw_timeline(y, duration, x:, width:)
    position = @playback.position
    elapsed = time(position)
    total = time(duration)
    length = width - elapsed.size - total.size - 5
    return if length.negative?

    filled = length * position / duration
    row(y,
        span("#{elapsed}  "), span('━' * filled + '●', ACCENT),
        span('─' * (length - filled), BORDER), span("  #{total}", MUTED), x:, width:)
  end

  def time(ms)
    format('%d:%02d', ms / 60_000, ms / 1000 % 60)
  end

  def draw_queue(y)
    return if @playback.status == 'disconnected'

    tracks = @playback.queue
    headings = @height >= 18
    first = y + (headings ? 3 : 1)
    available = @height - first - (@height >= 18 ? 2 : 1)
    @max_offset = [tracks.size - available, 0].max
    scroll(@offset)
    visible = tracks.drop(@offset).take(available)
    count = "#{tracks.size} #{tracks.size == 1 ? 'track' : 'tracks'}"
    count = "#{@offset + 1}–#{@offset + visible.size} of #{count}" if @max_offset.positive?
    count = "#{@offset + 1}–#{@offset + visible.size} / #{tracks.size}" if count.size + 14 > @width
    row(y, span('Up next  ', TEXT, bold: true), span('─' * [@width - 11 - count.size, 0].max, BORDER),
        span("  #{count}", MUTED))
    if tracks.empty?
      row(first, span('Your queue is empty', MUTED), align: :center)
      return
    end

    queue_row(first - 1, '#', 'TITLE', 'ARTIST', 'ALBUM', 'TIME', header: true) if headings
    visible.each_with_index do |track, i|
      duration = track.duration.positive? ? time(track.duration) : '—'
      queue_row(first + i, (@offset + i + 1).to_s, track.title, track.artists, track.album, duration)
    end
  end

  def column(text, width, color)
    value = fit(text, width - 2)
    span(value + ' ' * (width - @tui.text_width(value)), color)
  end

  def queue_row(y, number, title, artist, album, duration, header: false)
    album_width = @width >= 96 ? @width / 4 : 0
    artist_width = @width >= 44 ? ((@width - album_width) * 0.36).round : 0
    title_width = @width - artist_width - album_width - 12
    fields = [span(number.rjust(3) + '  ', MUTED)]
    fields << column(title, title_width, header ? MUTED : TEXT)
    fields << column(artist, artist_width, MUTED) if artist_width.positive?
    fields << column(album, album_width, MUTED) if album_width.positive?
    fields << span(duration.rjust(7), MUTED)
    row(y, *fields)
  end

  def draw_footer
    action = @playback.playing? ? 'Pause' : 'Play'
    keys = [['Space', action], ['p/n', 'Prev/next'], ['←/→', 'Seek'], ['↑/↓', 'Volume'],
            ['j/k', 'Queue'], ['?', 'Help'], ['q', 'Quit']]
    while keys.size > 2 && keys.sum { |k, v| k.size + v.size + 3 } - 2 > @width
      keys.delete_at(-3)
    end
    keys = keys.last(2) if @playback.status == 'disconnected'
    spans = keys.flat_map.with_index do |(key, name), i|
      [span(i.zero? ? key : "  #{key}", ACCENT, bold: true), span(" #{name}")]
    end
    row(@height - 1, *spans, align: :center)
  end

  def draw_help
    gap = @height >= 14 ? 2 : 1
    y = (@height - HELP.size - gap) / 2
    row(y, span('Keyboard shortcuts', ACCENT, bold: true), align: :center)
    HELP.each_with_index do |(key, name), index|
      x = [(@width - 44) / 2, 0].max
      row(y + index + gap, span(key, CYAN), x:, width: @width - 2 * x)
      row(y + index + gap, span(name), x:, width: @width - 2 * x, align: :right)
    end
  end
end
