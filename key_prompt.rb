# frozen_string_literal: true

require_relative 'theme'

class KeyPrompt
  include Theme

  TITLES = { missing: 'Set up Soloist', invalid: 'API key rejected', change: 'Change API key',
             attached: 'Change local API key' }.freeze

  def initialize(tui)
    @tui = tui
  end

  def read(reason)
    key = +''
    invalid = false
    loop do
      draw(reason, !key.empty?, invalid)
      event = @tui.poll_event(timeout: 0.0)
      while event.none?
        sleep 0.02
        event = @tui.poll_event(timeout: 0.0)
      end
      if event.paste?
        key << event.content.strip
      elsif event.key?
        return :quit if event.interrupt?
        case event.code
        when 'esc', 'escape' then return nil
        when 'enter'
          return key unless key.empty? || key.match?(/[[:space:][:cntrl:]]/)

          invalid = true
          key.clear
          next
        when 'backspace' then key.chop!
        else
          key.clear if event.ctrl? && event.code == 'u'
          key << event.char if event.text? && !event.ctrl? && !event.alt?
        end
      end
      invalid = false unless key.empty?
    end
  end

  private

  # Only a boolean crosses into the renderer, never the credential or its length.
  def draw(reason, filled, invalid)
    @tui.draw do |frame|
      area = frame.area
      frame.render_widget(@tui.block(borders: [], style: @tui.style(bg: BACKGROUND)), area)
      if area.width < 30 || area.height < 10
        frame.render_widget(@tui.paragraph(text: 'Resize to 30×10', alignment: :center), area)
        next
      end
      hint = case reason
             when :change then 'Saving restarts Soloist'
             when :attached then 'For next local start only'
             else 'Use your device API key'
             end
      rows = [
        [0, TITLES.fetch(reason), TEXT],
        [2, filled ? '••••••••' : 'Paste Soloist API key', CYAN],
        [3, invalid ? 'Enter one key, no spaces' : 'Input hidden · Ctrl+U clear', invalid ? AMBER : MUTED],
        [5, 'Soloist saves this on disk', MUTED],
        [6, hint, MUTED],
        [7, 'Enter Save    Esc Cancel', ACCENT]
      ]
      if %i[missing invalid].include?(reason) && area.width >= 44 && area.height >= 13
        rows << [9, 'developer.spotify.com/dashboard/soloist', CYAN]
      end
      space = area.height - (rows.last.first + 1)
      header = logo_height(area.width - 2, space)
      if header.positive?
        top = (space - header) / 2
        draw_logo(frame, top)
        top += header
      else
        top = (space - 1) / 2 + 1
        rows.unshift([-1, '▂▅▇▃ Espotifai', ACCENT])
      end
      rows.each do |offset, text, color|
        rect = @tui.rect(x: 0, y: top + offset, width: area.width, height: 1)
        frame.render_widget(@tui.paragraph(text:, alignment: :center, style: @tui.style(fg: color)), rect)
      end
    end
  end
end
