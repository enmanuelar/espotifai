# frozen_string_literal: true

# Match positions refer to the original queue, including duplicate tracks.
class QueueSearch
  attr_reader :query, :matches, :origin, :pattern

  def initialize(origin)
    @origin = origin
    @query = ''
    @matches = []
  end

  def editing?
    !@origin.nil?
  end

  def confirm
    @origin = nil unless @matches.empty?
  end

  def update(tracks, selected, query)
    @query = query
    @pattern = query.empty? ? nil : /#{Regexp.escape(query)}/i
    @matches = tracks.each_index.select do |index|
      track = tracks[index]
      @pattern && (@pattern.match?(track.title) || @pattern.match?(track.artists))
    end

    # Restart from the original row as the query changes, wrapping at the end.
    start = @origin || selected
    @matches.find { |index| index >= start } || @matches.first || start
  end

  def jump(selected, backwards: false)
    if backwards
      @matches.reverse_each.find { |index| index < selected } || @matches.last || selected
    else
      @matches.find { |index| index > selected } || @matches.first || selected
    end
  end
end
