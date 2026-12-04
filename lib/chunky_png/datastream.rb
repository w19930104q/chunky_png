# frozen-string-literal: true

module ChunkyPNG
  # The Datastream class represents a PNG formatted datastream. It supports
  # both reading from and writing to strings, streams and files.
  #
  # A PNG datastream begins with the PNG signature, and then contains multiple
  # chunks, starting with a header (IHDR) chunk and finishing with an end
  # (IEND) chunk.
  #
  # @see ChunkyPNG::Chunk
  class Datastream
    # The signature that each PNG file or stream should begin with.
    SIGNATURE = [137, 80, 78, 71, 13, 10, 26, 10].pack("C8").force_encoding(::Encoding::BINARY).freeze

    # The header chunk of this datastream.
    # @return [ChunkyPNG::Chunk::Header]
    attr_accessor :header_chunk

    # All other chunks in this PNG file.
    # @return [Array<ChunkyPNG::Chunk::Generic>]
    attr_accessor :other_chunks

    # The chunk containing the image's palette.
    # @return [ChunkyPNG::Chunk::Palette]
    attr_accessor :palette_chunk

    # The chunk containing the transparency information of the palette.
    # @return [ChunkyPNG::Chunk::Transparency]
    attr_accessor :transparency_chunk

    # The chunk containing the physical dimensions of the PNG's pixels.
    # @return [ChunkyPNG::Chunk::Physical]
    attr_accessor :physical_chunk

    # The chunks that together compose the images pixel data.
    # @return [Array<ChunkyPNG::Chunk::ImageData>]
    attr_accessor :data_chunks

    # The empty chunk that signals the end of this datastream
    # @return [ChunkyPNG::Chunk::Header]
    attr_accessor :end_chunk

    # The chunk types in the order in which they were read from the datastream.
    # @return [Array<String>]
    attr_accessor :chunk_order

    # Initializes a new Datastream instance.
    def initialize
      @other_chunks = []
      @data_chunks  = []
      @chunk_order  = []
    end

    ##############################################################################
    # LOADING DATASTREAMS
    ##############################################################################

    class << self
      # Reads a PNG datastream from a string.
      # @param [String] str The PNG encoded string to load from.
      # @return [ChunkyPNG::Datastream] The loaded datastream instance.
      def from_blob(str)
        from_io(StringIO.new(str, "rb"))
      end

      alias from_string from_blob

      # Reads a PNG datastream from a file.
      # @param [String] filename The path of the file to load from.
      # @return [ChunkyPNG::Datastream] The loaded datastream instance.
      def from_file(filename)
        ds = nil
        File.open(filename, "rb") { |f| ds = from_io(f) }
        ds
      end

      # Reads a PNG datastream from an input stream
      # @param [IO] io The stream to read from.
      # @return [ChunkyPNG::Datastream] The loaded datastream instance.
      def from_io(io)
        io.set_encoding(::Encoding::BINARY)
        verify_signature!(io)

        ds = new
        while ds.end_chunk.nil?
          chunk = ChunkyPNG::Chunk.read(io)
          ds.chunk_order << chunk.type
          case chunk
            when ChunkyPNG::Chunk::Header       then ds.header_chunk = chunk
            when ChunkyPNG::Chunk::Palette      then ds.palette_chunk = chunk
            when ChunkyPNG::Chunk::Transparency then ds.transparency_chunk = chunk
            when ChunkyPNG::Chunk::ImageData    then ds.data_chunks << chunk
            when ChunkyPNG::Chunk::Physical     then ds.physical_chunk = chunk
            when ChunkyPNG::Chunk::End          then ds.end_chunk = chunk
            else ds.other_chunks << chunk
          end
        end
        ds
      end

      # Verifies that the current stream is a PNG datastream by checking its signature.
      #
      # This method reads the PNG signature from the stream, setting the current position
      # of the stream directly after the signature, where the IHDR chunk should begin.
      #
      # @param [IO] io The stream to read the PNG signature from.
      # @raise [RuntimeError] An exception is raised if the PNG signature is not found at
      #    the beginning of the stream.
      def verify_signature!(io)
        signature = io.read(ChunkyPNG::Datastream::SIGNATURE.length)
        unless signature == ChunkyPNG::Datastream::SIGNATURE
          raise ChunkyPNG::SignatureMismatch, "PNG signature not found, found #{signature.inspect} instead of #{ChunkyPNG::Datastream::SIGNATURE.inspect}!"
        end
      end
    end

    ##################################################################################
    # CHUNKS
    ##################################################################################

    # Enumerates the chunks in this datastream.
    #
    # This will iterate over the chunks using the order in which the chunks
    # should appear in the PNG file.
    #
    # @yield [chunk] Yields the chunks in this datastream, one by one in the correct order.
    # @yieldparam [ChunkyPNG::Chunk::Base] chunk A chunk in this datastream.
    # @see ChunkyPNG::Datastream#chunks
    def each_chunk
      return yield_legacy_chunks { |chunk| yield(chunk) } if chunk_order.empty?

      data_chunk_index = 0
      other_chunk_indexes = Hash.new(0)
      other_chunks_by_type = (other_chunks || []).group_by(&:type)

      chunk_order.each do |type|
        case type
          when "IHDR" then yield(header_chunk) if header_chunk
          when "PLTE" then yield(palette_chunk) if palette_chunk
          when "tRNS" then yield(transparency_chunk) if transparency_chunk
          when "pHYs" then yield(physical_chunk) if physical_chunk
          when "IDAT"
            if data_chunk_index.zero?
              (data_chunks || []).each { |chunk| yield(chunk) }
            end
            data_chunk_index += 1
          when "IEND"
            yield_new_other_chunks(other_chunks || [], other_chunks_by_type, other_chunk_indexes) { |chunk| yield(chunk) }
            yield(end_chunk) if end_chunk
          else
            chunks_of_type = other_chunks_by_type[type]
            chunk = chunks_of_type[other_chunk_indexes[type]] if chunks_of_type
            other_chunk_indexes[type] += 1
            yield(chunk) if chunk
        end
      end

      yield_new_other_chunks(other_chunks || [], other_chunks_by_type, other_chunk_indexes) { |chunk| yield(chunk) }
    end

    # Returns an enumerator instance for this datastream's chunks.
    # @return [Enumerable::Enumerator] An enumerator for the :each_chunk method.
    # @see ChunkyPNG::Datastream#each_chunk
    def chunks
      enum_for(:each_chunk)
    end

    # Returns all the textual metadata key/value pairs as hash.
    # @return [Hash] A hash containing metadata fields and their values.
    def metadata
      metadata = {}
      other_chunks.each do |chunk|
        metadata[chunk.keyword] = chunk.value if chunk.respond_to?(:keyword) && chunk.respond_to?(:value)
      end
      metadata
    end

    # Returns the uncompressed image data, combined from all the IDAT chunks
    # @return [String] The uncompressed image data for this datastream
    def imagedata
      ChunkyPNG::Chunk::ImageData.combine_chunks(data_chunks)
    end

    # Initializes a copy with independent chunk arrays so metadata can be
    # changed without mutating the datastream that was read from disk.
    def initialize_copy(other)
      super
      @header_chunk       = other.header_chunk ? other.header_chunk.dup : nil
      @palette_chunk      = other.palette_chunk ? other.palette_chunk.dup : nil
      @transparency_chunk = other.transparency_chunk ? other.transparency_chunk.dup : nil
      @physical_chunk     = other.physical_chunk ? other.physical_chunk.dup : nil
      @end_chunk          = other.end_chunk ? other.end_chunk.dup : nil
      @other_chunks       = other.other_chunks ? other.other_chunks.map(&:dup) : []
      @data_chunks        = other.data_chunks ? other.data_chunks.map(&:dup) : []
      @chunk_order        = other.chunk_order ? other.chunk_order.dup : []
    end

    ##################################################################################
    # WRITING DATASTREAMS
    ##################################################################################

    # Writes the datastream to the given output stream.
    # @param [IO] io The output stream to write to.
    def write(io)
      io << SIGNATURE
      each_chunk { |c| c.write(io) }
    end

    # Saves this datastream as a PNG file.
    # @param [String] filename The filename to use.
    def save(filename)
      File.open(filename, "wb") { |f| write(f) }
    end

    # Encodes this datastream into a string.
    # @return [String] The encoded PNG datastream.
    def to_blob
      str = StringIO.new
      str.set_encoding("ASCII-8BIT")
      write(str)
      str.string
    end

    alias to_string to_blob
    alias to_s to_blob

    private

    def yield_legacy_chunks
      yield(header_chunk)
      other_chunks.each { |chunk| yield(chunk) }
      yield(palette_chunk)      if palette_chunk
      yield(transparency_chunk) if transparency_chunk
      yield(physical_chunk)     if physical_chunk
      data_chunks.each { |chunk| yield(chunk) }
      yield(end_chunk)
    end

    def yield_new_other_chunks(other_chunks, other_chunks_by_type, other_chunk_indexes)
      other_chunks.each do |chunk|
        chunks_of_type = other_chunks_by_type[chunk.type]
        index = other_chunk_indexes[chunk.type]
        next unless index < chunks_of_type.length && chunks_of_type[index].equal?(chunk)

        other_chunk_indexes[chunk.type] += 1
        yield(chunk)
      end
    end
  end
end
