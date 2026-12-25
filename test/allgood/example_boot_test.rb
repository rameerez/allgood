# frozen_string_literal: true

require_relative "../test_helper"
require "open-uri"

class ExampleBootTest < Minitest::Test
  def test_registering_the_example_needs_no_remote_photo_or_image_library
    config = Allgood::Configuration.new
    example = File.expand_path("../../examples/allgood.rb", __dir__)

    URI.stub(:open, ->(*) { raise "network access while registering checks" }) do
      config.instance_eval(File.read(example), example)
    end

    names = config.checks.map { |check| check[:name] }
    assert_includes names, "Vips can perform operations on images"
    assert_includes names, "ImageProcessing can perform operations on images"
    assert_includes names, "ActiveStorage can store images, retrieve them, and purge them"
  end
end
