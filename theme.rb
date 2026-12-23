# frozen_string_literal: true

module Theme
  ACCENT     = '#69EDAC'
  BACKGROUND = '#0F1318'
  SURFACE    = '#192129'
  TEXT       = '#F1F6F7'
  MUTED      = '#9AAEBB'
  BORDER     = '#394753'
  CYAN       = '#8BD6EA'
  AMBER      = '#FFCA7A'

  LOGO = <<~'ASCII'.lines(chomp: true).freeze
        ______                 __  _ ____      _
       / ____/________  ____  / /_(_) __/___ _(_)
      / __/ / ___/ __ \/ __ \/ __/ / /_/ __ `/ /
     / /___(__  ) /_/ / /_/ / /_/ / __/ /_/ / /
    /_____/____/ .___/\____/\__/_/_/  \__,_/_/
              /_/
  ASCII
  LOGO_WIDTH = LOGO.map(&:size).max

  private

  def logo_height(width, available)
    return 0 if width < LOGO_WIDTH || available < LOGO.size

    [LOGO.size + 1, available].min
  end

  def draw_logo(frame, y)
    x = (frame.area.width - LOGO_WIDTH) / 2
    area = @tui.rect(x:, y:, width: LOGO_WIDTH, height: LOGO.size)
    style = @tui.style(fg: ACCENT, modifiers: [:bold])
    frame.render_widget(@tui.paragraph(text: LOGO.join("\n"), style:), area)
  end
end
