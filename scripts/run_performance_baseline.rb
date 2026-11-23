#!/usr/bin/env ruby
# frozen_string_literal: true

require "fileutils"
require "json"
require "open3"
require "optparse"
require "securerandom"
require "time"

# Requiring this file only loads parsing/statistics helpers; it never starts Xcode.
module PerformanceBaseline
  SCHEMA_VERSION = 1
  RESULT_MARKER = "QEDITOR_PERF_RESULT"
  COMPLETE_MARKER = "QEDITOR_PERF_COMPLETE"
  MEASUREMENT = "in_process_production_components"
  WARMUP_ITERATIONS = 2
  MEASUREMENT_ITERATIONS = 9
  SAMPLING = { "unit" => "ms", "percentile" => "nearest-rank", "clock" => "XCTest producer",
               "warmup_iterations" => WARMUP_ITERATIONS, "measurement_iterations" => MEASUREMENT_ITERATIONS }.freeze
  LIMITATION = "测试会启动 XCTest 应用宿主；测量为进程内生产函数/组件基线，不等于完整交互采样或端到端输入延迟。"
  PLATFORM_KEYS = %w[macos architecture cpu_model cpu_cores physical_memory_bytes xcode].freeze

  class InvalidResult < StandardError; end

  def self.validate_case(value)
    raise InvalidResult, "案例必须为 JSON 对象" unless value.is_a?(Hash)
    id = value["id"]
    raise InvalidResult, "id 必须为非空字符串" unless id.is_a?(String) && !id.strip.empty?
    %w[input_utf16 input_lines].each do |key|
      raise InvalidResult, "#{id}: #{key} 必须为非负整数" unless value[key].is_a?(Integer) && value[key] >= 0
    end
    raise InvalidResult, "#{id}: checksum 必须为整数" unless value["checksum"].is_a?(Integer)
    samples = value["samples_ms"]
    valid = samples.is_a?(Array) && !samples.empty? && samples.all? do |sample|
      sample.is_a?(Numeric) && sample.finite? && sample >= 0
    end
    raise InvalidResult, "#{id}: samples_ms 必须为非空有限非负数数组" unless valid
    value
  end

  def self.statistics(samples)
    validate_case("id" => "statistics", "input_utf16" => 0, "input_lines" => 0,
                  "checksum" => 0, "samples_ms" => samples)
    sorted = samples.sort
    count = sorted.length
    middle = count / 2
    median = count.odd? ? sorted[middle] : sorted[middle - 1] / 2.0 + sorted[middle] / 2.0
    { "sample_count" => count, "min_ms" => sorted.first, "median_ms" => median,
      "p95_ms" => sorted[(count * 0.95).ceil - 1], "max_ms" => sorted.last }
  end

  class Parser
    attr_reader :cases, :errors

    def initialize
      @cases = []
      @errors = []
      @ids = {}
      @completion_count = 0
      @declared_count = nil
    end

    def consume(line)
      text = line.strip
      return unless text.start_with?(RESULT_MARKER, COMPLETE_MARKER)
      marker, payload = text.split(/\s+/, 2)
      unless [RESULT_MARKER, COMPLETE_MARKER].include?(marker)
        @errors << "未知性能结果标记: #{marker}"
        return
      end
      value = JSON.parse(payload || "")
      if marker == RESULT_MARKER
        raise InvalidResult, "完成标记后仍有案例" if @completion_count.positive?
        PerformanceBaseline.validate_case(value)
        raise InvalidResult, "重复案例 id: #{value['id']}" if @ids[value["id"]]
        @ids[value["id"]] = true
        @cases << value.merge(PerformanceBaseline.statistics(value["samples_ms"]))
      else
        @completion_count += 1
        valid = value.is_a?(Hash) && value["case_count"].is_a?(Integer) && value["case_count"].positive?
        raise InvalidResult, "case_count 必须为正整数" unless valid
        @declared_count = value["case_count"]
      end
    rescue JSON::ParserError, InvalidResult => error
      @errors << "结果解析失败: #{error.message}"
    end

    def finish(exit_success:)
      failures = @errors.dup
      failures << "xcodebuild 未成功退出" unless exit_success
      failures << "必须恰有一个完成标记，实际 #{@completion_count}" unless @completion_count == 1
      failures << "未收到任何有效案例" if @cases.empty?
      failures << "案例数不匹配: 声明 #{@declared_count.inspect}，实际 #{@cases.length}" unless @declared_count == @cases.length
      { "status" => failures.empty? ? "passed" : "failed", "errors" => failures, "cases" => @cases }
    end
  end

  def self.compare(current, previous)
    reasons = []
    unless previous.is_a?(Hash) && current.is_a?(Hash)
      return { "status" => "incompatible", "reasons" => ["比较报告必须为 JSON 对象"], "cases" => [] }
    end
    [current, previous].each_with_index do |report, index|
      label = index.zero? ? "当前" : "历史"
      reasons << "#{label}报告未通过" unless report["status"] == "passed"
      reasons << "#{label}报告 schema 不兼容" unless report["schema_version"] == SCHEMA_VERSION
      reasons << "#{label}测量类型不兼容" unless report["measurement"] == MEASUREMENT
      reasons << "#{label}采样规则不兼容" unless report["sampling"] == SAMPLING
      reasons << "#{label}构建配置非 Release" unless report["configuration"] == "Release"
    end
    PLATFORM_KEYS.each do |key|
      left_environment = current["environment"]
      right_environment = previous["environment"]
      left = left_environment[key] if left_environment.is_a?(Hash)
      right = right_environment[key] if right_environment.is_a?(Hash)
      reasons << "平台字段 #{key} 缺失或不同" if left.nil? || right.nil? || left != right
    end
    indexes = [current, previous].map.with_index do |report, index|
      cases = report["cases"]
      unless cases.is_a?(Array) && !cases.empty?
        reasons << "#{index.zero? ? '当前' : '历史'}报告缺少案例"
        next {}
      end
      cases.each_with_object({}) do |value, result|
        begin
          validate_case(value)
          unless value["samples_ms"].length == MEASUREMENT_ITERATIONS
            raise InvalidResult, "#{value['id']}: 样本数必须为 #{MEASUREMENT_ITERATIONS}"
          end
          raise InvalidResult, "重复案例 id: #{value['id']}" if result.key?(value["id"])
          result[value["id"]] = value
        rescue InvalidResult => error
          reasons << error.message
        end
      end
    end
    now, before = indexes
    reasons << "案例集合不同" unless now.keys.sort == before.keys.sort
    deltas = (now.keys & before.keys).sort.filter_map do |id|
      left = now[id]
      right = before[id]
      compatible = %w[input_utf16 input_lines checksum].all? { |key| left[key] == right[key] }
      compatible &&= left["samples_ms"].length == right["samples_ms"].length
      unless compatible
        reasons << "#{id}: 输入规模、checksum 或样本数量不同"
        next
      end
      current_median = statistics(left["samples_ms"])["median_ms"]
      previous_median = statistics(right["samples_ms"])["median_ms"]
      delta = current_median - previous_median
      { "id" => id, "previous_median_ms" => previous_median, "current_median_ms" => current_median,
        "delta_ms" => delta, "delta_percent" => previous_median.zero? ? nil : delta / previous_median * 100.0 }
    end
    { "status" => reasons.empty? ? "comparable" : "incompatible", "reasons" => reasons,
      "cases" => deltas, "regression_threshold" => nil }
  end

  def self.command(root, directory)
    ["xcodebuild", "test", "-project", File.join(root, "Qeditor.xcodeproj"),
     "-scheme", "QeditorPerformance", "-configuration", "Release", "-destination", "platform=macOS",
     "-parallel-testing-enabled", "NO", "-only-testing:QeditorTests/PerformanceBaselineTests",
     "-derivedDataPath", File.join(root, "build", "DerivedData"),
     "-resultBundlePath", File.join(directory, "Baseline.xcresult"),
     "ENABLE_TESTABILITY=YES", "SWIFT_OPTIMIZATION_LEVEL=-O", "ONLY_ACTIVE_ARCH=YES",
     "CODE_SIGNING_ALLOWED=NO", "CODE_SIGNING_REQUIRED=NO"]
  end

  def self.capture(root, *args)
    output, error, status = Open3.capture3(*args, chdir: root)
    raise InvalidResult, "元数据命令 #{args.first} 失败 (#{status.exitstatus})" unless status.success?
    output.strip
  end

  def self.metadata(root)
    project = File.read(File.join(root, "Qeditor.xcodeproj", "project.pbxproj"))
    versions = project.scan(/MARKETING_VERSION = "([^"]+)";/).flatten.uniq
    raise InvalidResult, "工程版本必须唯一" unless versions.length == 1
    {
      "version" => versions.first,
      "git" => { "commit" => capture(root, "git", "rev-parse", "HEAD"),
                 "dirty" => !capture(root, "git", "status", "--porcelain").empty? },
      "environment" => {
        "macos" => capture(root, "sw_vers", "-productVersion"),
        "architecture" => capture(root, "uname", "-m"),
        "cpu_model" => capture(root, "sysctl", "-n", "machdep.cpu.brand_string"),
        "cpu_cores" => Integer(capture(root, "sysctl", "-n", "hw.physicalcpu")),
        "physical_memory_bytes" => Integer(capture(root, "sysctl", "-n", "hw.memsize")),
        "xcode" => capture(root, "xcodebuild", "-version")
      }
    }
  end

  def self.markdown(report)
    lines = ["# Qeditor 性能基线", "", "- 状态：#{report['status']}",
             "- 时间：#{report['started_at']}", "- 版本：#{report['version']}",
             "- Git：#{report.dig('git', 'commit')}；dirty=#{report.dig('git', 'dirty')}",
             "- 构建配置：Release", "- #{LIMITATION}", "", "## 环境", ""]
    report.fetch("environment", {}).each { |key, value| lines << "- #{key}: #{value.to_s.gsub("\n", '; ')}" }
    lines += ["", "## 案例（毫秒）", "", "| id | UTF-16 | 行数 | 样本数 | min | median | p95 | max | checksum |",
              "| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |"]
    report.fetch("cases", []).each do |value|
      id = value["id"].gsub("|", "\\|").gsub(/[\r\n]/, " ")
      columns = [id] + %w[input_utf16 input_lines sample_count min_ms median_ms p95_ms max_ms checksum].map { |key| value[key] }
      lines << "| #{columns.join(' | ')} |"
    end
    lines += ["", "原始样本见同目录 report.json。p95 使用 nearest-rank。"]
    unless report.fetch("errors", []).empty?
      lines += ["", "## 错误", ""] + report["errors"].map { |error| "- #{error}" }
    end
    if report["comparison"]
      comparison = report["comparison"]
      lines += ["", "## 历史比较", "", "状态：#{comparison['status']}。未设置回归阈值；百分比为空表示历史中位数为零。", ""]
      lines += comparison["reasons"].map { |reason| "- #{reason}" }
      comparison["cases"].each do |value|
        lines << "- #{value['id']}: median #{value['previous_median_ms']} → #{value['current_median_ms']} ms；差值 #{value['delta_ms']} ms；#{value['delta_percent'] || 'N/A'}%"
      end
    end
    lines.join("\n") + "\n"
  end

  def self.run(argv, root: File.expand_path("..", __dir__))
    options = {}
    cli = OptionParser.new do |parser|
      parser.banner = "用法：ruby scripts/run_performance_baseline.rb [--compare report.json]"
      parser.on("--compare PATH", "比较历史报告（不设置回归阈值）") { |path| options[:compare] = path }
      parser.on("-h", "--help", "显示帮助") { puts parser; return 0 }
    end
    cli.parse!(argv)
    raise OptionParser::InvalidArgument, argv.join(" ") unless argv.empty?
    timestamp = Time.now.utc
    directory = File.join(root, "build", "performance", "#{timestamp.strftime('%Y%m%dT%H%M%S%6NZ')}-#{SecureRandom.hex(4)}")
    FileUtils.mkdir_p(directory)
    parser = Parser.new
    report = { "schema_version" => SCHEMA_VERSION, "status" => "failed", "started_at" => timestamp.iso8601(6),
               "configuration" => "Release", "measurement" => MEASUREMENT, "sampling" => SAMPLING,
               "limitation" => LIMITATION, "errors" => [], "cases" => [], "command" => command(root, directory),
               "artifacts" => { "build_log" => "build.log", "result_bundle" => "Baseline.xcresult" } }
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    begin
      File.open(File.join(directory, "build.log"), "w") do |log|
        log.sync = true
        report.merge!(metadata(root))
        Open3.popen2e(*report["command"], chdir: root) do |stdin, output, wait|
          stdin.close
          output.set_encoding(Encoding::UTF_8)
          output.each_line do |line|
            log.write(line)
            $stdout.write(line)
            parser.consume(line)
          end
          status = wait.value
          report["exit_code"] = status.exitstatus
          report["signal"] = status.termsig if status.signaled?
          report.merge!(parser.finish(exit_success: status.success?))
          report["cases"].each do |value|
            next if value["sample_count"] == MEASUREMENT_ITERATIONS
            report["status"] = "failed"
            report["errors"] << "#{value['id']}: 应有 #{MEASUREMENT_ITERATIONS} 次测量，实际 #{value['sample_count']}"
          end
        end
      end
      if options[:compare]
        previous = JSON.parse(File.read(File.expand_path(options[:compare]), encoding: "UTF-8"))
        report["comparison"] = compare(report, previous)
        if report["comparison"]["status"] == "incompatible"
          report["status"] = "failed"
          report["errors"] << "历史报告不可比，详见 comparison.reasons"
        end
      end
    rescue StandardError => error
      report["status"] = "failed"
      report["errors"] << "#{error.class}: #{error.message}"
      report["cases"] = parser.cases
    ensure
      report["duration_seconds"] = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
      File.write(File.join(directory, "report.json"), JSON.pretty_generate(report) + "\n")
      File.write(File.join(directory, "report.md"), markdown(report))
    end
    puts "性能报告：#{File.join(directory, 'report.json')}"
    puts "Markdown：#{File.join(directory, 'report.md')}"
    report["status"] == "passed" ? 0 : 1
  rescue OptionParser::ParseError => error
    warn error.message
    warn cli
    2
  end
end

exit PerformanceBaseline.run(ARGV) if $PROGRAM_NAME == __FILE__
