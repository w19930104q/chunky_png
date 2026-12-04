require "spec_helper"
require "digest"

describe ChunkyPNG::Canvas::PNGDecoding do
  include ChunkyPNG::Canvas::PNGDecoding

  WIDTH = 32
  HEIGHT = 32
  SEED = 2026_12_05

  def fixed_preview_pixels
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

  def pixel_sha256(canvas)
    Digest::SHA256.hexdigest(canvas.pixels.pack("N*"))
  end

  def fixed_canvas
    ChunkyPNG::Canvas.new(WIDTH, HEIGHT, fixed_preview_pixels)
  end

  def preview_blob(interlace)
    fixed_canvas.to_blob(
      color_mode: ChunkyPNG::COLOR_TRUECOLOR_ALPHA,
      depth: 8,
      filtering: ChunkyPNG::FILTER_PAETH,
      interlace: interlace
    )
  end

  EXPECTED_PASS_SNAPSHOTS = [
    {
      pass: 0, pass_width: 4, pass_height: 4,
      x_offset: 0, y_offset: 0, x_step: 8, y_step: 8,
      min_x: 0, min_y: 0, max_x: 24, max_y: 24,
      pixel_count: 16, cumulative_pixel_count: 16,
      snapshot_sha256: "2aa5fb708b0ec8b3ca4b2932fcb3cdbb502583128b498c7d478c0ba53af77e3c"
    },
    {
      pass: 1, pass_width: 4, pass_height: 4,
      x_offset: 4, y_offset: 0, x_step: 8, y_step: 8,
      min_x: 4, min_y: 0, max_x: 28, max_y: 24,
      pixel_count: 16, cumulative_pixel_count: 32,
      snapshot_sha256: "b7b769a8a286fd51445459c90985ef66de7dd74d94f9436a7de949b3efcedd9a"
    },
    {
      pass: 2, pass_width: 8, pass_height: 4,
      x_offset: 0, y_offset: 4, x_step: 4, y_step: 8,
      min_x: 0, min_y: 4, max_x: 28, max_y: 28,
      pixel_count: 32, cumulative_pixel_count: 64,
      snapshot_sha256: "164fa819bcf0f98322f4c6201ca7e4c0e9cde8a3b2ef3c65f3f4c7942a91b496"
    },
    {
      pass: 3, pass_width: 8, pass_height: 8,
      x_offset: 2, y_offset: 0, x_step: 4, y_step: 4,
      min_x: 2, min_y: 0, max_x: 30, max_y: 28,
      pixel_count: 64, cumulative_pixel_count: 128,
      snapshot_sha256: "3591b95bc1a5900c8a4fbf745e2c4743e25517e2316b91ac314a4ccfe351c8d0"
    },
    {
      pass: 4, pass_width: 16, pass_height: 8,
      x_offset: 0, y_offset: 2, x_step: 2, y_step: 4,
      min_x: 0, min_y: 2, max_x: 30, max_y: 30,
      pixel_count: 128, cumulative_pixel_count: 256,
      snapshot_sha256: "2ae2e52bb9d09d89e70824cdebe99c3703cd62398364b35b8a46cd45167d9b1b"
    },
    {
      pass: 5, pass_width: 16, pass_height: 16,
      x_offset: 1, y_offset: 0, x_step: 2, y_step: 2,
      min_x: 1, min_y: 0, max_x: 31, max_y: 30,
      pixel_count: 256, cumulative_pixel_count: 512,
      snapshot_sha256: "c0a182f05d80528460bd7d5389cc37b39ad62ee1738821b1151a68ea0c70149b"
    },
    {
      pass: 6, pass_width: 32, pass_height: 16,
      x_offset: 0, y_offset: 1, x_step: 1, y_step: 2,
      min_x: 0, min_y: 1, max_x: 31, max_y: 31,
      pixel_count: 512, cumulative_pixel_count: 1024,
      snapshot_sha256: "f571d3a2644a709afc845237a9d6d422b9a1085ec04f59039ef285c00f9ba28c"
    }
  ].freeze

  describe "Adam7 preview snapshots" do
    it "publishes a consistent full-size snapshot after every complete pass" do
      events = []
      interlaced_blob = preview_blob(ChunkyPNG::INTERLACING_ADAM7)
      final_canvas = ChunkyPNG::Canvas.from_blob(interlaced_blob) do |pass, snapshot, coverage|
        events << [pass, snapshot, coverage]
      end

      expect(events.map(&:first)).to eq((0...7).to_a)

      events.each_with_index do |(_pass, snapshot, coverage), index|
        expected = EXPECTED_PASS_SNAPSHOTS[index]
        expect(coverage).to include(
          pass: expected[:pass],
          pass_width: expected[:pass_width],
          pass_height: expected[:pass_height],
          x_offset: expected[:x_offset],
          y_offset: expected[:y_offset],
          x_step: expected[:x_step],
          y_step: expected[:y_step],
          min_x: expected[:min_x],
          min_y: expected[:min_y],
          max_x: expected[:max_x],
          max_y: expected[:max_y],
          pixel_count: expected[:pixel_count],
          cumulative_pixel_count: expected[:cumulative_pixel_count]
        )
        expect(snapshot.width).to eq WIDTH
        expect(snapshot.height).to eq HEIGHT
        expect(snapshot.pixels.length).to eq WIDTH * HEIGHT
        expect(pixel_sha256(snapshot)).to eq expected[:snapshot_sha256]
      end

      non_interlaced = ChunkyPNG::Canvas.from_blob(preview_blob(ChunkyPNG::INTERLACING_NONE))
      expect(pixel_sha256(final_canvas)).to eq EXPECTED_PASS_SNAPSHOTS.last[:snapshot_sha256]
      expect(events.last[1].pixels).to eq final_canvas.pixels
      expect(final_canvas.pixels).to eq non_interlaced.pixels
      expect(final_canvas.pixels).to eq fixed_canvas.pixels
    end

    it "keeps published snapshots independent from later merges" do
      events = []
      final_canvas = ChunkyPNG::Canvas.from_blob(
        preview_blob(ChunkyPNG::INTERLACING_ADAM7)
      ) do |pass, snapshot, _coverage|
        events << [pass, snapshot]
      end

      first_snapshot = events.first.last
      expect(pixel_sha256(first_snapshot)).to eq EXPECTED_PASS_SNAPSHOTS.first[:snapshot_sha256]
      expect(first_snapshot.pixels.object_id).not_to eq final_canvas.pixels.object_id

      first_snapshot.pixels[0] = ChunkyPNG::Color.rgb(255, 0, 0)
      expect(final_canvas.pixels[0]).to eq fixed_canvas[0, 0]
      expect(pixel_sha256(events.last.last)).to eq EXPECTED_PASS_SNAPSHOTS.last[:snapshot_sha256]
    end

    it "makes the seven pass lattices partition every full-image coordinate" do
      coordinates = []

      7.times do |pass|
        ChunkyPNG::Canvas.adam7_pass_coordinates(pass, WIDTH, HEIGHT) do |x, y|
          coordinates << [x, y]
        end
      end

      expected_coordinates = (0...HEIGHT).flat_map { |y| (0...WIDTH).map { |x| [x, y] } }
      expect(coordinates.sort).to eq expected_coordinates.sort
      expect(coordinates.uniq.length).to eq WIDTH * HEIGHT
    end

    it "does not call the preview block for a non-interlaced PNG" do
      calls = []
      result = ChunkyPNG::Canvas.from_blob(preview_blob(ChunkyPNG::INTERLACING_NONE)) do |*_args|
        calls << true
      end

      expect(calls).to be_empty
      expect(result.pixels).to eq fixed_canvas.pixels
    end

    it "keeps Image metadata and forwards pass snapshots" do
      image = ChunkyPNG::Image.new(WIDTH, HEIGHT, fixed_preview_pixels)
      image.metadata["sample"] = "adam7-preview"
      calls = 0
      decoded = ChunkyPNG::Image.from_blob(image.to_blob(interlace: ChunkyPNG::INTERLACING_ADAM7)) do
        calls += 1
      end

      expect(calls).to eq 7
      expect(decoded.metadata).to eq("sample" => "adam7-preview")
      expect(decoded.pixels).to eq image.pixels
    end

    it "publishes only complete passes when a pixelstream read is short" do
      datastream = ChunkyPNG::Datastream.from_blob(preview_blob(ChunkyPNG::INTERLACING_ADAM7))
      complete_stream = datastream.imagedata
      pass_ends = (0...7).map do |pass|
        pass_width, pass_height = ChunkyPNG::Canvas.adam7_pass_size(pass, WIDTH, HEIGHT)
        ChunkyPNG::Color.pass_bytesize(
          ChunkyPNG::COLOR_TRUECOLOR_ALPHA, 8, pass_width, pass_height
        )
      end.each_with_object([]) { |bytesize, ends| ends << (ends.last || 0) + bytesize }

      [
        { cut: pass_ends[0], completed_passes: [0] },
        { cut: complete_stream.bytesize - 1, completed_passes: [0, 1, 2, 3, 4, 5] }
      ].each do |case_data|
        events = []
        expect do
          ChunkyPNG::Canvas.decode_png_pixelstream(
            complete_stream[0, case_data[:cut]],
            WIDTH, HEIGHT,
            ChunkyPNG::COLOR_TRUECOLOR_ALPHA, 8,
            ChunkyPNG::INTERLACING_ADAM7, nil, nil
          ) do |pass, snapshot, _coverage|
            events << [pass, snapshot]
          end
        end.to raise_error(ChunkyPNG::ExpectationFailed, /Adam7 pass/)

        expect(events.map(&:first)).to eq case_data[:completed_passes]
        events.each do |_pass, snapshot|
          expect(snapshot.width).to eq WIDTH
          expect(snapshot.height).to eq HEIGHT
          expect(snapshot.pixels.length).to eq WIDTH * HEIGHT
        end
      end
    end

    it "observes the checked-in Adam7 fixture through the file API" do
      events = []
      decoded = ChunkyPNG::Canvas.from_file(resource_file("adam7.png")) do |pass, snapshot, coverage|
        events << [pass, snapshot, coverage]
      end
      reference = ChunkyPNG::Canvas.from_file(resource_file("adam7.png"))

      expect(events.map(&:first)).to eq((0...7).to_a)
      cumulative_counts = events.map { |_pass, _snapshot, coverage| coverage[:cumulative_pixel_count] }
      expect(cumulative_counts).to eq [1, 2, 4, 8, 16, 32, 64]
      expect(events.last[1].pixels).to eq decoded.pixels
      expect(decoded.pixels).to eq reference.pixels
    end
  end
end
