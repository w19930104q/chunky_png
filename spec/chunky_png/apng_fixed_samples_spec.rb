# frozen-string-literal: true

require "spec_helper"
require "tempfile"

describe ChunkyPNG::Animation do
  let(:white) { ChunkyPNG::Color.rgba(255, 255, 255, 255) }
  let(:red) { ChunkyPNG::Color.rgba(255, 0, 0, 255) }
  let(:blue) { ChunkyPNG::Color.rgba(0, 0, 255, 255) }
  let(:magenta) { ChunkyPNG::Color.rgba(255, 0, 255, 255) }
  let(:green) { ChunkyPNG::Color.rgba(0, 255, 0, 255) }
  let(:yellow) { ChunkyPNG::Color.rgba(255, 255, 0, 255) }
  let(:semi_green) { ChunkyPNG::Color.rgba(0, 255, 0, 128) }
  let(:transparent) { ChunkyPNG::Color::TRANSPARENT }

  # The 8-bit OVER result of semi-transparent green over opaque white.
  let(:green_over_white) { 0x7fff7fff }

  def local_update_animation
    base = Array.new(16, white)
    base[0] = red   # (0, 0)
    base[15] = blue # (3, 3)

    animation = ChunkyPNG::Animation.from_frame(
      ChunkyPNG::Frame.new(4, 4, base, delay_num: 1, delay_den: 100)
    )
    animation.num_plays = 2

    animation.frames << ChunkyPNG::Frame.new(
      2, 2, Array.new(4, semi_green),
      x_offset: 1, y_offset: 1,
      delay_num: 2, delay_den: 100,
      dispose_op: ChunkyPNG::Animation::DISPOSE_OP_NONE,
      blend_op: ChunkyPNG::Animation::BLEND_OP_OVER
    )

    animation.frames << ChunkyPNG::Frame.new(
      2, 1, [magenta, magenta],
      x_offset: 2, y_offset: 2,
      delay_num: 3, delay_den: 100,
      dispose_op: ChunkyPNG::Animation::DISPOSE_OP_NONE,
      blend_op: ChunkyPNG::Animation::BLEND_OP_SOURCE
    )

    animation
  end

  def expected_local_frames
    [
      [red, white, white, white,
       white, white, white, white,
       white, white, white, white,
       white, white, white, blue],
      [red, white, white, white,
       white, green_over_white, green_over_white, white,
       white, green_over_white, green_over_white, white,
       white, white, white, blue],
      [red, white, white, white,
       white, green_over_white, green_over_white, white,
       white, green_over_white, magenta, magenta,
       white, white, white, blue]
    ]
  end

  def clear_restore_animation
    animation = ChunkyPNG::Animation.from_frame(
      ChunkyPNG::Frame.new(4, 4, Array.new(16, white), delay_num: 1, delay_den: 10)
    )
    animation.num_plays = 3

    animation.frames << ChunkyPNG::Frame.new(
      2, 2, Array.new(4, blue),
      x_offset: 1, y_offset: 1,
      delay_num: 1, delay_den: 10,
      dispose_op: ChunkyPNG::Animation::DISPOSE_OP_BACKGROUND,
      blend_op: ChunkyPNG::Animation::BLEND_OP_SOURCE
    )

    animation.frames << ChunkyPNG::Frame.new(
      1, 1, [red],
      x_offset: 1, y_offset: 1,
      delay_num: 1, delay_den: 10
    )

    animation.frames << ChunkyPNG::Frame.new(
      2, 2, Array.new(4, green),
      x_offset: 0, y_offset: 0,
      delay_num: 1, delay_den: 10,
      dispose_op: ChunkyPNG::Animation::DISPOSE_OP_PREVIOUS,
      blend_op: ChunkyPNG::Animation::BLEND_OP_SOURCE
    )

    animation.frames << ChunkyPNG::Frame.new(
      1, 1, [yellow],
      x_offset: 3, y_offset: 3,
      delay_num: 1, delay_den: 10
    )

    animation
  end

  def expected_clear_frames
    frame_one = Array.new(16, white)
    [5, 6, 9, 10].each { |index| frame_one[index] = blue }

    frame_two = Array.new(16, white)
    frame_two[5] = red
    [6, 9, 10].each { |index| frame_two[index] = transparent }

    frame_three = frame_two.dup
    [0, 1, 4, 5].each { |index| frame_three[index] = green }

    frame_four = frame_two.dup
    frame_four[15] = yellow

    [Array.new(16, white), frame_one, frame_two, frame_three, frame_four]
  end

  describe "APNG chunks" do
    it "round-trips acTL and fcTL fields with valid CRCs" do
      control = ChunkyPNG::Chunk::AnimationControl.new(num_frames: 4, num_plays: 0)
      stream = StringIO.new
      control.write(stream)
      stream.rewind

      parsed = ChunkyPNG::Chunk.read(stream)
      expect(parsed).to be_a(ChunkyPNG::Chunk::AnimationControl)
      expect(parsed.num_frames).to eq(4)
      expect(parsed.num_plays).to eq(0)

      frame_control = ChunkyPNG::Chunk::FrameControl.new(
        sequence_number: 7, width: 3, height: 2, x_offset: 1, y_offset: 4,
        delay_num: 2, delay_den: 100, dispose_op: 1, blend_op: 1
      )
      stream = StringIO.new
      frame_control.write(stream)
      stream.rewind

      parsed_frame = ChunkyPNG::Chunk.read(stream)
      expect(parsed_frame).to be_a(ChunkyPNG::Chunk::FrameControl)
      expect(parsed_frame.content.unpack("N5nnCC"))
        .to eq([7, 3, 2, 1, 4, 2, 100, 1, 1])
    end

    it "preserves legal zero delay numerators and denominators" do
      control = ChunkyPNG::Chunk::FrameControl.new(
        sequence_number: 0, width: 1, height: 1, x_offset: 0, y_offset: 0,
        delay_num: 0, delay_den: 0, dispose_op: 0, blend_op: 0
      )
      stream = StringIO.new
      control.write(stream)
      stream.rewind

      parsed = ChunkyPNG::Chunk.read(stream)
      expect(parsed.delay_num).to eq(0)
      expect(parsed.delay_den).to eq(0)
    end

    it "round-trips fdAT sequence numbers and compressed payloads" do
      frame_data = ChunkyPNG::Chunk::FrameData.new(
        sequence_number: 9, frame_data: Zlib::Deflate.deflate("pixel-data".b)
      )
      stream = StringIO.new
      frame_data.write(stream)
      stream.rewind

      parsed = ChunkyPNG::Chunk.read(stream)
      expect(parsed).to be_a(ChunkyPNG::Chunk::FrameData)
      expect(parsed.sequence_number).to eq(9)
      expect(Zlib::Inflate.inflate(parsed.frame_data)).to eq("pixel-data")
    end
  end

  describe "fixed local-update sample" do
    it "composites every frame from its region, offset and blend operation" do
      animation = local_update_animation
      reloaded = ChunkyPNG::Animation.from_blob(animation.to_blob)

      expect(reloaded.num_frames).to eq(3)
      expect(reloaded.num_plays).to eq(2)
      expect(reloaded.rendered_frames.map(&:pixels)).to eq(expected_local_frames)
    end

    it "preserves delays, loop count and chunk ordering after export and reload" do
      blob = local_update_animation.to_blob
      datastream = ChunkyPNG::AnimationDatastream.from_blob(blob)

      expect(datastream.ordered_chunks.map(&:type)).to eq(
        %w[IHDR acTL fcTL IDAT fcTL fdAT fcTL fdAT IEND]
      )
      expect(datastream.ordered_chunks.map { |chunk| chunk.sequence_number if chunk.respond_to?(:sequence_number) }.compact)
        .to eq([0, 1, 2, 3, 4])
      expect(datastream.animation_control_chunk.num_frames).to eq(3)
      expect(datastream.animation_control_chunk.num_plays).to eq(2)

      reloaded = ChunkyPNG::Animation.from_blob(blob)
      expect(reloaded.frames.map { |frame| [frame.delay_num, frame.delay_den] })
        .to eq([[1, 100], [2, 100], [3, 100]])
      expect(reloaded.frames.map(&:blend_op)).to eq([0, 1, 0])
      expect(reloaded.frames.map { |frame| [frame.x_offset, frame.y_offset] })
        .to eq([[0, 0], [1, 1], [2, 2]])
      expect(reloaded.rendered_frames.last.pixels).to eq(expected_local_frames.last)
    end

    it "reads the exported sample from a file and through ChunkyPNG::APNG" do
      blob = local_update_animation.to_blob

      Tempfile.create(["apng-local", ".png"]) do |file|
        file.binmode
        file.write(blob)
        file.flush

        animation = ChunkyPNG::APNG.from_file(file.path)
        expect(animation).to be_a(ChunkyPNG::APNG)
        expect(animation).to be_a(ChunkyPNG::Animation)
        expect(animation.rendered_frames.map(&:pixels)).to eq(expected_local_frames)

        reader = ChunkyPNG::APNG.read(file.path)
        expect(reader.rendered_frames.last.pixels).to eq(expected_local_frames.last)
      end
    end
  end

  describe "fixed clear-screen and restore sample" do
    it "applies BACKGROUND clearing and PREVIOUS restoration frame by frame" do
      animation = clear_restore_animation
      reloaded = ChunkyPNG::Animation.from_blob(animation.to_blob)

      expect(reloaded.num_plays).to eq(3)
      expect(reloaded.frames.map(&:dispose_op)).to eq([0, 1, 0, 2, 0])
      expect(reloaded.frames.map { |frame| [frame.delay_num, frame.delay_den] })
        .to eq(Array.new(5, [1, 10]))
      expect(reloaded.rendered_frames.map(&:pixels)).to eq(expected_clear_frames)
    end

    it "round-trips the clear sample through a file reload" do
      blob = clear_restore_animation.to_blob

      Tempfile.create(["apng-clear", ".png"]) do |file|
        file.binmode
        file.write(blob)
        file.flush

        reloaded = ChunkyPNG::Animation.from_file(file.path)
        expect(reloaded.rendered_frames.map(&:pixels)).to eq(expected_clear_frames)
        expect(reloaded.num_plays).to eq(3)
      end
    end
  end

  describe "APNG structure variants" do
    it "supports an IDAT default image that is not part of the animation" do
      animation = ChunkyPNG::Animation.new(2, 2, white, false)
      animation.frames << ChunkyPNG::Frame.new(
        1, 1, [red], x_offset: 1, y_offset: 1, delay_num: 1, delay_den: 100
      )

      blob = animation.to_blob
      datastream = ChunkyPNG::AnimationDatastream.from_blob(blob)
      expect(datastream.ordered_chunks.map(&:type)).to eq(%w[IHDR acTL IDAT fcTL fdAT IEND])

      reloaded = ChunkyPNG::Animation.from_blob(blob)
      expect(reloaded.default_image_is_first_frame).to eq(false)
      expect(reloaded.rendered_frames.first.pixels).to eq([transparent, transparent, transparent, red])
    end
  end

  describe "ordinary PNG compatibility" do
    it "keeps a single-frame indexed PNG on the standard PNG path" do
      path = resource_file("rect.png")
      original = ChunkyPNG::Canvas.from_file(path)

      animation = ChunkyPNG::Animation.from_file(path)
      expect(animation).to be_a(ChunkyPNG::Animation)
      expect(animation.num_frames).to eq(0)

      blob = animation.to_blob
      expect(blob).to eq(File.binread(path))
      datastream = ChunkyPNG::Datastream.from_blob(blob)
      expect(datastream.ordered_chunks.map(&:type)).not_to include("acTL", "fcTL", "fdAT")
      expect(ChunkyPNG::Canvas.from_blob(blob).pixels).to eq(original.pixels)

      Tempfile.create(["ordinary-save", ".png"]) do |file|
        animation.save(file.path)
        expect(File.binread(file.path)).to eq(File.binread(path))
      end
    end

    it "preserves RGBA transparency for an ordinary transparent PNG" do
      path = File.expand_path("../png_suite/basic/basi6a08.png", __dir__)
      original = ChunkyPNG::Canvas.from_file(path)

      animation = ChunkyPNG::APNG.from_file(path)
      expect(animation.num_frames).to eq(0)

      blob = animation.to_blob
      expect(blob).to eq(File.binread(path))
      datastream = ChunkyPNG::Datastream.from_blob(blob)
      expect(datastream.ordered_chunks.map(&:type)).not_to include("acTL", "fcTL", "fdAT")
      expect(ChunkyPNG::Canvas.from_blob(blob).pixels).to eq(original.pixels)
      expect(ChunkyPNG::Canvas.from_blob(blob).pixels.map { |color| ChunkyPNG::Color.a(color) })
        .to eq(original.pixels.map { |color| ChunkyPNG::Color.a(color) })
    end

    it "re-encodes an ordinary PNG after its pixels change" do
      path = resource_file("rect.png")
      animation = ChunkyPNG::APNG.from_file(path)
      original_blob = File.binread(path)

      animation[0, 0] = ChunkyPNG::Color::TRANSPARENT
      blob = animation.to_blob

      expect(blob).not_to eq(original_blob)
      expect(ChunkyPNG::Canvas.from_blob(blob).pixels).to eq(animation.pixels)
    end
  end

  describe ChunkyPNG::APNG do
    it "exposes the frame class and image alias" do
      expect(ChunkyPNG::APNG::Frame).to eq(ChunkyPNG::Frame)
      expect(ChunkyPNG::APNG::Image).to eq(ChunkyPNG::APNG)
      expect(ChunkyPNG::APNG.new(1, 1)).to be_a(ChunkyPNG::Animation)
    end
  end
end
