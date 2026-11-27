#!/usr/bin/env ruby
# frozen_string_literal: true

project = File.read(File.expand_path("../Qeditor.xcodeproj/project.pbxproj", __dir__))
changelog = File.read(File.expand_path("../CHANGELOG.md", __dir__))
overview = File.read(File.expand_path("../PRODUCT_OVERVIEW.md", __dir__))
info = File.read(File.expand_path("../Qeditor/Info.plist", __dir__))

versions = project.scan(/MARKETING_VERSION = "([^"]+)";/).flatten.uniq
abort("version_consistency: expected one project version, got #{versions.inspect}") unless versions.length == 1

version = versions.first
checks = {
  "CHANGELOG" => changelog.include?("## [#{version}]"),
  "PRODUCT_OVERVIEW" => overview.include?("v#{version}"),
  "Sparkle feed" => info.include?("app_id=qeditor&amp;platform=macos&amp;channel=stable"),
  "Bundle identity" => project.include?("PRODUCT_BUNDLE_IDENTIFIER = im.some.qeditor;"),
  "Application product name" => project.scan(/^\s*PRODUCT_NAME = MuseEditor;$/).length == 2,
}

failures = checks.reject { |_name, passed| passed }.keys
abort("version_consistency: failed #{failures.join(', ')}") unless failures.empty?

puts "version_consistency: pass version=#{version} checks=#{checks.length}"
