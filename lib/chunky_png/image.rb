# frozen-string-literal: true

module ChunkyPNG
  # ChunkyPNG::Image is an extension of the {ChunkyPNG::Canvas} class, that
  # also includes support for metadata.
  #
  # @see ChunkyPNG::Canvas
  class Image < Canvas
    # The minimum size of bytes the value of a metadata field should be before compression
    # is enabled for the chunk.
    METADATA_COMPRESSION_TRESHOLD = 300

    # @return [Hash] The hash of metadata fields for this PNG image.
    attr_accessor :metadata

    # @return [ChunkyPNG::Datastream, nil] The datastream from which this image was decoded.
    attr_accessor :source_datastream

    # @return [Array<Integer>, nil] The pixels contained in the source datastream.
    attr_accessor :source_pixels

    # Initializes a new ChunkyPNG::Image instance.
    # @param [Integer] width The width of the new image.
    # @param [Integer] height The height of the new image.
    # @param [Integer] bg_color The background color of the new image.
    # @param [Hash] metadata A hash of metadata fields and values for this image.
    # @see ChunkyPNG::Canvas#initialize
    def initialize(width, height, bg_color = ChunkyPNG::Color::TRANSPARENT, metadata = {})
      super(width, height, bg_color)
      @metadata = metadata
    end

    # Initializes a copy of another ChunkyPNG::Image instance.
    #
    # @param [ChunkyPNG::Image] other The other image to copy.
    def initialize_copy(other)
      super(other)
      @metadata = other.metadata
      @source_datastream = other.source_datastream ? other.source_datastream.dup : nil
      @source_pixels = other.source_pixels ? other.source_pixels.dup : nil
    end

    # Returns the metadata for this image as PNG chunks.
    #
    # Chunks will either be of the {ChunkyPNG::Chunk::Text} type for small
    # values (in bytes), or of the {ChunkyPNG::Chunk::CompressedText} type
    # for values that are larger in size.
    #
    # @return [Array<ChunkyPNG::Chunk>] An array of metadata chunks.
    # @see ChunkyPNG::Image::METADATA_COMPRESSION_TRESHOLD
    def metadata_chunks
      metadata.map do |key, value|
        if value.length >= METADATA_COMPRESSION_TRESHOLD
          ChunkyPNG::Chunk::CompressedText.new(key, value)
        else
          ChunkyPNG::Chunk::Text.new(key, value)
        end
      end
    end

    # Encodes the image to a PNG datastream for saving to disk or writing to an IO stream.
    #
    # Besides encoding the canvas, it will also encode the metadata fields to text chunks.
    #
    # @param [Hash] constraints The constraints to use when encoding the canvas.
    # @return [ChunkyPNG::Datastream] The datastream that contains this image.
    # @see ChunkyPNG::Canvas::PNGEncoding#to_datastream
    # @see #metadata_chunks
    def to_datastream(constraints = {})
      if source_datastream && source_pixels && constraints.empty? && pixels == source_pixels
        ds = source_datastream.dup
      else
        ds = super(constraints)
        preserve_ancillary_chunks(ds)
      end

      synchronize_metadata_chunks(ds)
      ds
    end

    # Reads a ChunkyPNG::Image instance from a data stream.
    #
    # Besides decoding the canvas, this will also read the metadata fields
    # from the datastream.
    #
    # @param [ChunkyPNG::Datastream] ds The datastream to read from.
    def self.from_datastream(ds)
      image = super(ds)
      image.metadata = ds.metadata
      image.source_datastream = ds.dup
      image.source_pixels = image.pixels.dup
      image
    end

    private

    def preserve_ancillary_chunks(ds)
      return unless source_datastream

      ds.other_chunks = source_datastream.other_chunks.map(&:dup)
      ds.physical_chunk = source_datastream.physical_chunk ? source_datastream.physical_chunk.dup : nil
      ds.chunk_order = source_datastream.chunk_order.dup
      insert_ordered_chunk(ds, "PLTE", "IDAT")
      insert_ordered_chunk(ds, "tRNS", "IDAT")
    end

    def synchronize_metadata_chunks(ds)
      text_chunks = ds.other_chunks.select do |chunk|
        chunk.is_a?(ChunkyPNG::Chunk::Text) || chunk.is_a?(ChunkyPNG::Chunk::CompressedText)
      end
      text_chunks.each do |chunk|
        if metadata.key?(chunk.keyword)
          chunk.value = metadata[chunk.keyword]
        else
          ds.other_chunks.delete(chunk)
        end
      end

      existing_keywords = text_chunks.map(&:keyword)
      metadata.each do |keyword, value|
        next if existing_keywords.include?(keyword)

        text_chunk = if value.length >= METADATA_COMPRESSION_TRESHOLD
          ChunkyPNG::Chunk::CompressedText.new(keyword, value)
        else
          ChunkyPNG::Chunk::Text.new(keyword, value)
        end
        insert_position = ds.other_chunks.index { |chunk| chunk.type == "IDAT" } || ds.other_chunks.length
        ds.other_chunks.insert(insert_position, text_chunk)
        insert_ordered_chunk(ds, text_chunk.type, "IDAT")
      end
    end

    def insert_ordered_chunk(ds, type, before_type)
      return if ds.chunk_order.empty?
      return if ds.chunk_order.include?(type)

      insert_position = ds.chunk_order.index(before_type) || ds.chunk_order.length
      ds.chunk_order.insert(insert_position, type)
    end
  end
end
