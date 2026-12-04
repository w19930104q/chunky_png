require "spec_helper"

if defined?(Ractor) && RUBY_ENGINE == "ruby"
  describe "Ractor isolation" do
    def indexed_blob(transparent_color)
      ChunkyPNG::Canvas.new(2, 2, [
        transparent_color,
        ChunkyPNG::Color.rgb(10, 20, 30),
        ChunkyPNG::Color.rgb(200, 100, 50),
        ChunkyPNG::Color.rgb(1, 2, 3)
      ]).to_blob(color_mode: ChunkyPNG::COLOR_INDEXED)
    end

    def grayscale_blob(value)
      canvas = ChunkyPNG::Canvas.new(2, 2, ChunkyPNG::Color.grayscale(value))
      canvas[1, 0] = ChunkyPNG::Color.grayscale(200)
      datastream = canvas.to_datastream(color_mode: ChunkyPNG::COLOR_GRAYSCALE)
      datastream.transparency_chunk = ChunkyPNG::Chunk::Transparency.new("tRNS", [value].pack("n"))
      datastream.to_blob
    end

    def truecolor_blob(color)
      canvas = ChunkyPNG::Canvas.new(2, 2, color)
      canvas[1, 0] = ChunkyPNG::Color.rgb(9, 8, 7)
      datastream = canvas.to_datastream(color_mode: ChunkyPNG::COLOR_TRUECOLOR)
      trns = ChunkyPNG::Color.to_truecolor_bytes(color).pack("nnn")
      datastream.transparency_chunk = ChunkyPNG::Chunk::Transparency.new("tRNS", trns)
      datastream.to_blob
    end

    let(:blobs) do
      {
        palette_a: indexed_blob(ChunkyPNG::Color.rgba(11, 22, 33, 0)),
        palette_b: indexed_blob(ChunkyPNG::Color.rgba(200, 100, 50, 0)),
        grayscale_a: grayscale_blob(17),
        grayscale_b: grayscale_blob(222),
        truecolor_a: truecolor_blob(ChunkyPNG::Color.rgb(44, 55, 66)),
        truecolor_b: truecolor_blob(ChunkyPNG::Color.rgb(210, 190, 170)),
        broken_signature: File.binread(png_suite_file(:broken, "xcrn0g04.png")),
        broken_chunk: File.binread(png_suite_file(:broken, "xlfn0g04.png")),
        truncated: File.binread(png_suite_file(:broken, "x00n0g01.png"))
      }.each_value(&:freeze).freeze
    end

    let(:expected_errors) do
      {
        broken_signature: ChunkyPNG::SignatureMismatch,
        broken_chunk: ChunkyPNG::SignatureMismatch,
        truncated: ChunkyPNG::ExpectationFailed
      }
    end

    it "keeps PNG constants and palettes shareable without mutable state" do
      expect(Ractor.shareable?(ChunkyPNG::EXTRA_BYTE)).to be(true)
      expect(Ractor.shareable?(ChunkyPNG::Chunk::CHUNK_TYPES)).to be(true)
      expect(Ractor.shareable?(ChunkyPNG::Color::PREDEFINED_COLORS)).to be(true)

      palette = ChunkyPNG::Palette.from_pixels([
        ChunkyPNG::Color.rgb(1, 2, 3),
        ChunkyPNG::Color.rgba(4, 5, 6, 0)
      ])
      expect(Ractor.shareable?(palette)).to be(true)

      datastream = ChunkyPNG::Datastream.from_blob(indexed_blob(ChunkyPNG::Color.rgba(1, 2, 3, 0)))
      decoding_palette = ChunkyPNG::Palette.from_chunks(
        datastream.palette_chunk, datastream.transparency_chunk
      )
      expect(Ractor.shareable?(decoding_palette)).to be(true)
    end

    it "returns identical pixels and error sets when decoding in parallel contexts" do
      workers = blobs.map do |name, blob|
        Ractor.new(name, blob, 10) do |worker_name, worker_blob, iterations|
          results = iterations.times.map do
            begin
              [:ok, ChunkyPNG::Canvas.from_blob(worker_blob).pixels]
            rescue StandardError => error
              [:error, error.class.name, error.message]
            end
          end
          [worker_name, results.uniq, results.map(&:first).tally]
        end
      end

      valid_blobs = blobs.reject { |name, _| expected_errors.key?(name) }
      interleaved_workers = valid_blobs.keys.each_index.map do |worker_index|
        Ractor.new(valid_blobs, worker_index) do |worker_blobs, offset|
          10.times.map do |index|
            interleaved_name = worker_blobs.keys[(index + offset) % worker_blobs.size]
            [:ok, interleaved_name, ChunkyPNG::Canvas.from_blob(worker_blobs[interleaved_name]).pixels]
          end
        end
      end

      interleaved_workers.each do |worker|
        results = worker.take
        expect(results.map(&:first).uniq).to eql([:ok])
        results.each do |(_, name, pixels)|
          expect(pixels).to eql(ChunkyPNG::Canvas.from_blob(blobs[name]).pixels)
        end
      end

      workers.each do |worker|
        name, results, error_counts = worker.take
        if expected_errors.key?(name)
          expect(error_counts).to eql({error: 10})
          expect(results.map { |result| result[1] }.uniq).to eql([expected_errors[name].name])
        else
          expect(error_counts).to eql({ok: 10})
          expect(results.map(&:first)).to eql([:ok])
          expect(results.first.last).to eql(ChunkyPNG::Canvas.from_blob(blobs[name]).pixels)
        end
      end
    end
  end
end
