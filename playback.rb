# frozen_string_literal: true

class Playback
  Track = Data.define(:uri, :title, :artists, :album, :duration) do
    def self.from(item)
      return unless item

      info = item[:decorations] || {}
      title = info.dig(:identity, :name)
      return if title.to_s.empty? && item[:uri].to_s.empty?

      artists = Array(info[:creators]).filter_map do |creator|
        creator.dig(:entity, :decorations, :identity, :name)
      end
      new(
        uri: item[:uri],
        title: title.to_s.empty? ? item[:uri] : title,
        artists: artists.join(', '),
        album: info.dig(:parent, :entity, :decorations, :identity, :name),
        duration: [info.dig(:playback, :duration_ms).to_i, 0].max
      )
    end
  end

  attr_reader :track, :status, :volume, :queue

  def initialize
    @status = 'connecting'
    @queue = []
    @position = 0
    @speed = 1
  end

  def update(event, now: clock)
    @volume = event[:volume].clamp(0, 100) if event[:volume]
    case event[:type]
    when 'auth_state'
      @status = 'idle' if @status == 'connecting' && !event[:logged_in]
    when 'playback_state', 'track_changed'
      @track = Track.from(event[:item])
      @status = event[:status] || (@status == 'connecting' ? 'idle' : @status)
      @status = 'inactive' if event[:is_active] == false
      sync(event[:position] || {}, now)
    when 'playback_changed'
      return if @status == 'inactive' || !event[:status]

      @position = position(now)
      @updated = now
      @status = event[:status]
      @speed = 1 if playing? && @speed.zero?
    when 'position_sync'
      sync(event[:position], now) if event[:position]
    when 'queue_changed'
      @queue = Array(event[:upcoming]).filter_map { |entry| Track.from(entry[:item]) }
    when 'device_changed'
      @status = 'inactive' unless event[:is_active]
    when 'disconnected'
      @track = @volume = nil
      @queue = []
      @status = 'disconnected'
    end
  end

  def playing?
    @status == 'playing'
  end

  def position(now = clock)
    return 0 unless @track

    elapsed = playing? ? (now - @updated) * @speed : 0
    (@position + elapsed.to_i).clamp(0, @track.duration)
  end

  private

  # Soloist sends position snapshots. Use a monotonic clock between updates.
  def sync(position, now)
    @position = position[:position_ms].to_i
    @speed = position[:speed] || 1
    @updated = now
  end

  def clock
    Process.clock_gettime(Process::CLOCK_MONOTONIC, :millisecond)
  end
end
