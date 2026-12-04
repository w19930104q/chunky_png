require "spec_helper"

describe ChunkyPNG::Datastream do
  describe ".from_io" do
    it "should raise an error when loading a file with a bad signature" do
      filename = resource_file("damaged_signature.png")
      expect { ChunkyPNG::Datastream.from_file(filename) }.to raise_error(ChunkyPNG::SignatureMismatch)
    end

    it "should raise an error if the CRC of a chunk is incorrect" do
      filename = resource_file("damaged_chunk.png")
      expect { ChunkyPNG::Datastream.from_file(filename) }.to raise_error(ChunkyPNG::CRCMismatch)
    end

    it "should raise an error for a stream that is too short" do
      stream = StringIO.new
      expect { ChunkyPNG::Datastream.from_io(stream) }.to raise_error(ChunkyPNG::SignatureMismatch)
    end

    it "should read a stream with trailing data without failing" do
      filename = resource_file("trailing_bytes_after_iend_chunk.png")
      image = ChunkyPNG::Datastream.from_file(filename)
      expect(image).to be_instance_of(ChunkyPNG::Datastream)
    end
  end

  describe "#metadata" do
    it "should load uncompressed tXTt chunks correctly" do
      filename = resource_file("text_chunk.png")
      ds = ChunkyPNG::Datastream.from_file(filename)
      expect(ds.metadata["Title"]).to  eql "My amazing icon!"
      expect(ds.metadata["Author"]).to eql "Willem van Bergen"
    end

    it "should load compressed zTXt chunks correctly" do
      filename = resource_file("ztxt_chunk.png")
      ds = ChunkyPNG::Datastream.from_file(filename)
      expect(ds.metadata["Title"]).to eql "PngSuite"
      expect(ds.metadata["Copyright"]).to eql "Copyright Willem van Schaik, Singapore 1995-96"
    end

    it "ignores iTXt chunks" do
      filename = resource_file("itxt_chunk.png")
      ds = ChunkyPNG::Datastream.from_file(filename)
      expect(ds.metadata).to be_empty
    end
  end

  describe "#physical_chunk" do
    it "should read and write pHYs chunks correctly" do
      filename = resource_file("clock.png")
      ds = ChunkyPNG::Datastream.from_file(filename)
      expect(ds.physical_chunk.unit).to eql :meters
      expect(ds.physical_chunk.dpix.round).to eql 72
      expect(ds.physical_chunk.dpiy.round).to eql 72
      ds = ChunkyPNG::Datastream.from_blob(ds.to_blob)
      expect(ds.physical_chunk).not_to be_nil
    end

    it "should raise ChunkyPNG::UnitsUnknown if we request dpi but the units are unknown" do
      physical_chunk = ChunkyPNG::Chunk::Physical.new(2835, 2835, :unknown)
      expect { physical_chunk.dpix }.to raise_error(ChunkyPNG::UnitsUnknown)
      expect { physical_chunk.dpiy }.to raise_error(ChunkyPNG::UnitsUnknown)
    end
  end

  describe "#each_chunk" do
    it "preserves the original order of known and unknown ancillary chunks" do
      canvas = ChunkyPNG::Image.new(2, 2, ChunkyPNG::Color.rgb(10, 20, 30))
      ds = canvas.to_datastream(:fast_rgb)
      pixelstream = ds.imagedata
      split_point = [pixelstream.bytesize / 2, 1].min
      deflater = Zlib::Deflate.new(Zlib::NO_COMPRESSION)
      first_part = deflater.deflate(pixelstream.byteslice(0, split_point), Zlib::SYNC_FLUSH)
      deflater << pixelstream.byteslice(split_point..)
      compressed_parts = [first_part, deflater.finish]
      ds.data_chunks = compressed_parts.map do |part|
        ChunkyPNG::Chunk::ImageData.new("IDAT", part)
      end
      ds.other_chunks = [
        ChunkyPNG::Chunk::Text.new("Title", "Original title"),
        ChunkyPNG::Chunk::CompressedText.new("Copyright", "Original copyright"),
        ChunkyPNG::Chunk::Generic.new("iCCP", "color profile".b),
        ChunkyPNG::Chunk::Generic.new("cHRM", "chromaticities".b),
        ChunkyPNG::Chunk::Generic.new("pRVt", "first private chunk".b),
        ChunkyPNG::Chunk::Generic.new("pRVu", "second private chunk".b),
      ]
      ds.physical_chunk = ChunkyPNG::Chunk::Physical.new(3000, 2000, :meters)
      ds.chunk_order = ["IHDR", "tEXt", "zTXt", "iCCP", "cHRM", "pRVt", "pRVu", "pHYs", "IDAT", "IDAT", "IEND"]

      reloaded = ChunkyPNG::Datastream.from_blob(ds.to_blob)

      expect(reloaded.chunks.map(&:type)).to eq(ds.chunk_order)
      expect(valid_chunk_crcs?(ds.to_blob)).to eq(true)
      expect(reloaded.other_chunks.map(&:type)).to eq(["tEXt", "zTXt", "iCCP", "cHRM", "pRVt", "pRVu"])
      expect(reloaded.physical_chunk.ppux).to eq(3000)
      expect(reloaded.physical_chunk.ppuy).to eq(2000)
      expect(reloaded.imagedata).to eq(pixelstream)
      expect(reloaded.data_chunks.map(&:content)).to eq(ds.data_chunks.map(&:content))
      expect(ChunkyPNG::Image.from_datastream(reloaded).pixels).to eq(canvas.pixels)
    end

    it "updates one metadata field without changing the other chunks or image data" do
      canvas = ChunkyPNG::Image.new(2, 2, ChunkyPNG::Color.rgb(10, 20, 30))
      ds = canvas.to_datastream(:fast_rgb)
      original_imagedata = ds.imagedata
      title_chunk = ChunkyPNG::Chunk::Text.new("Title", "Original title")
      copyright_chunk = ChunkyPNG::Chunk::CompressedText.new("Copyright", "Original copyright")
      profile_chunk = ChunkyPNG::Chunk::Generic.new("iCCP", "color profile".b)
      private_chunk = ChunkyPNG::Chunk::Generic.new("pRVt", "private chunk".b)
      ds.other_chunks = [title_chunk, copyright_chunk, profile_chunk, private_chunk]
      ds.chunk_order = ["IHDR", "tEXt", "zTXt", "iCCP", "pRVt", "IDAT", "IEND"]

      reloaded = ChunkyPNG::Datastream.from_blob(ds.to_blob)
      reloaded.other_chunks.first.value = "Updated title"
      result = ChunkyPNG::Datastream.from_blob(reloaded.to_blob)

      expect(result.chunks.map(&:type)).to eq(reloaded.chunk_order)
      expect(valid_chunk_crcs?(reloaded.to_blob)).to eq(true)
      expect(result.metadata).to eq("Title" => "Updated title", "Copyright" => "Original copyright")
      expect(result.other_chunks.find { |chunk| chunk.type == "iCCP" }.content).to eq(profile_chunk.content)
      expect(result.other_chunks.find { |chunk| chunk.type == "pRVt" }.content).to eq(private_chunk.content)
      expect(result.imagedata).to eq(original_imagedata)
      expect(result.data_chunks.map(&:content)).to eq(ds.data_chunks.map(&:content))
      expect(ChunkyPNG::Image.from_datastream(result).pixels).to eq(canvas.pixels)
    end

    it "updates pHYs without changing the other chunks or image data" do
      canvas = ChunkyPNG::Image.new(2, 2, ChunkyPNG::Color.rgb(10, 20, 30))
      ds = canvas.to_datastream(:fast_rgb)
      original_imagedata = ds.imagedata
      copyright_chunk = ChunkyPNG::Chunk::CompressedText.new("Copyright", "Original copyright")
      profile_chunk = ChunkyPNG::Chunk::Generic.new("iCCP", "color profile".b)
      private_chunk = ChunkyPNG::Chunk::Generic.new("pRVt", "private chunk".b)
      ds.other_chunks = [copyright_chunk, profile_chunk, private_chunk]
      ds.physical_chunk = ChunkyPNG::Chunk::Physical.new(2835, 2835, :meters)
      ds.chunk_order = ["IHDR", "zTXt", "iCCP", "pRVt", "pHYs", "IDAT", "IEND"]

      reloaded = ChunkyPNG::Datastream.from_blob(ds.to_blob)
      reloaded.physical_chunk.ppux = 5670
      result = ChunkyPNG::Datastream.from_blob(reloaded.to_blob)

      expect(result.chunks.map(&:type)).to eq(reloaded.chunk_order)
      expect(valid_chunk_crcs?(reloaded.to_blob)).to eq(true)
      expect(result.physical_chunk.ppux).to eq(5670)
      expect(result.physical_chunk.ppuy).to eq(2835)
      expect(result.other_chunks.map { |chunk| [chunk.type, chunk.content] })
        .to eq([copyright_chunk, profile_chunk, private_chunk].map { |chunk| [chunk.type, chunk.content] })
      expect(result.imagedata).to eq(original_imagedata)
      expect(result.data_chunks.map(&:content)).to eq(ds.data_chunks.map(&:content))
      expect(ChunkyPNG::Image.from_datastream(result).pixels).to eq(canvas.pixels)
    end
  end

  def valid_chunk_crcs?(blob)
    io = StringIO.new(blob, "rb")
    io.read(ChunkyPNG::Datastream::SIGNATURE.length)

    loop do
      length, type = io.read(8).unpack("Na4")
      content = io.read(length)
      crc = io.read(4).unpack("N").first
      return false unless crc == Zlib.crc32(content, Zlib.crc32(type))
      return true if type == "IEND"
    end
  end

  describe "#dup" do
    it "does not share chunk content with the original datastream" do
      canvas = ChunkyPNG::Image.new(2, 2, ChunkyPNG::Color.rgb(10, 20, 30))
      ds = canvas.to_datastream(:fast_rgb)
      ds.other_chunks = [
        ChunkyPNG::Chunk::Generic.new("pRVt", "private chunk".b),
        ChunkyPNG::Chunk::Text.new("Title", "Original title"),
      ]
      ds.chunk_order = ["IHDR", "pRVt", "tEXt", "IDAT", "IEND"]

      copy = ds.dup
      copy.other_chunks.first.content << " updated"
      copy.other_chunks.last.value = "Updated title"

      expect(ds.other_chunks.first.content).to eq("private chunk".b)
      expect(ds.other_chunks.last.value).to eq("Original title")
      expect(copy.chunk_order).to eq(ds.chunk_order)
      expect(copy).to_not equal(ds)
    end
  end

  describe "#iTXt_chunk" do
    it "should read iTXt chunks correctly" do
      filename = resource_file("itxt_chunk.png")
      ds = ChunkyPNG::Datastream.from_file(filename)
      int_text_chunks = ds.chunks.select { |chunk| chunk.is_a?(ChunkyPNG::Chunk::InternationalText) }
      expect(int_text_chunks.length).to eq(2)

      coach_uk = int_text_chunks.find { |chunk| chunk.language_tag == "en-gb" }
      coach_us = int_text_chunks.find { |chunk| chunk.language_tag == "en-us" }
      expect(coach_uk).to_not be_nil
      expect(coach_us).to_not be_nil

      expect(coach_uk.keyword).to eq("coach")
      expect(coach_uk.text).to eq("bus with of higher standard of comfort, usually chartered or used for longer journeys")
      expect(coach_uk.translated_keyword).to eq("bus")
      expect(coach_uk.compressed).to eq(ChunkyPNG::UNCOMPRESSED_CONTENT)
      expect(coach_uk.compression).to eq(ChunkyPNG::COMPRESSION_DEFAULT)

      expect(coach_us.keyword).to eq("coach")
      expect(coach_us.text).to eq("US extracurricular sports teacher at a school (UK: PE teacher) lowest class on a passenger aircraft (UK: economy)")
      expect(coach_us.translated_keyword).to eq("trainer")
      expect(coach_us.compressed).to eq(ChunkyPNG::COMPRESSED_CONTENT)
      expect(coach_us.compression).to eq(ChunkyPNG::COMPRESSION_DEFAULT)
    end

    it "should write iTXt chunks correctly" do
      expected_hex = %w[0000 001d 6954 5874 436f 6d6d 656e 7400 0000 0000 4372 6561 7465 6420 7769 7468 2047 494d 5064 2e65 07].join("")
      stream = StringIO.new
      itext = ChunkyPNG::Chunk::InternationalText.new("Comment", "Created with GIMP")
      itext.write(stream)
      generated_hex = stream.string.unpack("H*").join("")

      expect(generated_hex).to eq(expected_hex)
    end

    it "should handle incorrect UTF-8 encoding in iTXt chunks" do
      incorrect_text_encoding = [0, 0, 0, 14, 105, 84, 88, 116, 67, 111, 109, 109, 101, 110, 116, 0, 0, 0, 0, 0, 195, 40, 17, 87, 97, 213].pack("C*")
      incorrect_translated_keyword_encoding = [0, 0, 0, 19, 105, 84, 88, 116, 67, 111, 109, 109, 101, 110, 116, 0, 0, 0, 0, 226, 130, 40, 0, 116, 101, 115, 116, 228, 53, 113, 182].pack("C*")

      expect { ChunkyPNG::Chunk.read(StringIO.new(incorrect_text_encoding)) }.to raise_error(ChunkyPNG::InvalidUTF8)
      expect { ChunkyPNG::Chunk.read(StringIO.new(incorrect_translated_keyword_encoding)) }.to raise_error(ChunkyPNG::InvalidUTF8)
    end

    it "should handle UTF-8 in iTXt compressed chunks correctly" do
      parsed = serialized_chunk(ChunkyPNG::Chunk::InternationalText.new("Comment", "✨", "", "💩", ChunkyPNG::COMPRESSED_CONTENT))

      expect(parsed.text).to eq("✨")
      expect(parsed.text.encoding).to eq(Encoding::UTF_8)

      expect(parsed.translated_keyword).to eq("💩")
      expect(parsed.translated_keyword.encoding).to eq(Encoding::UTF_8)
    end

    it "should handle UTF-8 in iTXt chunks correctly" do
      parsed = serialized_chunk(ChunkyPNG::Chunk::InternationalText.new("Comment", "✨", "", "💩"))

      expect(parsed.text).to eq("✨")
      expect(parsed.text.encoding).to eq(Encoding::UTF_8)

      expect(parsed.translated_keyword).to eq("💩")
      expect(parsed.translated_keyword.encoding).to eq(Encoding::UTF_8)
    end

    it "should transform non UTF-8 iTXt fields to UTF-8 on write" do
      parsed = serialized_chunk(ChunkyPNG::Chunk::InternationalText.new("Comment", "®".encode("Windows-1252"), "", "ƒ".encode("Windows-1252")))

      expect(parsed.text).to eq("®")
      expect(parsed.text.encoding).to eq(Encoding::UTF_8)

      expect(parsed.translated_keyword).to eq("ƒ")
      expect(parsed.translated_keyword.encoding).to eq(Encoding::UTF_8)
    end
  end
end
