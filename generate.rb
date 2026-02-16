#!/usr/bin/env ruby
# frozen_string_literal: true

require "json"
require "fileutils"
require "open3"

SVG_PATH  = ARGV[0]
BG_COLOR  = ARGV[1] || "black"

unless SVG_PATH && File.exist?(SVG_PATH)
  warn "Usage: ruby generate.rb <input.svg> [bg_color]"
  warn "  bg_color defaults to black"
  exit 1
end

RSVG = `which rsvg-convert 2>/dev/null`.strip
if RSVG.empty?
  warn "Error: rsvg-convert not found. Install it with: brew install librsvg"
  exit 1
end

OUTPUT = "output"
BRAND  = "#{OUTPUT}/App Icon & Top Shelf Image.brandassets"

# --- tvOS icon size definitions ---

ICON_SIZES = {
  "App Icon - App Store" => { layers: true,  sizes: [{ w: 1280, h: 768, scale: 1 }] },
  "App Icon"             => { layers: true,  sizes: [{ w: 400,  h: 240, scale: 1 }] },
  "Top Shelf Image"      => { layers: false, sizes: [{ w: 1920, h: 720, scale: 1 },
                                                      { w: 3840, h: 1440, scale: 2 }] },
  "Top Shelf Image Wide" => { layers: false, sizes: [{ w: 2320, h: 720, scale: 1 },
                                                      { w: 4640, h: 1440, scale: 2 }] },
}

# --- helpers ---

def write_json(path, data)
  File.write(path, JSON.pretty_generate(data) + "\n")
end

def info_contents
  { "info" => { "version" => 1, "author" => "xcode" } }
end

def generate_png(dest, w, h)
  # Step 1: render SVG preserving aspect ratio (output may be smaller than w×h)
  tmp = "#{dest}.tmp.png"
  rsvg_cmd = [RSVG, SVG_PATH,
              "--width=#{w}", "--height=#{h}",
              "--keep-aspect-ratio",
              "--background-color=#{BG_COLOR}",
              "--format=png",
              "--output=#{tmp}"]
  _, err, status = Open3.capture3(*rsvg_cmd)
  unless status.success?
    warn "  ✗ rsvg-convert failed: #{err}"
    exit 1
  end

  # Step 2: center on exact target canvas with opaque background (tvOS requirement)
  magick_cmd = ["magick", tmp,
                "-background", BG_COLOR,
                "-gravity", "center",
                "-extent", "#{w}x#{h}",
                "-alpha", "remove",
                "-alpha", "off",
                dest]
  _, err, status = Open3.capture3(*magick_cmd)
  FileUtils.rm_f(tmp)
  unless status.success?
    warn "  ✗ magick failed: #{err}"
    exit 1
  end

  puts "  ✓ #{dest} (#{w}×#{h})"
end

def build_imageset(dir, name, sizes)
  FileUtils.mkdir_p(dir)
  images = sizes.map do |s|
    suffix = s[:scale] > 1 ? "@#{s[:scale]}x" : ""
    filename = "#{name}#{suffix}.png"
    generate_png("#{dir}/#{filename}", s[:w], s[:h])
    { "idiom" => "tv", "filename" => filename, "scale" => "#{s[:scale]}x" }
  end
  write_json("#{dir}/Contents.json", { "images" => images }.merge(info_contents))
end

def build_imagestacklayer(dir, name, sizes)
  FileUtils.mkdir_p(dir)
  write_json("#{dir}/Contents.json", info_contents)

  imageset_dir = "#{dir}/Content.imageset"
  if sizes
    build_imageset(imageset_dir, name, sizes)
  else
    FileUtils.mkdir_p(imageset_dir)
    write_json("#{imageset_dir}/Contents.json",
               { "images" => [{ "idiom" => "tv", "scale" => "1x" }] }.merge(info_contents))
  end
end

def build_imagestack(dir, name, sizes)
  FileUtils.mkdir_p(dir)

  layers = [
    { name: "Front",  generate: true  },
    { name: "Middle", generate: false },
    { name: "Back",   generate: true  },
  ]

  layer_entries = layers.map do |l|
    layer_dir = "#{dir}/#{l[:name]}.imagestacklayer"
    build_imagestacklayer(layer_dir, "#{name}-#{l[:name].downcase}", l[:generate] ? sizes : nil)
    { "filename" => "#{l[:name]}.imagestacklayer" }
  end

  write_json("#{dir}/Contents.json", { "layers" => layer_entries }.merge(info_contents))
end

# --- main ---

FileUtils.rm_rf(OUTPUT)
FileUtils.mkdir_p(BRAND)

puts "Generating tvOS icon assets from: #{SVG_PATH}\n\n"

brand_assets = []

ICON_SIZES.each do |name, spec|
  puts "#{name}:"

  if spec[:layers]
    stack_dir = "#{BRAND}/#{name}.imagestack"
    build_imagestack(stack_dir, name.downcase.tr(" ", "-"), spec[:sizes])
    brand_assets << {
      "size"     => "#{spec[:sizes][0][:w]}x#{spec[:sizes][0][:h]}",
      "idiom"    => "tv",
      "filename" => "#{name}.imagestack",
      "role"     => "primary-app-icon",
    }
  else
    imageset_dir = "#{BRAND}/#{name}.imageset"
    build_imageset(imageset_dir, name.downcase.tr(" ", "-"), spec[:sizes])
    role = name.include?("Wide") ? "top-shelf-image-wide" : "top-shelf-image"
    brand_assets << {
      "size"     => "#{spec[:sizes][0][:w]}x#{spec[:sizes][0][:h]}",
      "idiom"    => "tv",
      "filename" => "#{name}.imageset",
      "role"     => role,
    }
  end

  puts ""
end

write_json("#{BRAND}/Contents.json", { "assets" => brand_assets }.merge(info_contents))

puts "Done! Assets written to #{BRAND}/"
