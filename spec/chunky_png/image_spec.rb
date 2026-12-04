require "spec_helper"

describe ChunkyPNG::Image do
  describe "#metadata" do
    it "should load metadata from an existing file" do
      image = ChunkyPNG::Image.from_file(resource_file("text_chunk.png"))
      expect(image.metadata["Title"]).to  eql "My amazing icon!"
      expect(image.metadata["Author"]).to eql "Willem van Bergen"
    end

    it "should write metadata to the file correctly" do
      filename = resource_file("_metadata.png")

      image = ChunkyPNG::Image.new(10, 10)
      image.metadata["Title"]  = "My amazing icon!"
      image.metadata["Author"] = "Willem van Bergen"
      image.save(filename)

      metadata = ChunkyPNG::Datastream.from_file(filename).metadata
      expect(metadata["Title"]).to  eql "My amazing icon!"
      expect(metadata["Author"]).to eql "Willem van Bergen"
    end

    it "compresses new metadata fields using the same threshold as metadata_chunks" do
      image = ChunkyPNG::Image.new(2, 2, ChunkyPNG::Color.rgb(10, 20, 30))
      long_value = "x" * ChunkyPNG::Image::METADATA_COMPRESSION_TRESHOLD
      image.metadata["Long field"] = long_value

      result = ChunkyPNG::Datastream.from_blob(image.to_blob)

      expect(result.other_chunks.map(&:type)).to eq(["zTXt"])
      expect(result.metadata["Long field"]).to eq(long_value)
    end

    it "should load empty images correctly" do
      expect { ChunkyPNG::Image.from_file(resource_file("empty.png")) }.to_not raise_error
    end

    it "preserves ancillary chunks, their order and the original image data when updating metadata" do
      canvas = ChunkyPNG::Image.new(2, 2, ChunkyPNG::Color.rgb(10, 20, 30))
      ds = canvas.to_datastream(:fast_rgb)
      original_imagedata = ds.imagedata
      ds.other_chunks = [
        ChunkyPNG::Chunk::Text.new("Title", "Original title"),
        ChunkyPNG::Chunk::CompressedText.new("Copyright", "Original copyright"),
        ChunkyPNG::Chunk::Generic.new("iCCP", "color profile".b),
        ChunkyPNG::Chunk::Generic.new("cHRM", "chromaticities".b),
        ChunkyPNG::Chunk::Generic.new("pRVt", "first private chunk".b),
        ChunkyPNG::Chunk::Generic.new("pRVu", "second private chunk".b),
      ]
      ds.physical_chunk = ChunkyPNG::Chunk::Physical.new(3000, 2000, :meters)
      ds.chunk_order = ["IHDR", "tEXt", "zTXt", "iCCP", "cHRM", "pRVt", "pRVu", "pHYs", "IDAT", "IEND"]

      image = ChunkyPNG::Image.from_blob(ds.to_blob)
      image.metadata["Title"] = "Updated title"
      result = ChunkyPNG::Datastream.from_blob(image.to_blob)

      expect(result.chunks.map(&:type)).to eq(ds.chunk_order)
      expect(result.metadata).to eq("Title" => "Updated title", "Copyright" => "Original copyright")
      expected_chunks = ds.other_chunks.map { |chunk| [chunk.type, chunk.content] }
      expected_chunks[0][1] = ChunkyPNG::Chunk::Text.new("Title", "Updated title").content
      expect(result.other_chunks.map { |chunk| [chunk.type, chunk.content] }).to eq(expected_chunks)
      expect(result.physical_chunk.ppux).to eq(3000)
      expect(result.physical_chunk.ppuy).to eq(2000)
      expect(result.imagedata).to eq(original_imagedata)
      expect(result.data_chunks.map(&:content)).to eq(ds.data_chunks.map(&:content))
      expect(ChunkyPNG::Image.from_datastream(result).pixels).to eq(canvas.pixels)
    end

    it "keeps ancillary chunks when pixel data is reencoded" do
      canvas = ChunkyPNG::Image.new(2, 2, ChunkyPNG::Color.rgb(10, 20, 30))
      ds = canvas.to_datastream(:fast_rgb)
      ds.other_chunks = [
        ChunkyPNG::Chunk::Generic.new("iCCP", "color profile".b),
        ChunkyPNG::Chunk::Generic.new("pRVt", "private chunk".b),
      ]
      ds.chunk_order = ["IHDR", "iCCP", "pRVt", "IDAT", "IEND"]

      image = ChunkyPNG::Image.from_blob(ds.to_blob)
      image[0, 0] = ChunkyPNG::Color.rgb(40, 50, 60)
      result = ChunkyPNG::Datastream.from_blob(image.to_blob)

      expect(result.other_chunks.map(&:type)).to eq(["iCCP", "pRVt"])
      expect(ChunkyPNG::Image.from_datastream(result).pixels).to eq(image.pixels)
    end
  end
end
