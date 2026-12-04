# frozen-string-literal: true

require "chunky_png/frame"
require "chunky_png/animation_datastream"

module ChunkyPNG
  # An Animated PNG image.
  #
  # An +Animation+ is a full-size canvas representing the PNG default image
  # (the IDAT stream shown by PNG decoders that do not support APNG). Its
  # {#frames} array contains the raw fcTL/fdAT frame regions, while
  # {#rendered_frames} contains the full-size canvases produced by applying
  # every frame's region, blend operation and disposal operation in order.
  class Animation < Image
    # The animation plays indefinitely.
    INFINITE_LOOP = 0

    # Keep the rendered frame region for the next frame.
    DISPOSE_OP_NONE = 0

    # Clear the frame region to fully transparent black after display.
    DISPOSE_OP_BACKGROUND = 1

    # Restore the frame region to its contents before the frame was rendered.
    DISPOSE_OP_PREVIOUS = 2

    # Replace the frame region completely, including its alpha channel.
    BLEND_OP_SOURCE = 0

    # Alpha-composite the frame region over the current output buffer.
    BLEND_OP_OVER = 1

    # Raw frame regions in animation order.
    attr_accessor :frames

    # Number of times the animation should play; zero means infinite.
    attr_accessor :num_plays

    # Whether the IDAT default image is also the first animation frame.
    attr_accessor :default_image_is_first_frame

    # Whether this object was decoded from an APNG stream or has frames to write.
    attr_accessor :animated

    # Chunk objects from the source datastream, in file order.
    attr_accessor :source_chunks

    # The source datastream used to decode this animation, when available.
    attr_accessor :source_datastream

    # Original encoded bytes for a plain PNG read through the high-level reader.
    attr_accessor :source_blob

    # Pixel and metadata snapshots used to decide whether a plain PNG is unchanged.
    attr_accessor :source_pixels, :source_metadata

    # Full-size composited frames, one per entry in {#frames}.
    attr_accessor :rendered_frames

    # Initializes a new animation canvas.
    #
    # @param width [Integer] The full canvas width from IHDR.
    # @param height [Integer] The full canvas height from IHDR.
    # @param initial [Integer, Array<Integer>] The default canvas pixels.
    # @param first_frame [Boolean] When true, create one full-size {Frame}
    #   from the initial pixels and mark IDAT as the first frame.
    def initialize(width, height, initial = Color::TRANSPARENT, first_frame = false)
      super(width, height, initial)

      @frames = first_frame ? [Frame.new(width, height, initial)] : []
      @default_image_is_first_frame = !!first_frame
      @num_plays = INFINITE_LOOP
      @animated = false
      @source_chunks = []
      @rendered_frames = []
    end

    def initialize_copy(other)
      super(other)
      @frames = other.frames.map(&:dup)
      @rendered_frames = other.rendered_frames.map(&:dup)
      @source_chunks = other.source_chunks.dup
      @source_blob = other.source_blob ? other.source_blob.dup : nil
      @source_pixels = other.source_pixels.dup if other.source_pixels
      @source_metadata = other.source_metadata.dup if other.source_metadata
      @num_plays = other.num_plays
      @default_image_is_first_frame = other.default_image_is_first_frame
      @animated = other.animated
    end

    # Creates an animation whose IDAT default image and first frame are +frame+.
    def self.from_frame(frame)
      animation = new(frame.width, frame.height, frame.pixels.dup, true)
      animation.frames = [frame]
      animation.default_image_is_first_frame = true
      animation.animated = true
      animation.num_plays = INFINITE_LOOP
      animation
    end

    # @return [Integer] The number of animation frames.
    def num_frames
      frames.size
    end

    # Alias for {#num_plays}, using the APNG chunk terminology.
    def loop_count
      num_plays
    end

    def loop_count=(value)
      @num_plays = value
    end

    # @return [Array<ChunkyPNG::Canvas>] The complete visible frame images.
    def composited_frames
      rendered_frames
    end

    # Aliases for callers that think of the rendered sequence as images.
    def images
      rendered_frames
    end

    def frame_canvases
      rendered_frames
    end

    def complete_frames
      rendered_frames
    end

    # Returns the complete rendered canvas for a frame index.
    def rendered_frame(index)
      rendered_frames[index]
    end

    # Iterates over the complete rendered frames.
    def each_rendered_frame
      return enum_for(:each_rendered_frame) unless block_given?

      rendered_frames.each { |canvas| yield canvas }
    end

    # Returns the original bytes for an unchanged plain PNG.
    #
    # Multi-frame animations and modified images use the normal encoder so
    # frame controls and pixel changes are serialized.
    def to_blob(constraints = {})
      return source_blob.dup if unchanged_plain_png?(constraints)

      super
    end

    # Writes the original bytes for an unchanged plain PNG, otherwise uses the
    # standard PNG/APNG encoder.
    def write(io, constraints = {})
      if unchanged_plain_png?(constraints)
        io.write(source_blob)
      else
        super
      end
    end

    private

    def unchanged_plain_png?(constraints)
      return false unless constraints.nil? || constraints == {}
      return false if source_blob.nil? || frames.any?
      return false unless pixels == source_pixels
      return false unless metadata == source_metadata

      true
    end

    public

    class << self
      # Decodes an APNG from a binary string.
      def from_blob(str)
        animation = from_datastream(AnimationDatastream.from_blob(str))
        animation.source_blob = str.dup
        animation
      end

      alias from_string from_blob

      # Decodes an APNG from a file.
      def from_file(filename)
        animation = from_datastream(AnimationDatastream.from_file(filename))
        animation.source_blob = File.binread(filename)
        animation
      end

      # Decodes an APNG from an IO-like object.
      def from_io(io)
        from_datastream(AnimationDatastream.from_io(io))
      end

      alias from_stream from_io

      # Reads an animation from a file path, IO object or binary string.
      def read(source)
        if source.respond_to?(:read)
          from_io(source)
        else
          path = source.respond_to?(:to_path) ? source.to_path : source
          if path.is_a?(String) && File.file?(path)
            from_file(path)
          else
            from_blob(source.to_s)
          end
        end
      end

      # Decodes an animation from a PNG or APNG datastream.
      #
      # For a plain PNG without acTL/fcTL chunks, the returned animation has
      # no frame array and can be encoded through the ordinary PNG path.
      def from_datastream(datastream)
        animation = super(datastream)
        animation.source_datastream = datastream
        animation.source_chunks = datastream.respond_to?(:ordered_chunks) ? datastream.ordered_chunks || [] : []
        animation.source_pixels = animation.pixels.dup
        animation.source_metadata = animation.metadata.is_a?(Hash) ? animation.metadata.dup : {}

        groups = frame_groups(animation.source_chunks)
        if groups.empty?
          animation.animated = false
          animation.frames = []
          animation.rendered_frames = []
          animation.num_plays = INFINITE_LOOP
          return animation
        end

        control_chunk = animation.source_chunks.find { |chunk| chunk.is_a?(Chunk::AnimationControl) }
        animation.animated = true
        animation.num_plays = control_chunk ? control_chunk.num_plays : INFINITE_LOOP
        animation.default_image_is_first_frame = groups.any? { |group| group[:image_data].any? }
        animation.frames = decode_frame_groups(groups, datastream)
        animation.render_composited_frames!

        if control_chunk && control_chunk.num_frames != animation.num_frames
          raise ExpectationFailed,
                "APNG acTL num_frames is #{control_chunk.num_frames}, but #{animation.num_frames} fcTL frames were found"
        end

        animation
      end

      private

      def frame_groups(chunks)
        groups = []
        current_group = nil

        chunks.each do |chunk|
          case chunk
          when Chunk::FrameControl
            current_group = { control: chunk, frame_data: [], image_data: [] }
            groups << current_group
          when Chunk::FrameData
            current_group[:frame_data] << chunk if current_group
          when Chunk::ImageData
            if current_group
              current_group[:image_data] << chunk
            end
          end
        end

        groups.sort_by { |group| group[:control].sequence_number }
      end

      def decode_frame_groups(groups, datastream)
        groups.map do |group|
          control = group[:control]
          pixel_stream = if group[:image_data].any?
            Chunk::ImageData.combine_chunks(group[:image_data])
          else
            Chunk::FrameData.combine_chunks(group[:frame_data])
          end

          header = datastream.header_chunk
          palette, transparent_color = decoding_context(datastream)
          region = Canvas.decode_png_pixelstream(
            pixel_stream,
            control.width,
            control.height,
            header.color,
            header.depth,
            header.interlace,
            palette,
            transparent_color
          )

          Frame.from_canvas(region, control_attributes(control))
        end
      end

      def decoding_context(datastream)
        header = datastream.header_chunk
        palette = nil
        transparent_color = nil

        case header.color
        when COLOR_INDEXED
          palette = Palette.from_chunks(datastream.palette_chunk, datastream.transparency_chunk)
        when COLOR_TRUECOLOR
          if datastream.transparency_chunk
            transparent_color = datastream.transparency_chunk.truecolor_entry(header.depth)
          end
        when COLOR_GRAYSCALE
          if datastream.transparency_chunk
            transparent_color = datastream.transparency_chunk.grayscale_entry(header.depth)
          end
        end

        [palette, transparent_color]
      end

      def control_attributes(control)
        {
          sequence_number: control.sequence_number,
          x_offset: control.x_offset,
          y_offset: control.y_offset,
          delay_num: control.delay_num,
          delay_den: control.delay_den,
          dispose_op: control.dispose_op,
          blend_op: control.blend_op
        }
      end
    end

    # Renders every raw frame region into a full-size output buffer and stores
    # each complete result on its frame and in {#rendered_frames}.
    def render_composited_frames!
      buffer = Canvas.new(width, height, Color::TRANSPARENT)
      @rendered_frames = []

      frames.each_with_index do |frame, index|
        apply_previous_disposal!(buffer, frames[index - 1]) if index.positive?

        validate_frame_region!(frame)
        frame.restore_image = if frame.dispose_op == DISPOSE_OP_PREVIOUS
          buffer.crop(frame.x_offset, frame.y_offset, frame.width, frame.height)
        end

        composite_frame!(buffer, frame)
        frame.composited_image = buffer.dup
        @rendered_frames << frame.composited_image
      end

      @rendered_frames
    end

    # Encodes the animation as an APNG datastream.
    #
    # Plain animations without frames use the ordinary ChunkyPNG PNG encoder,
    # so single-frame and transparent PNGs keep the established encoding path.
    def to_datastream(constraints = {})
      return super(constraints) if frames.empty?

      build_animation_datastream(constraints)
    end

    private

    def apply_previous_disposal!(buffer, previous_frame)
      return unless previous_frame

      case previous_frame.dispose_op
      when DISPOSE_OP_NONE
        # The buffer already contains the rendered previous frame.
      when DISPOSE_OP_BACKGROUND
        clear_frame_region!(buffer, previous_frame)
      when DISPOSE_OP_PREVIOUS
        if previous_frame.restore_image
          buffer.replace!(
            previous_frame.restore_image,
            previous_frame.x_offset,
            previous_frame.y_offset
          )
        else
          clear_frame_region!(buffer, previous_frame)
        end
      else
        raise NotSupported, "Unknown APNG disposal operation: #{previous_frame.dispose_op}"
      end
    end

    def clear_frame_region!(buffer, frame)
      clear = Canvas.new(frame.width, frame.height, Color::TRANSPARENT)
      buffer.replace!(clear, frame.x_offset, frame.y_offset)
    end

    def validate_frame_region!(frame)
      if frame.width <= 0 || frame.height <= 0
        raise ExpectationFailed, "APNG frame dimensions must be positive"
      end
      if frame.x_offset.negative? || frame.y_offset.negative?
        raise ExpectationFailed, "APNG frame offsets must be non-negative"
      end
      if frame.x_offset + frame.width > width || frame.y_offset + frame.height > height
        raise ExpectationFailed, "APNG frame region falls outside the canvas"
      end
    end

    def composite_frame!(buffer, frame)
      case frame.blend_op
      when BLEND_OP_SOURCE
        buffer.replace!(frame, frame.x_offset, frame.y_offset)
      when BLEND_OP_OVER
        buffer.compose!(frame, frame.x_offset, frame.y_offset)
      else
        raise NotSupported, "Unknown APNG blend operation: #{frame.blend_op}"
      end
    end

    def build_animation_datastream(constraints)
      encoding = determine_animation_encoding(constraints)
      datastream = AnimationDatastream.new
      datastream.header_chunk = Chunk::Header.new(
        width: width,
        height: height,
        color: encoding[:color_mode],
        depth: encoding[:bit_depth],
        interlace: encoding[:interlace]
      )

      shared_palette = configure_shared_palette!(datastream, encoding)

      animation_control = Chunk::AnimationControl.new(
        num_frames: frames.size,
        num_plays: num_plays || INFINITE_LOOP
      )
      datastream.animation_control_chunk = animation_control

      ordered_chunks = [datastream.header_chunk]
      append_source_ancillary_chunks!(ordered_chunks)
      append_metadata_chunks!(ordered_chunks)
      ordered_chunks << animation_control

      default_first_frame = default_image_is_first_frame && frames.first
      sequence_number = write_default_image!(
        datastream, ordered_chunks, encoding, shared_palette
      )
      frames_to_encode = default_first_frame ? frames[1..] : frames
      frames_to_encode.each do |frame|
        sequence_number = append_frame_chunks!(
          datastream, ordered_chunks, frame, sequence_number, encoding, shared_palette
        )
      end

      datastream.end_chunk = Chunk::End.new
      ordered_chunks << datastream.end_chunk
      datastream.ordered_chunks = ordered_chunks
      datastream.other_chunks = ordered_chunks.reject do |chunk|
        chunk.is_a?(Chunk::Header) || chunk.is_a?(Chunk::End) ||
          chunk.is_a?(Chunk::ImageData) || chunk.is_a?(Chunk::AnimationControl) ||
          chunk.is_a?(Chunk::FrameControl) || chunk.is_a?(Chunk::FrameData)
      end
      datastream
    end

    def determine_animation_encoding(constraints)
      encoding_input = constraints.is_a?(Hash) ? constraints.dup : constraints
      encoding = determine_png_encoding(encoding_input)

      # APNG frames must share one color type and palette. Decoded frames are
      # already RGBA canvases, so default to lossless 8-bit RGBA unless the caller
      # explicitly selects another encoding.
      explicit_color_mode = constraints.is_a?(Hash) && constraints.key?(:color_mode)
      unless explicit_color_mode
        encoding[:color_mode] = COLOR_TRUECOLOR_ALPHA
        encoding[:bit_depth] = 8
      end

      encoding[:bit_depth] ||= 8
      encoding[:interlace] ||= INTERLACING_NONE
      encoding[:filtering] ||= FILTER_NONE
      encoding[:compression] ||= Zlib::DEFAULT_COMPRESSION
      encoding
    end

    def configure_shared_palette!(datastream, encoding)
      return nil unless encoding[:color_mode] == COLOR_INDEXED

      all_pixels = pixels.dup
      frames.each { |frame| all_pixels.concat(frame.pixels) }
      palette = Palette.from_pixels(all_pixels)

      raise ExpectationFailed, "APNG animation uses more than 256 indexed colors" unless palette.indexable?

      encoding[:bit_depth] ||= palette.determine_bit_depth
      datastream.palette_chunk = palette.to_plte_chunk
      datastream.transparency_chunk = palette.to_trns_chunk unless palette.opaque?
      self.encoding_palette = palette
      frames.each { |frame| frame.encoding_palette = palette }
      palette
    end

    def append_source_ancillary_chunks!(ordered_chunks)
      source_chunks.each do |chunk|
        next if structural_source_chunk?(chunk)

        ordered_chunks << chunk
        if chunk.is_a?(Chunk::Physical)
          # Keep the conventional accessor in sync for datastream consumers.
          source_datastream.physical_chunk = chunk if source_datastream
        end
      end
    end

    def append_metadata_chunks!(ordered_chunks)
      return if source_chunks.any?
      return unless metadata.is_a?(Hash) && !metadata.empty?

      metadata_chunks.each { |chunk| ordered_chunks << chunk }
    end

    def structural_source_chunk?(chunk)
      chunk.is_a?(Chunk::Header) ||
        chunk.is_a?(Chunk::End) ||
        chunk.is_a?(Chunk::ImageData) ||
        chunk.is_a?(Chunk::Palette) ||
        chunk.is_a?(Chunk::Transparency) ||
        chunk.is_a?(Chunk::AnimationControl) ||
        chunk.is_a?(Chunk::FrameControl) ||
        chunk.is_a?(Chunk::FrameData)
    end

    def write_default_image!(datastream, ordered_chunks, encoding, palette)
      if default_image_is_first_frame && frames.first
        first_frame = frames.first
        control = first_frame.to_frame_control_chunk(0)
        datastream.frame_control_chunks << control
        ordered_chunks << control

        data_chunks = encode_canvas_data_chunks(first_frame, encoding, palette)
        datastream.data_chunks = data_chunks
        ordered_chunks.concat(data_chunks)
        return 1
      end

      data_chunks = encode_canvas_data_chunks(self, encoding, palette)
      datastream.data_chunks = data_chunks
      ordered_chunks.concat(data_chunks)
      0
    end

    def append_frame_chunks!(datastream, ordered_chunks, frame, sequence_number, encoding, palette)
      control = frame.to_frame_control_chunk(sequence_number)
      datastream.frame_control_chunks << control
      ordered_chunks << control

      next_sequence = sequence_number + 1
      data_chunks = encode_canvas_data_chunks(frame, encoding, palette)
      data_chunks.each do |data_chunk|
        frame_data = Chunk::FrameData.new(
          sequence_number: next_sequence,
          frame_data: data_chunk.content
        )
        datastream.frame_data_chunks << frame_data
        ordered_chunks << frame_data
        next_sequence += 1
      end

      next_sequence
    end

    def encode_canvas_data_chunks(canvas, encoding, palette)
      canvas.encoding_palette = palette if palette
      pixel_stream = canvas.encode_png_pixelstream(
        encoding[:color_mode],
        encoding[:bit_depth],
        encoding[:interlace],
        encoding[:filtering]
      )
      Chunk::ImageData.split_in_chunks(pixel_stream, encoding[:compression])
    end
  end

  # Convenience namespace and reader for Animated PNG files.
  #
  # This class is an {Animation} subclass, so all frame and rendering methods
  # are available directly. It also provides `ChunkyPNG::APNG.read` for paths,
  # IO objects and binary strings.
  class APNG < Animation
    Frame = ChunkyPNG::Frame
    Image = self

    class << self
      alias open read
      alias load read
    end
  end
end
