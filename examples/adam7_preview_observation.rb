#!/usr/bin/env ruby
# frozen-string-literal: true

# Observes Adam7 pass snapshots for a fixed, deterministic PNG sample.
#
# Run from the repository root:
#   ruby examples/adam7_preview_observation.rb
#
# Add --write-dir DIR to also save every consistent snapshot as a PNG:
#   ruby examples/adam7_preview_observation.rb --write-dir /tmp/adam7-preview

require "digest"
require "fileutils"

lib_dir = File.expand_path("../lib", __dir__)
$LOAD_PATH.unshift(lib_dir) unless $LOAD_PATH.include?(lib_dir)
require "chunky_png"

WIDTH = 32
HEIGHT = 32
SEED = 2026_12_05

def fixed_pixels
  Array.new(WIDTH * HEIGHT) do |index|
    x = index % WIDTH
    y = index / WIDTH

    r = (x * 7 + y * 11 + SEED) & 0xff
    g = (y * 9 + x * 5 + (x * y % 17)) & 0xff
    b = ((x ^ y) * 8 + 20) & 0xff
    a = 255 - ((x * 3 + y * 5) % 96)

    ChunkyPNG::Color.rgba(r, g, b, a)
  end
end

def pixel_hash(canvas)
  Digest::SHA256.hexdigest(canvas.pixels.pack("N*"))
end

def coverage_region(coverage)
  if coverage[:pixel_count].zero?
    "empty pass"
  else
    format(
      "x %2d..%2d step %d; y %2d..%2d step %d",
      coverage[:min_x], coverage[:max_x], coverage[:x_step],
      coverage[:min_y], coverage[:max_y], coverage[:y_step]
    )
  end
end

write_dir = ARGV[1] if ARGV[0] == "--write-dir"
if write_dir
  FileUtils.mkdir_p(write_dir)
end

source = ChunkyPNG::Canvas.new(WIDTH, HEIGHT, fixed_pixels)
encoding_options = {
  color_mode: ChunkyPNG::COLOR_TRUECOLOR_ALPHA,
  depth: 8,
  filtering: ChunkyPNG::FILTER_PAETH
}

interlaced_blob = source.to_blob(encoding_options.merge(interlace: ChunkyPNG::INTERLACING_ADAM7))
non_interlaced_blob = source.to_blob(encoding_options.merge(interlace: ChunkyPNG::INTERLACING_NONE))
reference = ChunkyPNG::Canvas.from_blob(non_interlaced_blob)

records = []
final_canvas = ChunkyPNG::Canvas.from_blob(interlaced_blob) do |pass, snapshot, coverage|
  record = {
    pass: pass,
    pass_width: coverage[:pass_width],
    pass_height: coverage[:pass_height],
    region: coverage_region(coverage),
    covered_pixels: coverage[:pixel_count],
    cumulative_pixels: coverage[:cumulative_pixel_count],
    coverage_percent: (coverage[:cumulative_pixel_count].to_f / (WIDTH * HEIGHT) * 100).round(2),
    snapshot_sha256: pixel_hash(snapshot)
  }
  records << record

  if write_dir
    snapshot.save(File.join(write_dir, format("adam7-pass-%d.png", pass)))

    # The pass subimage is the low-resolution contour. Nearest-neighbor scaling
    # to the full image size shows what a preview surface can paint between
    # Adam7 samples without changing the decoder's canonical pixels.
    pass_canvas = ChunkyPNG::Canvas.adam7_extract_pass(pass, snapshot)
    pass_canvas.resample_nearest_neighbor(WIDTH, HEIGHT).save(
      File.join(write_dir, format("adam7-pass-%d-outline.png", pass))
    )
  end
end

if write_dir
  final_canvas.save(File.join(write_dir, "adam7-final.png"))
  reference.save(File.join(write_dir, "non-interlaced-reference.png"))
end

puts "Fixed Adam7 sample: #{WIDTH}x#{HEIGHT}, RGBA 8-bit, Paeth filtering, seed #{SEED}"
puts "Interlaced PNG bytes: #{interlaced_blob.bytesize}; blob SHA-256: #{Digest::SHA256.hexdigest(interlaced_blob)}"
puts
puts format(
  "%<pass>4s  %<size>9s  %<region>-43s  %<new>5s  %<total>5s  %<percent>7s  %<hash>s",
  pass: "pass", size: "pass size", region: "covered full-image region",
  new: "new px", total: "total", percent: "cover %", hash: "snapshot pixel SHA-256"
)
puts "-" * 132

records.each do |record|
  puts format(
    "%<pass>4d  %<width>3dx%<height>-3d  %<region>-43s  %<covered>5d  %<cumulative>5d  %<percent>6.2f%%  %<hash>s",
    pass: record[:pass] + 1,
    width: record[:pass_width],
    height: record[:pass_height],
    region: record[:region],
    covered: record[:covered_pixels],
    cumulative: record[:cumulative_pixels],
    percent: record[:coverage_percent],
    hash: record[:snapshot_sha256]
  )
end

final_hash = pixel_hash(final_canvas)
reference_hash = pixel_hash(reference)
source_hash = pixel_hash(source)

puts
puts "Final interlaced hash:      #{final_hash}"
puts "Non-interlaced decode hash: #{reference_hash}"
puts "Original source hash:       #{source_hash}"
puts "Final pixels equal source:       #{final_canvas.pixels == source.pixels}"
puts "Final pixels equal non-interlace: #{final_canvas.pixels == reference.pixels}"
puts "Last snapshot equals final:       #{records.last[:snapshot_sha256] == final_hash}"
puts "Seven consistent snapshots:       #{records.length == 7}"
puts "Cumulative coverage:              #{records.last[:cumulative_pixels]}/#{WIDTH * HEIGHT} pixels"

if write_dir
  puts "Saved snapshots to #{File.expand_path(write_dir)}"
end

if records.length != 7 || final_hash != reference_hash || final_hash != source_hash ||
   records.last[:snapshot_sha256] != final_hash || records.last[:cumulative_pixels] != WIDTH * HEIGHT
  exit 1
end
