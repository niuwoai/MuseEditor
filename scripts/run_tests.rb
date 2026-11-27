#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"

root = File.expand_path("..", __dir__)
report_dir = File.join(root, "build")
derived_data = File.join(report_dir, "DerivedData")
command = [
  "xcodebuild", "test",
  "-project", File.join(root, "Qeditor.xcodeproj"),
  "-scheme", "QeditorUnitTests",
  "-destination", "platform=macOS",
  "-derivedDataPath", derived_data,
  "CODE_SIGNING_ALLOWED=NO",
  "CODE_SIGNING_REQUIRED=NO",
]

started_at = Time.now
stdout, stderr, status = Open3.capture3(*command, chdir: root)
duration = Time.now - started_at
output = stdout + stderr
puts output

FileUtils.mkdir_p(report_dir)
summary = {
  status: status.success? ? "passed" : "failed",
  exit_code: status.exitstatus,
  duration_seconds: duration.round(2),
  command: command,
}
File.write(File.join(report_dir, "test-report.json"), JSON.pretty_generate(summary) + "\n")
File.write(
  File.join(report_dir, "test-report.md"),
  "# MuseEditor Test Report\n\n- Status: **#{summary[:status]}**\n- Exit code: `#{summary[:exit_code]}`\n- Duration: `#{summary[:duration_seconds]}s`\n"
)

exit status.exitstatus
