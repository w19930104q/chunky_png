# frozen-string-literal: true

module ChunkyPNG
  # A datastream containing APNG control and frame chunks.
  #
  # In addition to the standard PNG chunks, this class exposes the acTL chunk
  # and the ordered fcTL/fdAT chunks. The raw chunk order is retained in
  # {Datastream#ordered_chunks} for decoding; {#each_chunk} emits the canonical
  # APNG order needed for valid serialization.
  class AnimationDatastream < Datastream
    # The acTL chunk, when the stream is an Animated PNG.
    attr_accessor :animation_control_chunk

    # All fcTL chunks in stream order.
    attr_accessor :frame_control_chunks

    # All fdAT chunks in stream order.
    attr_accessor :frame_data_chunks

    def initialize
      super
      @frame_control_chunks = []
      @frame_data_chunks = []
    end

    def self.from_io(io)
      datastream = super

      datastream.ordered_chunks.each do |chunk|
        case chunk
        when Chunk::AnimationControl
          datastream.animation_control_chunk = chunk
        when Chunk::FrameControl
          datastream.frame_control_chunks << chunk
        when Chunk::FrameData
          datastream.frame_data_chunks << chunk
        end
      end

      apng_chunks = [
        datastream.animation_control_chunk,
        *datastream.frame_control_chunks,
        *datastream.frame_data_chunks
      ].compact
      datastream.other_chunks -= apng_chunks

      datastream
    end

    # Yields chunks in canonical PNG/APNG writing order.
    def each_chunk
      return enum_for(:each_chunk) unless block_given?

      yield(header_chunk)
      other_chunks.each { |chunk| yield chunk }
      yield(palette_chunk)      if palette_chunk
      yield(transparency_chunk) if transparency_chunk
      yield(physical_chunk)     if physical_chunk
      sorted_data_chunks.each { |chunk| yield chunk }
      yield(end_chunk)
    end

    # The acTL, default frame control/IDAT and all sequenced frame chunks.
    def sorted_data_chunks
      first_control = frame_control_chunks.min_by(&:sequence_number)
      chunks = [animation_control_chunk]
      include_first_control = first_control && default_image_is_first_frame?
      chunks << first_control if include_first_control
      chunks.concat(data_chunks)

      sequenced_chunks = animation_chunks.sort_by(&:sequence_number)
      sequenced_chunks.delete(first_control) if include_first_control
      chunks.concat(sequenced_chunks)
      chunks.compact
    end

    # All fcTL and fdAT chunks that participate in APNG sequence numbering.
    def animation_chunks
      frame_control_chunks + frame_data_chunks
    end

    # Whether the IDAT default image is also the first animation frame.
    #
    # This is determined by chunk placement: an fcTL before the first IDAT
    # describes the default image.
    def default_image_is_first_frame?
      first_control = frame_control_chunks.min_by(&:sequence_number)
      return false if first_control.nil?

      control_index = ordered_chunks.index(first_control)
      image_data_index = ordered_chunks.index { |chunk| chunk.is_a?(Chunk::ImageData) }
      !control_index.nil? && !image_data_index.nil? && control_index < image_data_index
    end

    # Returns the fdAT chunks that follow +control+ before the next fcTL chunk.
    def slice_frame_data_chunks(control)
      start_index = ordered_chunks.index(control) || frame_control_chunks.index(control) || 0
      result = []

      ordered_chunks[start_index + 1..].each do |chunk|
        break if chunk.is_a?(Chunk::FrameControl)
        result << chunk if chunk.is_a?(Chunk::FrameData)
      end

      result
    end
  end
end
