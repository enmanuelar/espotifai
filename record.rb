# frozen_string_literal: true

# A square record sleeve drawn with two vertical pixels per terminal cell.
class Record
  PALETTES = [
    %w[#226066 #35B196 #69EDAC #CBF992],
    %w[#604096 #AC7BE4 #F09CCA #FFCF9E],
    %w[#27508F #427FC3 #71DCE2 #C2F7E2],
    %w[#AE445C #F47663 #FFAC6C #FEE8A3]
  ].freeze

  def initialize(tui, height, album)
    @tui = tui
    @size = height * 2
    @palette = PALETTES[album.to_s.bytes.sum % PALETTES.size]
  end

  def widget
    lines = Array.new(@size / 2) do |row|
      spans = Array.new(@size) do |x|
        style = @tui.style(fg: pixel(x, 2 * row), bg: pixel(x, 2 * row + 1))
        @tui.span(content: '▀', style:)
      end
      @tui.line(spans:)
    end
    @tui.paragraph(text: lines)
  end

  private

  def pixel(x, y)
    dx = (x + 0.5) / @size - 0.5
    dy = (y + 0.5) / @size - 0.5
    radius = Math.hypot(dx, dy)
    return @palette[((dx + dy + 1) * 2).floor] if radius > 0.44
    return '#0B1017' if radius < 0.04 || radius > 0.40
    return dy.negative? ? @palette[3] : @palette[2] if radius < 0.15

    # Catch the light on opposite sides of the grooves.
    shine = (dx + 0.55 * dy).abs < radius * 0.38
    groove = (radius * @size).round.even?
    return groove ? '#404A5B' : '#333F51' if shine

    groove ? '#202936' : '#101621'
  end
end
