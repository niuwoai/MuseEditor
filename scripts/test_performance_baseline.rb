#!/usr/bin/env ruby
# frozen_string_literal: true

require "minitest/autorun"
require "minitest/mock"
require "stringio"
require "tmpdir"
require_relative "run_performance_baseline"

class PerformanceBaselineTest < Minitest::Test
  def utf8_read(path)
    File.read(path, encoding: "UTF-8")
  end

  def result(id: "text.search", samples: [1.0, 2.0, 3.0])
    { "id" => id, "input_utf16" => 2048, "input_lines" => 64,
      "samples_ms" => samples, "checksum" => 12 }
  end

  def parse(values = [result], complete: 1, success: true)
    parser = PerformanceBaseline::Parser.new
    parser.consume("normal xcode output\n")
    values.each { |value| parser.consume("QEDITOR_PERF_RESULT #{JSON.generate(value)}\n") }
    parser.consume("QEDITOR_PERF_COMPLETE #{JSON.generate('case_count' => complete)}\n") unless complete.nil?
    parser.finish(exit_success: success)
  end

  def report
    { "status" => "passed", "schema_version" => PerformanceBaseline::SCHEMA_VERSION,
      "measurement" => PerformanceBaseline::MEASUREMENT, "sampling" => PerformanceBaseline::SAMPLING.dup,
      "configuration" => "Release", "environment" => {
        "macos" => "15.0", "architecture" => "arm64", "cpu_model" => "Test CPU", "cpu_cores" => 8,
        "physical_memory_bytes" => 16_000_000_000, "xcode" => "Xcode test\nBuild version test"
      }, "cases" => [result(samples: [1.0, 2.0, 3.0] * 3)] }
  end

  def test_complete_success_retains_raw_samples_and_statistics
    actual = parse
    assert_equal "passed", actual["status"]
    assert_empty actual["errors"]
    assert_equal [1.0, 2.0, 3.0], actual["cases"].first["samples_ms"]
    assert_equal 3, actual["cases"].first["sample_count"]
    assert_equal 2.0, actual["cases"].first["median_ms"]
    assert_equal 3.0, actual["cases"].first["p95_ms"]
  end

  def test_nonzero_exit_fails_despite_complete_results
    actual = parse(success: false)
    assert_equal "failed", actual["status"]
    assert_includes actual["errors"], "xcodebuild 未成功退出"
  end

  def test_absent_completion_empty_results_and_mismatched_count_fail
    [[[], nil], [[], 0], [[result], nil], [[result], 2]].each do |values, count|
      assert_equal "failed", parse(values, complete: count)["status"]
    end
  end

  def test_duplicate_ids_fail
    actual = parse([result, result], complete: 2)
    assert_equal "failed", actual["status"]
    assert actual["errors"].any? { |error| error.include?("重复案例") }
  end

  def test_distinct_cases_pass
    assert_equal "passed", parse([result, result(id: "text.layout")], complete: 2)["status"]
  end

  def test_invalid_fields_fail
    replacements = [
      ["id", ""], ["id", "  "], ["id", 1], ["input_utf16", -1], ["input_utf16", 2.5],
      ["input_lines", "64"], ["input_lines", nil], ["checksum", 1.2],
      ["samples_ms", []], ["samples_ms", [-0.1]], ["samples_ms", ["1.0"]],
      ["samples_ms", [nil]], ["samples_ms", [true]], ["samples_ms", nil]
    ]
    replacements.each do |key, value|
      assert_equal "failed", parse([result.merge(key => value)])["status"], "accepted #{key}=#{value.inspect}"
    end
    assert_equal "failed", parse([[]])["status"]
    result.keys.each do |key|
      missing = result.reject { |field, _value| field == key }
      assert_equal "failed", parse([missing])["status"], "accepted absent #{key}"
    end
  end

  def test_nonfinite_samples_rejected_directly_and_in_json
    [Float::INFINITY, -Float::INFINITY, Float::NAN].each do |number|
      assert_raises(PerformanceBaseline::InvalidResult) do
        PerformanceBaseline.validate_case(result(samples: [number]))
      end
    end
    parser = PerformanceBaseline::Parser.new
    parser.consume('QEDITOR_PERF_RESULT {"id":"infinite","input_utf16":1,"input_lines":1,"checksum":1,"samples_ms":[1e999]}')
    parser.consume('QEDITOR_PERF_COMPLETE {"case_count":1}')
    assert_equal "failed", parser.finish(exit_success: true)["status"]
  end

  def test_malformed_markers_and_duplicate_completion_fail
    ["QEDITOR_PERF_RESULT {", "QEDITOR_PERF_COMPLETE {", "QEDITOR_PERF_RESULT", "QEDITOR_PERF_RESULTbad {}"].each do |bad|
      parser = PerformanceBaseline::Parser.new
      parser.consume(bad)
      parser.consume("QEDITOR_PERF_RESULT #{JSON.generate(result)}")
      parser.consume('QEDITOR_PERF_COMPLETE {"case_count":1}')
      assert_equal "failed", parser.finish(exit_success: true)["status"], bad
    end
    parser = PerformanceBaseline::Parser.new
    parser.consume("QEDITOR_PERF_RESULT #{JSON.generate(result)}")
    2.times { parser.consume('QEDITOR_PERF_COMPLETE {"case_count":1}') }
    assert_equal "failed", parser.finish(exit_success: true)["status"]
  end

  def test_results_after_completion_fail
    parser = PerformanceBaseline::Parser.new
    parser.consume('QEDITOR_PERF_COMPLETE {"case_count":1}')
    parser.consume("QEDITOR_PERF_RESULT #{JSON.generate(result)}")
    assert_equal "failed", parser.finish(exit_success: true)["status"]
  end

  def test_invalid_completion_fields_fail
    [nil, [], {}, { "case_count" => 0 }, { "case_count" => -1 }, { "case_count" => 1.0 }].each do |value|
      parser = PerformanceBaseline::Parser.new
      parser.consume("QEDITOR_PERF_RESULT #{JSON.generate(result)}")
      parser.consume("QEDITOR_PERF_COMPLETE #{JSON.generate(value)}")
      assert_equal "failed", parser.finish(exit_success: true)["status"]
    end
  end

  def test_odd_and_even_median_and_extrema
    odd = PerformanceBaseline.statistics([9, 1, 5])
    assert_equal 5, odd["median_ms"]
    assert_equal 1, odd["min_ms"]
    assert_equal 9, odd["max_ms"]
    assert_equal 3.5, PerformanceBaseline.statistics([6, 1, 4, 3])["median_ms"]
    assert_equal 0, PerformanceBaseline.statistics([0])["median_ms"]
  end

  def test_p95_is_nearest_rank_not_interpolated
    assert_equal 19, PerformanceBaseline.statistics((1..20).to_a.reverse)["p95_ms"]
    assert_equal 20, PerformanceBaseline.statistics((1..21).to_a)["p95_ms"]
    assert_equal 2, PerformanceBaseline.statistics([1, 2])["p95_ms"]
  end

  def test_compare_recomputes_medians_and_has_no_threshold
    current = report
    current["cases"] = [result(samples: [2, 4, 6] * 3).merge("median_ms" => -100)]
    comparison = PerformanceBaseline.compare(current, report)
    assert_equal "comparable", comparison["status"]
    assert_nil comparison["regression_threshold"]
    assert_equal 2.0, comparison["cases"].first["delta_ms"]
    assert_equal 100.0, comparison["cases"].first["delta_percent"]
  end

  def test_zero_previous_median_does_not_divide_by_zero
    previous = report
    previous["cases"] = [result(samples: [0, 0, 0] * 3)]
    comparison = PerformanceBaseline.compare(report, previous)
    assert_equal "comparable", comparison["status"]
    assert_nil comparison["cases"].first["delta_percent"]
  end

  def test_incompatible_platform_and_missing_platform_fields
    PerformanceBaseline::PLATFORM_KEYS.each do |key|
      previous = report
      previous["environment"][key] = "different"
      assert_equal "incompatible", PerformanceBaseline.compare(report, previous)["status"], key
      previous["environment"].delete(key)
      assert_equal "incompatible", PerformanceBaseline.compare(report, previous)["status"], key
    end
  end

  def test_compare_rejects_two_equally_truncated_reports
    current = report
    previous = report
    [current, previous].each { |value| value["cases"] = [result(samples: [1, 2, 3])] }
    comparison = PerformanceBaseline.compare(current, previous)
    assert_equal "incompatible", comparison["status"]
    assert comparison["reasons"].any? { |reason| reason.include?("样本数必须为 9") }
  end

  def test_incompatible_cases_sampling_schema_and_configuration
    changes = [
      ->(value) { value["status"] = "failed" },
      ->(value) { value["schema_version"] = 999 },
      ->(value) { value["measurement"] = "end_to_end" },
      ->(value) { value["configuration"] = "Debug" },
      ->(value) { value["sampling"]["percentile"] = "interpolated" },
      ->(value) { value["cases"] = [] },
      ->(value) { value["cases"] << result(id: "extra") },
      ->(value) { value["cases"] << result },
      ->(value) { value["cases"].first["input_utf16"] += 1 },
      ->(value) { value["cases"].first["input_lines"] += 1 },
      ->(value) { value["cases"].first["checksum"] += 1 },
      ->(value) { value["cases"].first["samples_ms"] = [1] },
      ->(value) { value["cases"].first.delete("samples_ms") }
    ]
    changes.each_with_index do |change, index|
      previous = report
      change.call(previous)
      comparison = PerformanceBaseline.compare(report, previous)
      assert_equal "incompatible", comparison["status"], "change #{index}"
      refute_empty comparison["reasons"]
    end
    assert_equal "incompatible", PerformanceBaseline.compare(report, [])["status"]
  end

  def test_malformed_environment_is_explicitly_incompatible
    [nil, [], "invalid"].each do |environment|
      previous = report.merge("environment" => environment)
      assert_equal "incompatible", PerformanceBaseline.compare(report, previous)["status"]
    end
  end

  # All runner tests replace process creation and metadata collection. No Xcode
  # command, git command, platform probe, or actual compilation is executed.
  def fake_run(root, success: true, lines: nil, args: [])
    lines ||= "QEDITOR_PERF_RESULT #{JSON.generate(result(samples: (1..9).to_a))}\nQEDITOR_PERF_COMPLETE {\"case_count\":1}\n"
    process_status = Struct.new(:success?, :exitstatus, :signaled?).new(success, success ? 0 : 65, false)
    wait = Struct.new(:value).new(process_status)
    metadata = report.slice("environment").merge("version" => "1.0.0-rc1", "git" => { "commit" => "test", "dirty" => true })
    invocation = lambda do |*command, **keywords, &block|
      assert_equal "xcodebuild", command.first
      assert_equal root, keywords[:chdir]
      block.call(StringIO.new, StringIO.new(lines), wait)
    end
    exit_code = nil
    PerformanceBaseline.stub(:metadata, metadata) do
      Open3.stub(:popen2e, invocation) do
        capture_io { exit_code = PerformanceBaseline.run(args, root: root) }
      end
    end
    directory = Dir.glob(File.join(root, "build", "performance", "*")).max_by { |path| File.mtime(path) }
    [exit_code, directory, JSON.parse(utf8_read(File.join(directory, "report.json")))]
  end

  def test_runner_writes_both_reports_log_and_independent_run_directories
    Dir.mktmpdir("qeditor-baseline-test") do |root|
      code, first_directory, first = fake_run(root)
      assert_equal 0, code
      assert_equal "passed", first["status"]
      assert_equal "1.0.0-rc1", first["version"]
      assert utf8_read(File.join(first_directory, "build.log")).include?("QEDITOR_PERF_COMPLETE")
      assert utf8_read(File.join(first_directory, "report.md")).include?("text.search")
      assert_equal "Baseline.xcresult", first["artifacts"]["result_bundle"]
      assert_match(/\d{8}T\d{12}Z-[0-9a-f]{8}\z/, first_directory)
      code, second_directory, = fake_run(root)
      assert_equal 0, code
      refute_equal first_directory, second_directory
      assert_equal 2, Dir.glob(File.join(root, "build", "performance", "*")).length
    end
  end

  def test_runner_failure_still_writes_both_reports
    Dir.mktmpdir("qeditor-baseline-test") do |root|
      code, directory, value = fake_run(root, success: false)
      assert_equal 1, code
      assert_equal "failed", value["status"]
      assert_equal 65, value["exit_code"]
      assert File.file?(File.join(directory, "report.md"))
      code, _directory, value = fake_run(root, lines: "No performance results\n")
      assert_equal 1, code
      assert_equal "failed", value["status"]
      refute_empty value["errors"]
    end
  end

  def test_runner_compare_incompatible_and_valid_previous_reports
    Dir.mktmpdir("qeditor-baseline-test") do |root|
      _code, directory, = fake_run(root)
      previous_path = File.join(directory, "report.json")
      code, _directory, value = fake_run(root, args: ["--compare", previous_path])
      assert_equal 0, code
      assert_equal "comparable", value["comparison"]["status"]
      previous = JSON.parse(utf8_read(previous_path))
      previous["cases"] = []
      File.write(previous_path, JSON.generate(previous))
      code, _directory, value = fake_run(root, args: ["--compare", previous_path])
      assert_equal 1, code
      assert_equal "failed", value["status"]
      assert_equal "incompatible", value["comparison"]["status"]
      code, _directory, value = fake_run(root, args: ["--compare", File.join(root, "missing.json")])
      assert_equal 1, code
      assert_equal "failed", value["status"]
      assert value["errors"].any? { |error| error.include?("ENOENT") }
    end
  end

  def test_utf8_case_ids_and_historical_reports_work_with_ascii_locale
    Dir.mktmpdir("qeditor-baseline-test") do |root|
      lines = "QEDITOR_PERF_RESULT #{JSON.generate(result(id: '文本搜索', samples: (1..9).to_a))}\nQEDITOR_PERF_COMPLETE {\"case_count\":1}\n"
      code, directory, value = fake_run(root, lines: lines)
      assert_equal 0, code
      assert_equal "文本搜索", value["cases"].first["id"]
      code, _directory, value = fake_run(root, lines: lines, args: ["--compare", File.join(directory, "report.json")])
      assert_equal 0, code
      assert_equal "comparable", value["comparison"]["status"]
    end
  end

  def test_spawn_failure_keeps_partial_log_and_failed_reports
    Dir.mktmpdir("qeditor-baseline-test") do |root|
      failing_process = ->(*_args, **_keywords) { raise Errno::ENOENT, "simulated executable" }
      PerformanceBaseline.stub(:metadata, {}) do
        Open3.stub(:popen2e, failing_process) do
          capture_io { assert_equal 1, PerformanceBaseline.run([], root: root) }
        end
      end
      directory = Dir.glob(File.join(root, "build", "performance", "*")).first
      value = JSON.parse(utf8_read(File.join(directory, "report.json")))
      assert_equal "failed", value["status"]
      assert File.file?(File.join(directory, "build.log"))
      assert File.file?(File.join(directory, "report.md"))
    end
  end

  def test_command_uses_argument_array_and_required_release_settings
    command = PerformanceBaseline.command("/tmp/project with spaces", "/tmp/run directory")
    assert_equal ["xcodebuild", "test"], command.first(2)
    assert_includes command, "/tmp/project with spaces/Qeditor.xcodeproj"
    assert_includes command, "/tmp/run directory/Baseline.xcresult"
    assert_includes command, "/tmp/project with spaces/build/DerivedData"
    %w[ENABLE_TESTABILITY=YES ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO].each do |setting|
      assert_includes command, setting
    end
    assert_equal "Release", command[command.index("-configuration") + 1]
    assert_equal "NO", command[command.index("-parallel-testing-enabled") + 1]
  end

  def fake_process(success: true, samples: (1..9).to_a, completion: true)
    lambda do |*arguments, **keywords, &block|
      assert_equal "xcodebuild", arguments.first
      assert keywords.key?(:chdir)
      output = "build started\nQEDITOR_PERF_RESULT #{JSON.generate(result(samples: samples))}\n"
      output += "QEDITOR_PERF_COMPLETE #{JSON.generate('case_count' => 1)}\n" if completion
      status = Object.new
      status.define_singleton_method(:exitstatus) { success ? 0 : 65 }
      status.define_singleton_method(:success?) { success }
      status.define_singleton_method(:signaled?) { false }
      wait = Object.new
      wait.define_singleton_method(:value) { status }
      block.call(StringIO.new, StringIO.new(output), wait)
    end
  end

  def run_fake(root, arguments: [], **process_options)
    code = nil
    metadata = { "version" => "1.0.0-rc1", "git" => { "commit" => "abc123", "dirty" => true },
                 "environment" => report["environment"] }
    PerformanceBaseline.stub(:metadata, metadata) do
      Open3.stub(:popen2e, fake_process(**process_options)) do
        capture_io { code = PerformanceBaseline.run(arguments, root: root) }
      end
    end
    directories = Dir.glob(File.join(root, "build", "performance", "*"))
    [code, directories]
  end

  def test_runner_writes_separate_reports_and_streamed_log_without_xcode
    Dir.mktmpdir("qeditor-perf-test") do |root|
      code, directories = run_fake(root)
      assert_equal 0, code
      assert_equal 1, directories.length
      directory = directories.first
      value = JSON.parse(utf8_read(File.join(directory, "report.json")))
      assert_equal "passed", value["status"]
      assert_equal 9, value["cases"].first["sample_count"]
      assert_equal 2, value["sampling"]["warmup_iterations"]
      assert_equal "Release", value["configuration"]
      assert_includes value["command"], "SWIFT_OPTIMIZATION_LEVEL=-O"
      assert_includes utf8_read(File.join(directory, "build.log")), "QEDITOR_PERF_COMPLETE"
      assert File.file?(File.join(directory, "report.md"))
      _, second_directories = run_fake(root)
      assert_equal 2, second_directories.length
    end
  end

  def test_runner_failure_paths_write_failed_reports
    [{ success: false }, { completion: false }, { samples: [1, 2, 3] }].each do |options|
      Dir.mktmpdir("qeditor-perf-failure") do |root|
        code, directories = run_fake(root, **options)
        assert_equal 1, code
        value = JSON.parse(utf8_read(File.join(directories.first, "report.json")))
        assert_equal "failed", value["status"]
        refute_empty value["errors"]
        assert File.file?(File.join(directories.first, "build.log"))
        assert File.file?(File.join(directories.first, "report.md"))
      end
    end
  end

  def test_runner_compare_and_missing_previous_report
    Dir.mktmpdir("qeditor-perf-compare") do |root|
      _, directories = run_fake(root)
      previous = File.join(directories.first, "report.json")
      code, all = run_fake(root, arguments: ["--compare", previous])
      assert_equal 0, code
      current = (all - directories).first
      value = JSON.parse(utf8_read(File.join(current, "report.json")))
      assert_equal "comparable", value["comparison"]["status"]
      assert_equal 0, value["comparison"]["cases"].first["delta_ms"]
      code, all_after_failure = run_fake(root, arguments: ["--compare", File.join(root, "absent.json")])
      assert_equal 1, code
      failed_directory = (all_after_failure - all).first
      failed = JSON.parse(utf8_read(File.join(failed_directory, "report.json")))
      assert_equal "failed", failed["status"]
      refute_empty failed["errors"]
    end
  end

  def test_malformed_environment_is_incompatible
    [nil, [], "malformed"].each do |environment|
      previous = report.merge("environment" => environment)
      assert_equal "incompatible", PerformanceBaseline.compare(report, previous)["status"]
    end
  end

  def test_markdown_includes_measurement_limitation_and_comparison_failure
    value = report.merge("errors" => ["failed example"], "started_at" => "2026-01-01T00:00:00Z")
    value["cases"] = parse["cases"]
    value["comparison"] = { "status" => "incompatible", "reasons" => ["案例缺失"], "cases" => [] }
    text = PerformanceBaseline.markdown(value)
    assert_includes text, PerformanceBaseline::LIMITATION
    assert_includes text, "nearest-rank"
    assert_includes text, "incompatible"
    assert_includes text, "案例缺失"
    assert_includes text, "failed example"
  end
end
