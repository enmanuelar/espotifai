require_relative 'Espotifai'
require_relative 'SoloistClient'
require_relative 'theme'
require 'ratatui_ruby'

HOST = '127.0.0.1'.freeze
PORT = 9090

URL = "ws://#{HOST}:#{PORT}"

espotifai = Espotifai.new(HOST, PORT)
pid = espotifai.start

puts "Initialized soloist with PID #{pid}"

Async do |task|
  client = SoloistClient.new('http://127.0.0.1:9090')

  state = {
    track: 'Unknown',
    status: 'Connecting...',
    artist: '',
    volume: 0,
    queue: []
  }

  # WebSocket event listener
  listener = task.async do
    while event = client.read
      case event[:type]
      when 'playback_state', 'track_changed'
        state[:track] = event.dig(
          :item, :decorations, :identity, :name
        ) || 'Unknown'

        creators = event.dig(:item, :decorations, :creators) || []

        artists = creators.filter_map do |creator|
          creator.dig(:entity, :decorations, :identity, :name)
        end
        state[:artists] = artists.join(', ')
        state[:album] = event.dig(:item, :decorations, :parent, :entity, :decorations, :identity, :name) || 'Unknown'
        state[:status] = event[:status] if event[:status]
        state[:volume] = event[:volume]
      when 'playback_changed'
        state[:status] = event[:status]
      when 'volume_changed'
        state[:volume] = event[:volume]
      when 'queue_changed'
        state[:queue] = event[:upcoming].map do |entry|
          decorations = entry.dig(:item, :decorations) || {}
          artists = (decorations[:creators] || []).filter_map do |creator|
            creator.dig(:entity, :decorations, :identity, :name)
          end
          {
            uri: entry.dig(:item, :uri),
            title: decorations.dig(:identity, :name),
            artists: artists.join(', '),
            duration: decorations.dig(:playback, :duration_ms)
          }
        end
      end
    end
  end

  # TUI event loop
  RatatuiRuby.run do |tui|
    loop do
      tui.draw do |frame|
        # Split the screen
        top, bottom = tui.layout_split(
          frame.area,
          direction: :vertical,
          constraints: [
            tui.constraint_percentage(90),
            tui.constraint_percentage(10)
          ]
        )

        left_panel, right_panel = tui.layout_split(
          top,
          direction: :horizontal,
          constraints: [
            tui.constraint_percentage(50),
            tui.constraint_percentage(50)
          ]
        )

        block = tui.block(
          title: 'Now Playing',
          borders: [:all],
          border_type: :rounded,
          padding: 1
        )

        now_playing_section, = tui.layout_split(
          left_panel,
          direction: :vertical,
          constraints: [
            tui.constraint_percentage(50),
            tui.constraint_percentage(50)
          ]
        )

        queue_widget = tui.list(
          items: state[:queue].map do |track|
            "#{track[:title]} — #{track[:artists]}"
          end,
          block: tui.block(
            title: 'Up next',
            borders: [:all],
            border_type: :rounded
          )
        )

        frame.render_widget(block, now_playing_section)
        frame.render_widget(queue_widget, right_panel)

        inner_area = block.inner(now_playing_section)

        track_area, volume_area = tui.layout_split(
          inner_area,
          direction: :vertical,
          constraints: [
            tui.constraint_length(5),
            tui.constraint_length(1)
          ]
        )

        # Render top widget
        top_widget = tui.paragraph(
          text: [
            tui.text_line(
              spans: [
                tui.text_span(content: state[:status], style: tui.style(fg: Theme::ACCENT, modifiers: [:bold]))
              ]
            ),
            tui.text_line(
              spans: [
                tui.text_span(content: state[:track], style: tui.style(fg: Theme::TEXT, modifiers: [:bold]))
              ]
            ),
            tui.text_line(
              spans: [
                tui.text_span(content: state[:artists], style: tui.style(fg: Theme::MUTED))
              ]
            ),
            tui.text_line(
              spans: [
                tui.text_span(content: state[:album], style: tui.style(fg: Theme::MUTED))
              ]
            )
          ]
        )

        frame.render_widget(
          top_widget,
          track_area
        )

        frame.render_widget(tui.line_gauge(
                              ratio: state[:volume] / 100.0,
                              label: "Volume: #{state[:volume]}%",
                              style: tui.style(fg: :white, modifiers: [:bold]),
                              filled_style: tui.style(fg: Theme::ACCENT),
                              unfilled_style: tui.style(fg: Theme::MUTED),
                              filled_symbol: '█',
                              unfilled_symbol: '░'
                            ), volume_area)

        # Render the bottom widget
        text_line = tui.text_line(
          spans: [
            tui.text_span(content: 'space ', style: tui.style(fg: Theme::ACCENT, modifiers: [:bold])),
            tui.text_span(content: 'play/pause ', style: tui.style(fg: Theme::TEXT)),
            tui.text_span(content: 'p/n ', style: tui.style(fg: Theme::ACCENT, modifiers: [:bold])),
            tui.text_span(content: 'Prev/Next ', style: tui.style(fg: Theme::TEXT)),
            tui.text_span(content: 'q ', style: tui.style(fg: Theme::ACCENT, modifiers: [:bold])),
            tui.text_span(content: 'Quit ', style: tui.style(fg: Theme::TEXT))
          ],
          alignment: :center
        )

        frame.render_widget(
          tui.paragraph(
            text: text_line,
            block: tui.block(title: 'Controls', borders: [:all])
          ),
          bottom
        )
      end

      case tui.poll_event(timeout: 0.0)
      in { type: :key, code: ' ' } | { type: :key, code: 'space' }
        if state[:status] == 'playing'
          client.pause
        else
          client.play
        end
      in { type: :key, code: 's' }
        client.pause
      in { type: :key, code: 'n' }
        client.next_track
      in { type: :key, code: 'p' }
        client.previous_track
      in { type: :key, code: '+' } | { type: :key, code: 'up' }
        client.volume((state[:volume] + 5).clamp(0, 100))
      in { type: :key, code: '-' } | { type: :key, code: 'down' }
        client.volume((state[:volume] - 5).clamp(0, 100))
      in { type: :key, code: 'q' }
        client.stop
        break
      else
        nil
      end

      task.sleep(0.05)
    end
  end
ensure
  client.stop
  listener&.stop
  client&.close
end
