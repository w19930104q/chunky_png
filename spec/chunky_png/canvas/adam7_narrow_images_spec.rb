require "spec_helper"

describe "Adam7 interlacing for narrow, tall and odd-sized images" do
  # Sizes that force several of the seven Adam7 passes to have a zero width
  # or a zero height. These are the dimensions that previously produced
  # non-compliant pixelstreams (stray filter bytes on empty passes) and shifted
  # filter context because of a byte that was appended once per pass.
  NARROW_DIMENSIONS = [
    [1, 1], [1, 2], [2, 1], [1, 3], [3, 1], [1, 7], [7, 1],
    [1, 8], [8, 1], [1, 9], [9, 1], [1, 13], [13, 1], [1, 16], [16, 1],
    [2, 2], [2, 3], [3, 2], [3, 3], [5, 1], [1, 5], [5, 3], [3, 5],
    [7, 11], [11, 7], [33, 47],
  ].freeze

  FILTERS = [
    ChunkyPNG::FILTER_NONE,
    ChunkyPNG::FILTER_SUB,
    ChunkyPNG::FILTER_UP,
    ChunkyPNG::FILTER_AVERAGE,
    ChunkyPNG::FILTER_PAETH,
  ].freeze

  def build_pixels(width, height, seed)
    colors = [
      ChunkyPNG::Color.rgba(10, 20, 30, 255),
      ChunkyPNG::Color.rgba(200, 100, 50, 128),
      ChunkyPNG::Color.rgba(0, 0, 0, 0),
      ChunkyPNG::Color.rgba(255, 255, 255, 255),
      ChunkyPNG::Color.rgba(7, 63, 199, 200),
      ChunkyPNG::Color.grayscale_alpha(128, 64),
    ]
    Array.new(width * height) { |i| colors[(i * 7 + seed) % colors.length] }
  end

  def roundtrip(canvas, options, filter)
    blob = canvas.to_blob(options.merge(filtering: filter))
    ChunkyPNG::Canvas.from_blob(blob)
  end

  [
    {color_mode: ChunkyPNG::COLOR_TRUECOLOR_ALPHA, depth: 8, label: "8-bit truecolor with alpha"},
    {color_mode: ChunkyPNG::COLOR_TRUECOLOR, depth: 8, label: "8-bit truecolor"},
    {color_mode: ChunkyPNG::COLOR_GRAYSCALE, depth: 8, label: "8-bit grayscale"},
    {color_mode: ChunkyPNG::COLOR_GRAYSCALE_ALPHA, depth: 8, label: "8-bit grayscale with alpha"},
    {color_mode: ChunkyPNG::COLOR_INDEXED, depth: 1, label: "1-bit indexed"},
    {color_mode: ChunkyPNG::COLOR_INDEXED, depth: 2, label: "2-bit indexed"},
    {color_mode: ChunkyPNG::COLOR_INDEXED, depth: 4, label: "4-bit indexed"},
    {color_mode: ChunkyPNG::COLOR_INDEXED, depth: 8, label: "8-bit indexed"},
    {color_mode: ChunkyPNG::COLOR_GRAYSCALE, depth: 1, label: "1-bit grayscale"},
    {color_mode: ChunkyPNG::COLOR_GRAYSCALE, depth: 2, label: "2-bit grayscale"},
    {color_mode: ChunkyPNG::COLOR_GRAYSCALE, depth: 4, label: "4-bit grayscale"},
  ].each do |mode|
    context "with #{mode[:label]} pixels" do
      NARROW_DIMENSIONS.each_with_index do |(width, height), seed|
        FILTERS.each do |filter|
          it "decodes an interlaced #{width}x#{height} image identical to the non-interlaced version (filter #{filter})" do
            canvas = ChunkyPNG::Canvas.new(width, height, build_pixels(width, height, seed))
            options = mode.merge(interlace: ChunkyPNG::INTERLACING_NONE)
            reference = roundtrip(canvas, options, filter)

            interlaced_options = mode.merge(interlace: ChunkyPNG::INTERLACING_ADAM7)
            decoded = roundtrip(canvas, interlaced_options, filter)

            expect(decoded.width).to eql width
            expect(decoded.height).to eql height
            expect(decoded.pixels).to eql reference.pixels
          end
        end
      end
    end
  end

  it "does not write any data for empty Adam7 passes" do
    canvas = ChunkyPNG::Canvas.new(1, 2, build_pixels(1, 2, 0))
    stream = canvas.send(:encode_png_pixelstream,
      ChunkyPNG::COLOR_TRUECOLOR_ALPHA, 8,
      ChunkyPNG::INTERLACING_ADAM7, ChunkyPNG::FILTER_NONE
    )

    # A 1x2 RGBA image only has data in pass 1 and pass 7; each pass holds a
    # single pixel: filter byte + 4 sample bytes. Empty passes must not add
    # any filter bytes, so the total stream length is exactly 2 * 5 bytes.
    expect(stream.bytesize).to eql 10
    expected = (
      [ChunkyPNG::FILTER_NONE].pack("C") +
      ChunkyPNG::Color.to_truecolor_alpha_bytes(canvas[0, 0]).pack("C4") +
      [ChunkyPNG::FILTER_NONE].pack("C") +
      ChunkyPNG::Color.to_truecolor_alpha_bytes(canvas[0, 1]).pack("C4")
    ).b
    expect(stream).to eql expected
  end

  it "resets the filter context at every pass boundary" do
    # A 1xN image has at most one pixel per pass row, so with UP filtering the
    # first row of every non-empty pass must be decoded against a missing
    # previous line (treated as zero), never against the previous pass.
    height = 13
    canvas = ChunkyPNG::Canvas.new(1, height, build_pixels(1, height, 3))
    decoded = roundtrip(
      canvas,
      {color_mode: ChunkyPNG::COLOR_TRUECOLOR_ALPHA, depth: 8, interlace: ChunkyPNG::INTERLACING_ADAM7},
      ChunkyPNG::FILTER_UP
    )
    expect(decoded.pixels).to eql canvas.pixels
  end

  it "keeps palette transparency when expanding indexed pixels" do
    colors = [
      ChunkyPNG::Color.rgba(10, 20, 30, 255),
      ChunkyPNG::Color.rgba(200, 100, 50, 0),
      ChunkyPNG::Color.rgba(7, 63, 199, 128),
      ChunkyPNG::Color.rgba(255, 255, 255, 200),
    ]
    [[1, 1], [1, 7], [7, 1], [3, 5], [5, 3]].each_with_index do |(width, height), seed|
      pixels = Array.new(width * height) { |i| colors[(i + seed) % colors.length] }
      canvas = ChunkyPNG::Canvas.new(width, height, pixels)
      decoded = roundtrip(
        canvas,
        {color_mode: ChunkyPNG::COLOR_INDEXED, depth: 2, interlace: ChunkyPNG::INTERLACING_ADAM7},
        ChunkyPNG::FILTER_PAETH
      )
      expect(decoded.pixels).to eql pixels
    end
  end
end
