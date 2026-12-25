require 'date'
require 'json'
require 'open-uri'
require 'yaml'

SOURCE_REVISION = 'b45a68f2f71fb86b0e374d3084f4b8b4e93164fb'
SOURCE_BASE_URL = "https://raw.githubusercontent.com/at8eqeq3/metro/#{SOURCE_REVISION}"
OUTPUT_PATH = File.expand_path('../data/metro-history.geojson', __dir__)
BKL_PATH = File.expand_path('../data/metro-bkl.yaml', __dir__)
SOURCE_FILES = %w[lines.yaml stations2.yaml sections2.yaml].freeze
END_YEAR = 2023

def read_source(file_name, source_directory)
  return File.read(File.join(source_directory, file_name)) if source_directory

  URI.open("#{SOURCE_BASE_URL}/#{file_name}", &:read)
end

def year_from(value, fallback = nil)
  return fallback unless value

  value.respond_to?(:year) ? value.year : Date.parse(value.to_s).year
end

source_directory = ARGV[0]
sources = SOURCE_FILES.to_h do |file_name|
  [file_name, YAML.safe_load(read_source(file_name, source_directory), permitted_classes: [Date], aliases: true)]
end

lines = sources.fetch('lines.yaml')
stations = sources.fetch('stations2.yaml')
sections = sources.fetch('sections2.yaml')
bkl = YAML.safe_load(File.read(BKL_PATH), permitted_classes: [Date], aliases: true)

features = sections.map do |section|
  coordinates = section.fetch('coords').split(',').map(&:to_f).each_slice(2).map do |latitude, longitude|
    [longitude, latitude]
  end
  line_id = section.fetch('line')

  {
    type: 'Feature',
    geometry: { type: 'LineString', coordinates: coordinates },
    properties: {
      kind: 'section',
      line: line_id,
      color: "##{lines.fetch(line_id).fetch('color')}",
      since: year_from(section['since'], 1935),
      to: year_from(section['to'])
    }
  }
end

stations.each do |station|
  memberships = station.fetch('lines', []).map do |membership|
    line_id = membership.fetch('name')
    line = lines[line_id]

    next unless line

    {
      line: line_id,
      color: "##{line.fetch('color')}",
      since: year_from(membership['since'], year_from(station.dig('dates', 0, 'since'), 1935)),
      to: year_from(membership['to'])
    }
  end.compact
  periods = station.fetch('dates', [{}]).map do |period|
    {
      since: year_from(period['since'], 1935),
      to: year_from(period['to'])
    }
  end

  features << {
    type: 'Feature',
    geometry: {
      type: 'Point',
      coordinates: [station.dig('coords', 'lon'), station.dig('coords', 'lat')]
    },
    properties: {
      kind: 'station',
      name: station.fetch('name'),
      since: periods.map { |period| period.fetch(:since) }.min,
      periods: periods,
      lines: memberships
    }
  }
end

bkl_line_id = bkl.fetch('line')
bkl_color = "##{bkl.fetch('color')}"

features.reject! do |feature|
  properties = feature.fetch(:properties)

  properties[:line] == bkl_line_id ||
    properties.fetch(:lines, []).any? { |membership| membership[:line] == bkl_line_id }
end

bkl_stations = bkl.fetch('stations')
bkl_station_lookup = bkl_stations.to_h { |station| [station.fetch('name'), station] }

bkl.fetch('sections').each do |section|
  coordinates = section.fetch('stations').map do |station_name|
    bkl_station_lookup.fetch(station_name).fetch('coords')
  end

  features << {
    type: 'Feature',
    geometry: { type: 'LineString', coordinates: coordinates },
    properties: {
      kind: 'section',
      line: bkl_line_id,
      color: bkl_color,
      since: year_from(section.fetch('since')),
      to: year_from(section['to'])
    }
  }
end

bkl_stations.each do |station|
  since = year_from(station.fetch('since'))

  features << {
    type: 'Feature',
    geometry: { type: 'Point', coordinates: station.fetch('coords') },
    properties: {
      kind: 'station',
      name: station.fetch('name'),
      since: since,
      periods: [{ since: since, to: nil }],
      lines: [{ line: bkl_line_id, color: bkl_color, since: since, to: nil }]
    }
  }
end

features.select! { |feature| feature.dig(:properties, :since) <= END_YEAR }

collection = {
  type: 'FeatureCollection',
  metadata: {
    title: "История Московского метрополитена до #{END_YEAR} года",
    source: 'https://github.com/at8eqeq3/metro',
    source_revision: SOURCE_REVISION,
    original_source: 'Wikipedia',
    supplements: [
      {
        line: bkl_line_id,
        coordinates: 'Wikidata',
        opening_dates: 'Moscow Metro'
      }
    ],
    end_year: END_YEAR,
    generated_at: Date.today.to_s
  },
  features: features
}

File.write(OUTPUT_PATH, JSON.generate(collection))
puts "Created #{OUTPUT_PATH}: #{features.length} features"
