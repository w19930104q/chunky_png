# frozen-string-literal: true

module ChunkyPNG
  # A {Frame} is the encoded pixel region of one APNG frame.
  #
  # The frame's own canvas has exactly the dimensions stored in its fcTL
  # chunk. The +x_offset+ and +y_offset+ values place that region on the
  # full-size APNG canvas. The renderer uses +blend_op+ and +dispose_op+ to
  # produce the complete image visible while the frame is displayed.
  class Frame < Canvas
    # Dimensions are normally inherited from the canvas. Writers may assign
    # the same values back while initializing from an fcTL chunk.
    attr_writer :width, :height

    # Sequence number shared by the frame's fcTL and fdAT chunks.
    attr_accessor :sequence_number

    # Position of the frame region on the full animation canvas.
    attr_accessor :x_offset, :y_offset

    # Frame delay as +delay_num / delay_den+ seconds. A denominator of zero
    # is interpreted as 100 by the APNG specification.
    attr_accessor :delay_num, :delay_den

    # Disposal operation applied after this frame is displayed.
    attr_accessor :dispose_op

    # Blending operation used when rendering this frame.
    attr_accessor :blend_op

    # The complete full-canvas image produced after compositing this frame.
    # This is populated by {Animation#render_composited_frames!}.
    attr_accessor :composited_image

    # The full region contents saved before rendering a DISPOSE_OP_PREVIOUS
    # frame. This is internal rendering state.
    attr_accessor :restore_image

    # Initializes a new frame region.
    #
    # @param width [Integer] The frame region width.
    # @param height [Integer] The frame region height.
    # @param initial [Integer, Array<Integer>] The background color or pixel
    #   array for the region.
    # @param attributes [Hash] Frame control attributes such as +:x_offset+,
    #   +:y_offset+, +:delay_num+, +:delay_den+, +:dispose_op+ and
    #   +:blend_op+.
    def initialize(width, height, initial = Color::TRANSPARENT, attributes = {})
      super(width, height, initial)

      @sequence_number = 0
      @x_offset        = 0
      @y_offset        = 0
      @delay_num       = 1
      @delay_den       = 100
      @dispose_op      = Animation::DISPOSE_OP_NONE
      @blend_op        = Animation::BLEND_OP_SOURCE

      attributes.each { |name, value| send("#{name}=", value) }
    end

    # Builds a frame from an existing canvas.
    # @param canvas [ChunkyPNG::Canvas] The frame region pixels.
    # @param attributes [Hash] Frame control attributes.
    # @return [ChunkyPNG::Frame]
    def self.from_canvas(canvas, attributes = {})
      new(canvas.width, canvas.height, canvas.pixels.dup, attributes)
    end

    # Builds a frame from a single-frame PNG file.
    def self.from_file(filename, attributes = {})
      from_canvas(Canvas.from_file(filename), attributes)
    end

    # Builds a frame from a PNG datastream.
    def self.from_datastream(datastream, attributes = {})
      from_canvas(Canvas.from_datastream(datastream), attributes)
    end

    # Builds a frame from an fcTL control chunk and its IDAT or fdAT chunks.
    #
    # @param control [ChunkyPNG::Chunk::FrameControl] The frame control chunk.
    # @param data_chunks [Array<ChunkyPNG::Chunk::Base>] IDAT or fdAT chunks
    #   containing the frame's compressed pixel stream.
    # @param datastream [ChunkyPNG::Datastream] The parent PNG datastream, used
    #   for color mode, bit depth, interlacing and palette information.
    # @return [ChunkyPNG::Frame]
    def self.from_chunks(control, data_chunks, datastream)
      header = datastream.header_chunk
      palette, transparent_color = decoding_context(datastream)

      if data_chunks.empty?
        return new(
          control.width,
          control.height,
          Color::TRANSPARENT,
          control_attributes(control)
        )
      end

      pixel_stream = if data_chunks.first.is_a?(Chunk::FrameData)
        Chunk::FrameData.combine_chunks(data_chunks)
      else
        Chunk::ImageData.combine_chunks(data_chunks)
      end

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

      from_canvas(region, control_attributes(control))
    end

    # @return [Integer] The x offset, using the common +x+ accessor name.
    def x
      x_offset
    end

    # @return [Integer] The y offset, using the common +y+ accessor name.
    def y
      y_offset
    end

    # @return [Rational] The frame delay in seconds.
    def delay
      denominator = delay_den.to_i.zero? ? 100 : delay_den.to_i
      Rational(delay_num.to_i, denominator)
    end

    # @return [Float] The frame delay in seconds.
    def delay_seconds
      delay.to_f
    end

    # @return [Integer] The frame delay in whole milliseconds.
    def delay_ms
      (delay_seconds * 1000).round
    end

    # Returns the complete composited canvas for this frame after APNG rendering.
    # @return [ChunkyPNG::Canvas, nil]
    def rendered_image
      @composited_image
    end

    # The raw region canvas represented by this frame.
    # @return [ChunkyPNG::Frame]
    def raw_image
      self
    end

    alias region_canvas raw_image

    # Returns the complete full-canvas image when rendering state is available.
    # Before an animation is rendered, this returns the raw region itself.
    # @return [ChunkyPNG::Canvas]
    def image
      @composited_image || self
    end

    # @return [ChunkyPNG::Canvas, nil] The complete rendered frame canvas.
    def full_image
      @composited_image
    end

    alias complete_image full_image

    # Builds the fcTL chunk for this frame.
    # @param sequence_number [Integer, nil] Optional sequence number to assign.
    # @return [ChunkyPNG::Chunk::FrameControl]
    def to_frame_control_chunk(sequence_number = nil)
      @sequence_number = sequence_number unless sequence_number.nil?

      Chunk::FrameControl.new(
        sequence_number: @sequence_number,
        width: width,
        height: height,
        x_offset: x_offset,
        y_offset: y_offset,
        delay_num: delay_num,
        delay_den: delay_den,
        dispose_op: dispose_op,
        blend_op: blend_op
      )
    end

    # Encodes this frame's filtered pixel stream and splits its compressed
    # data into IDAT-compatible chunks.
    # @param constraints [Hash, Symbol] PNG encoding constraints.
    # @return [Array<ChunkyPNG::Chunk::ImageData>]
    def encoded_data_chunks(constraints = {})
      encoding = determine_png_encoding(constraints)
      pixel_stream = encode_png_pixelstream(
        encoding[:color_mode],
        encoding[:bit_depth],
        encoding[:interlace],
        encoding[:filtering]
      )
      Chunk::ImageData.split_in_chunks(pixel_stream, encoding[:compression])
    end

    # Builds fdAT chunks for this frame. Sequence numbers are assigned after
    # the frame's fcTL sequence number.
    # @param constraints [Hash, Symbol] PNG encoding constraints.
    # @return [Array<ChunkyPNG::Chunk::FrameData>]
    def to_frame_data_chunks(constraints = {})
      encoded_data_chunks(constraints).map.with_index do |data_chunk, index|
        sequence = @sequence_number.zero? ? index : @sequence_number + index + 1
        Chunk::FrameData.new(sequence_number: sequence, frame_data: data_chunk.content)
      end
    end

    alias to_frame_data_chunk to_frame_data_chunks

    # Returns the fcTL and fdAT chunks for this frame.
    def to_chunks(sequence_number = nil, constraints = {})
      [to_frame_control_chunk(sequence_number), *to_frame_data_chunks(constraints)]
    end

    private

    def self.decoding_context(datastream)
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

    def self.control_attributes(control)
      {
        sequence_number: control.sequence_number,
        width: control.width,
        height: control.height,
        x_offset: control.x_offset,
        y_offset: control.y_offset,
        delay_num: control.delay_num,
        delay_den: control.delay_den,
        dispose_op: control.dispose_op,
        blend_op: control.blend_op
      }
    end
  end
end
