# frozen_string_literal: true

require 'ratatui_ruby'
require_relative 'theme'
require_relative 'record'

class PlayerView
  include Theme

  HELP_LOGO = <<~'ASCII'.lines(chomp: true).freeze
        ______                 __  _ ____      _
       / ____/________  ____  / /_(_) __/___ _(_)
      / __/ / ___/ __ \/ __ \/ __/ / /_/ __ `/ /
     / /___(__  ) /_/ / /_/ / /_/ / __/ /_/ / /
    /_____/____/ .___/\____/\__/_/_/  \__,_/_/
              /_/
  ASCII
  HELP_LOGO_WIDTH = HELP_LOGO.map(&:size).max

  HELP = [
    ['Space', 'Play / pause'], ['p / n', 'Previous / next track'],
    ['h/l or ←/→', 'Seek 10 seconds'], ['↑/↓ or +/-', 'Volume ±5%'],
    ['m', 'Mute / restore volume'], ['j / k', 'Queue down / up'],
    ['Home / End', 'First / last'], ['Enter', 'Play selection'],
    ['/', 'Search queue'], ['L', 'Toggle logs'], ['Esc / q', 'Close / quit']
  ].freeze

  attr_accessor :help, :notice, :search, :logs
  attr_reader :selected_index, :offset

  def initialize(tui, playback)
    @tui = tui
    @playback = playback
    @selected_index = @offset = 0
  end

  def select_track(index)
    @selected_index = index.clamp(0, [@playback.queue.size - 1, 0].max)
  end

  def draw(frame)
    @frame = frame
    @height = frame.area.height
    @margin = frame.area.width >= 60 ? 2 : 1
    @width = frame.area.width - 2 * @margin
    frame.render_widget(@tui.block(borders: [], style: @tui.style(bg: BACKGROUND)), frame.area)
    if @width < 28 || @height < 10
      frame.render_widget(@tui.paragraph(text: 'Resize to 30×10 • Ctrl+C quit'), frame.area)
      return
    end
    return draw_help if @help
    return draw_logs if @logs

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

  def row(y, *spans, x: 0, width: @width, align: :left, bg: nil)
    area = @tui.rect(x: @margin + x, y:, width:, height: 1)
    text = @tui.line(spans:, alignment: align)
    @frame.render_widget(@tui.paragraph(text:, style: @tui.style(bg:)), area)
  end

  def fit(text, width, from_end: false)
    text = text.to_s.gsub(/[[:cntrl:]]/, ' ')
    return text if @tui.text_width(text) <= width

    used = 0
    clusters = from_end ? text.grapheme_clusters.reverse_each : text.each_grapheme_cluster
    visible = clusters.take_while { |c| (used += @tui.text_width(c)) < width }
    from_end ? '…' + visible.reverse.join : visible.join + '…'
  end

  def draw_header(y)
    title = [span('▂▅▇▃ ', ACCENT), span('Espotifai', TEXT, bold: true)]
    title << span('   L', ACCENT, bold: true) << span(' Logs', MUTED) if @width >= 54
    row(y, *title)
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
    # Keep the highlight visible as the queue and terminal change size.
    select_track(@selected_index)
    last_page = [tracks.size - available, 0].max
    @offset = @offset.clamp(@selected_index - available + 1, [@selected_index, last_page].min)
    visible = tracks.slice(@offset, available)
    count = "#{tracks.size} #{tracks.size == 1 ? 'track' : 'tracks'}"
    count = "#{@offset + 1}–#{@offset + visible.size} of #{count}" if tracks.size > available
    count = "#{@offset + 1}–#{@offset + visible.size} / #{tracks.size}" if count.size + 14 > @width
    hint = !@search && @width >= 44 ? '/ Search  ' : ''
    rule = '─' * [@width - 11 - count.size - hint.size, 0].max
    row(y, span('Up next  ', TEXT, bold: true), span(hint, ACCENT), span(rule, BORDER),
        span("  #{count}", MUTED))
    if tracks.empty?
      row(first, span('Your queue is empty', MUTED), align: :center)
      return
    end

    queue_row(first - 1, '#', 'TITLE', 'ARTIST', 'ALBUM', 'TIME', title_color: MUTED) if headings
    visible.each_with_index do |track, i|
      duration = track.duration.positive? ? time(track.duration) : '—'
      index = @offset + i
      queue_row(first + i, (index + 1).to_s, track.title, track.artists, track.album, duration,
                selected: index == @selected_index)
    end
  end

  def column(text, width, color, pattern: nil)
    value = fit(text, width - 2)
    padding = ' ' * (width - @tui.text_width(value))
    return [span(value + padding, color)] unless pattern && pattern.match?(value)

    before, match, after = value.partition(pattern)
    [span(before, color), span(match, AMBER, bold: true), span(after + padding, color)]
  end

  def queue_row(y, number, title, artist, album, duration, title_color: TEXT, selected: false)
    album_width = @width >= 96 ? @width / 4 : 0
    artist_width = @width >= 44 ? ((@width - album_width) * 0.36).round : 0
    title_width = @width - artist_width - album_width - 12
    marker = selected ? '›' : ' '
    fields = [span(marker + number.rjust(3) + ' ', selected ? ACCENT : MUTED, bold: selected)]
    pattern = @search&.pattern unless number == '#'
    fields.concat(column(title, title_width, selected ? ACCENT : title_color, pattern:))
    fields.concat(column(artist, artist_width, MUTED, pattern:)) if artist_width.positive?
    fields.concat(column(album, album_width, MUTED)) if album_width.positive?
    fields << span(duration.rjust(7), MUTED)
    row(y, *fields, bg: selected ? SURFACE : nil)
  end

  def draw_footer
    if @notice && !@search&.editing?
      row(@height - 1, span(fit(@notice, @width), AMBER), align: :center)
      return
    end
    return draw_search if @search

    action = @playback.playing? ? 'Pause' : 'Play'
    keys = [['Space', action]]
    keys.concat([['j/k', 'Move'], ['Enter', 'Play']]) unless @playback.queue.empty?
    keys.concat([['p/n', 'Skip'], ['←→', 'Seek'], ['↑↓', 'Vol'], ['?', 'Help'], ['q', 'Quit']])
    while keys.size > 2 && keys.sum { |k, v| k.size + v.size + 3 } - 2 > @width
      keys.delete_at(-3)
    end
    keys = keys.last(2) if @playback.status == 'disconnected'
    spans = keys.flat_map.with_index do |(key, name), i|
      [span(i.zero? ? key : "  #{key}", ACCENT, bold: true), span(" #{name}")]
    end
    row(@height - 1, *spans, align: :center)
  end

  def draw_search
    query = @search.query
    matches = @search.matches
    index = matches.index(@selected_index)
    count = if query.empty?
              ''
            elsif matches.empty?
              'No matches'
            elsif index
              "#{index + 1}/#{matches.size}"
            else
              "#{matches.size} found"
            end
    hint = search_hint(@width - count.size)
    width = @width - count.size - hint.size - 5
    # Keep the newest characters and the cursor visible on narrow terminals.
    text = fit(query, width, from_end: true)
    prompt = query.empty? ? span(fit(' Search title or artist', width), MUTED) : span(text)
    y = @height - 1
    row(y, span('/', ACCENT, bold: true), prompt)
    row(y, span(count, matches.empty? ? AMBER : ACCENT), span("  #{hint}", MUTED), align: :right)
    @frame.set_cursor_position(@margin + 1 + @tui.text_width(text), y) if @search.editing?
  end

  def search_hint(width)
    # Leave room for the query and cursor alongside the shortcuts.
    if @search.matches.empty?
      hint = @search.editing? ? 'Esc Cancel' : '/ Search  Esc Clear'
      compact = 'Esc'
    elsif @search.editing?
      hint, compact = 'Enter Confirm  Esc Cancel', 'Enter Esc'
    else
      hint, compact = 'n/N Next/prev  Enter Play  Esc Clear', 'n/N Esc'
    end
    width >= hint.size + 20 ? hint : compact
  end

  def draw_logs
    rows = @logs.visible_rows(@width, @height - 4)
    row(0, span('Soloist logs', TEXT, bold: true), span(@width >= 44 ? '  soloist.log' : '', MUTED))
    status = @logs.live? ? span('● LIVE', ACCENT, bold: true) : span('Ⅱ HISTORY', AMBER, bold: true)
    row(0, status, align: :right)
    row(1, span('─' * @width, BORDER))
    if rows.empty?
      row(@height / 2, span('Waiting for logs…', MUTED), align: :center)
    else
      rows.each_with_index do |line, i|
        color = line.match?(/\b(error|warn|warning|failed|cannot)\b/i) ? AMBER : TEXT
        row(i + 2, span(line, color))
      end
    end
    row(@height - 2, span('─' * @width, BORDER))
    hint = @width >= 52 ? 'j/k Scroll   Home Oldest   End Live   L/Esc Close' : 'j/k Scroll  End Live  L Back'
    row(@height - 1, span(hint, CYAN), align: :center)
  end

  def draw_help
    keys = @height < HELP.size ? HELP.take(8) + [['/  L', 'Search / logs'], HELP.last] : HELP
    gap = [@height - keys.size, 2].min
    space = @height - keys.size - gap
    logo_height = 0
    if @width >= HELP_LOGO_WIDTH && space >= HELP_LOGO.size
      logo_height = [HELP_LOGO.size + 1, space].min
    end
    y = (space - logo_height) / 2
    if logo_height.positive?
      left = (@width - HELP_LOGO_WIDTH) / 2
      HELP_LOGO.each_with_index do |line, i|
        row(y + i, span(line, ACCENT, bold: true), x: left, width: HELP_LOGO_WIDTH)
      end
      y += logo_height
      rule = span('─' * 11, BORDER)
      row(y, rule, span('  Keyboard shortcuts  ', TEXT, bold: true), rule, align: :center)
    elsif gap.positive?
      label = @width >= 30 ? ' · Keyboard shortcuts' : ' · Shortcuts'
      row(y, span('Espotifai', ACCENT, bold: true), span(label), align: :center)
    end
    x = [(@width - 44) / 2, 0].max
    keys.each_with_index do |(key, name), index|
      key, name = 'n / N', 'Next / previous match' if @search && key == 'p / n'
      row(y + index + gap, span(key, CYAN), x:, width: @width - 2 * x)
      row(y + index + gap, span(name), x:, width: @width - 2 * x, align: :right)
    end
  end
end
