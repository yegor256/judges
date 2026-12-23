# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'backtrace'
require 'elapsed'
require 'ellipsized'
require 'factbase'
require 'factbase/to_xml'
require 'loog'
require 'nokogiri'
require 'timeout'
require_relative '../../judges'
require_relative '../../judges/categories'
require_relative '../../judges/judges'
require_relative '../../judges/options'
require_relative '../../judges/to_rel'

# The +test+ command.
#
# This class is instantiated by the +bin/judges+ command line interface. You
# are not supposed to instantiate it yourself.
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class Judges::Test
  # Initialize.
  # @param [Loog] loog Logging facility
  def initialize(loog)
    @loog = loog
  end

  # Run the test command (called by the +bin/judges+ script).
  # @param [Hash] opts Command line options (start with '--')
  # @param [Array] args List of command line arguments
  # @raise [RuntimeError] If not exactly one argument provided
  # rubocop:disable-next Metrics/MethodLength
  def run(opts, args)
    raise(ArgumentError, 'Exactly one argument required') unless args.size == 1
    verify(opts['runs'])
    dir = args[0]
    @loog.info("Testing judges in #{dir.to_rel}...")
    misplaced(dir)
    errors = []
    tested = 0
    tests = 0
    visible = []
    times = {}
    judges = Judges::Judges.new(dir, opts['lib'], @loog)
    elapsed(@loog, level: Logger::INFO) do
      judges.each_with_index do |judge, i|
        visible << judge.name
        next unless include?(opts, judge.name)
        @loog.info("👉 Testing #{judge.script} (##{i}) in #{judge.dir.to_rel}...")
        buf = Loog::Buffer.new
        judge = judge.with_loog(buf)
        tests += run_judge_tests(judge, buf, opts, judges, visible, times, errors)
        tested += 1
      end
      if tested.zero? && !visible.empty? && !(opts['judge'] || []).empty?
        raise(
          StandardError,
          "No judge matches --judge=#{opts['judge'].join(',')}, while these are available: #{visible.join(', ')}"
        )
      end
      print_test_summary(times, errors, tested, tests)
    end
    unless errors.empty?
      raise(StandardError, "#{errors.size} tests failed") unless opts['quiet']
      @loog.debug('Not failing the build with test failures, due to the --quiet option')
    end
    return unless tested.zero? || tests.zero?
    if opts['judge'].nil?
      raise(StandardError, 'There seem to be no judges') unless opts['quiet']
      @loog.debug('Not failing the build with no judges tested, due to the --quiet option')
    else
      raise(StandardError, 'There seem to be no judges') if visible.empty?
      @loog.info("The following judges are available to use with the --judge option:\n  #{visible.join("\n  ")}")
    end
  end

  private

  # Check that every sub-directory holds a script named after it.
  #
  # A directory without such a script is not a judge and is skipped silently
  # by Judges::Judges, so a typo in a name means the judge never runs and
  # nothing says why.
  #
  # @param [String] dir The directory with judges
  # @raise [StandardError] If at least one sub-directory has no script of its own
  def misplaced(dir)
    bad =
      Dir.glob(File.join(dir, '*'))
        .select { |d| File.directory?(d) }
        .reject { |d| File.exist?(File.join(d, "#{File.basename(d)}.rb")) }
        .map { |d| "#{File.basename(d)}/#{File.basename(d)}.rb is absent" }
    return if bad.empty?
    raise(
      StandardError,
      "The layout of #{dir.to_rel} is wrong, every judge directory must hold " \
      "a script named after it: #{bad.join('; ')}"
    )
  end

  def run_judge_tests(judge, buf, opts, judges, visible, times, errors)
    count = 0
    judge.tests.each do |f|
      tname = File.basename(f).gsub(/\.yml$/, '')
      visible << "  #{judge.name}/#{tname}"
      next unless include?(opts, judge.name, tname)
      badge = "#{judge.name}/#{tname}"
      start = Time.now
      begin
        yaml = YAML.load_file(f, permitted_classes: [Time])
        next if skip_test?(buf, f, yaml, opts)
        buf.info("🛠️ Testing #{f.to_rel}:")
        count += run_single_test(judge, buf, opts, judges, yaml, badge)
      rescue StandardError, ScriptError => e
        @loog.info(buf.to_s)
        @loog.warn(Backtrace.new(e))
        errors << badge
      ensure
        times[badge] = Time.now - start
      end
    end
    count
  end

  def skip_test?(buf, path, yaml, opts)
    if yaml['skip']
      buf.info("Skipped #{path.to_rel}")
      return true
    end
    unless Judges::Categories.new(opts['enable'], opts['disable']).ok?(yaml['category'])
      buf.info("Skipped #{path.to_rel} because of its category")
      return true
    end
    false
  end

  def run_single_test(judge, buf, opts, judges, yaml, badge)
    raise(ArgumentError, 'The runs value must be at least 1') if (opts['runs'] || yaml['runs'] || 1) < 1
    timeout = yaml['timeout']
    if timeout.is_a?(Numeric) && !timeout.finite?
      raise(ArgumentError, "A finite timeout is expected, but #{timeout.inspect} provided")
    end
    fb = Factbase.new
    prepare(fb, yaml)
    global = {}
    yaml['before']&.each do |n|
      j = judges.get(n).with_loog(buf)
      buf.info("Running #{j.script} judge as a pre-condition...")
      test_one(fb, opts, j, n, yaml, global:, assert: false)
    end
    tname = badge.split('/').last
    test_one(fb, opts, judge, tname, yaml, global:)
    run_after_assertions(judge, buf, fb, yaml)
    1
  end

  def run_after_assertions(judge, buf, fb, yaml)
    return unless yaml['after']
    cwd = Dir.pwd
    yaml['after'].each do |rb|
      buf.info("Running #{rb} assertion script...")
      previous = [$fb, $loog]
      begin
        $fb = fb
        $loog = buf
        Timeout.timeout(yaml['timeout'] || nil) { load(File.join(judge.dir, rb), true) }
      ensure
        $fb = previous[0]
        $loog = previous[1]
      end
    end
  ensure
    Dir.chdir(cwd) if cwd && !File.identical?('.', cwd)
  end

  def print_test_summary(times, errors, tested, tests)
    unless times.empty?
      fmt = "%-60s\t%9s\t%-9s"
      @loog.info(
        [
          'Test summary:',
          format(fmt, 'Script', 'Seconds', 'Result'),
          format(fmt, '---', '---', '---'),
          times.sort_by { |_, v| v }.reverse.map do |script, sec|
            format(fmt, script.ellipsized(50), format('%.3f', sec), errors.include?(script) ? 'ERROR' : 'OK')
          end.join("\n  ")
        ].join("\n  ")
      )
    end
    throw(:'👍 No judges tested') if tested.zero?
    throw(:"👍 All #{tested} judge(s) but no tests passed") if tests.zero?
    throw(:"👍 All #{tested} judge(s) and #{tests} tests passed") if errors.empty?
    throw(:"❌ #{tested} judge(s) tested, #{errors.size} of them failed")
  end

  def include?(opts, name, tname = nil)
    judges = opts['judge'] || []
    return true if judges.empty?
    re = tname.nil? ? '.+' : Regexp.escape(tname)
    judges.any? { |n| n.match?(%r{\A#{Regexp.escape(name)}(/#{re})?\z}) }
  end

  def prepare(fb, yaml)
    id = 1
    inputs = yaml['input']
    repetitions(yaml['repeat']).times do
      inputs&.each do |i|
        f = fb.insert
        i.each do |k, vv|
          if k == '_id'
            vv = id
            id += 1
          end
          (vv.is_a?(Array) ? vv : [vv]).each { |v| f.public_send(:"#{k}=", v) }
        end
      end
    end
  end

  def repetitions(value)
    return 1 if value.nil?
    count = value.is_a?(String) ? Integer(value, 10, exception: false) : Integer(value, exception: false)
    invalid = count.nil? || (value.is_a?(Numeric) && count != value)
    raise(ArgumentError, "Expected a whole number for repeat, got #{value.inspect}") if invalid
    raise(ArgumentError, 'The repeat value must be at least 1') if count < 1
    count
  end

  # Test a single test in a single judge and raise exception if the test fails.
  # @param [Factbase] fb The factbase to use
  # @param [Hash] opts The command line options
  # @param [Judges::Judge] judge The judge to run
  # @param [String] tname The name of the test pack without .yml, or the name of the judge for a before judge
  # @param [Hash] yaml The YAML to be tested
  # @param [Hash] global The global hash, shared by all judges of the test
  # @param [Boolean] assert Whether to check the expected XPaths after the runs
  # @return [Range] The range of runs that were made
  def test_one(fb, opts, judge, tname, yaml, global:, assert: true)
    options = Judges::Options.new(opts['option']) + Judges::Options.new(yaml['options'])
    runs = repetitions(opts, yaml)
    timeout = yaml['timeout']
    (1..runs).each do |r|
      fbx = fb
      if opts['log']
        require('factbase/logged')
        fbx = Factbase::Logged.new(fb, @loog)
      end
      failure = yaml['expected_failure']
      failure = nil if failure == []
      caught = capture(fbx, judge, options, timeout, global)
      if failure
        raise(StandardError, 'Exception expected but not raised') if caught.nil?
        if failure.is_a?(Array) && failure.none? { |s| caught.message.include?(s.to_s) }
          raise(
            StandardError,
            "Exception #{caught.class} raised with #{caught.message.inspect}, but this is not what was expected"
          )
        end
      elsif caught
        raise(caught)
      end
      next unless assert
      assert(judge, tname, fb, yaml) if r == runs || yaml['assert_once'].is_a?(FalseClass)
    end
  end

  def capture(fbx, judge, options, timeout, global)
    if timeout
      Timeout.timeout(timeout) { judge.run(fbx, global, {}, options) }
    else
      judge.run(fbx, global, {}, options)
    end
    nil
  rescue Timeout::Error
    raise(StandardError, "Test timed out after #{timeout} seconds")
  # rubocop:disable Lint/RescueException
  rescue Exception => e
    # rubocop:enable Lint/RescueException
    e
  end

  # Make sure the --runs option is not below one.
  # @param [String] runs The value of the option, may be nil
  # @return [nil]
  def verify(runs)
    return if runs.nil? || runs.to_i.positive?
    raise(ArgumentError, "The --runs must be positive, while #{runs} provided")
  end

  # How many times the test must be repeated.
  # @param [Hash] opts The command line options
  # @param [Hash] yaml The YAML of the test pack
  # @return [Integer] The number of runs, always positive
  def repetitions(opts, yaml)
    runs = (opts['runs'] || yaml['runs'] || 1).to_i
    unless runs.positive?
      raise(StandardError, "The number of runs must be positive, while #{runs} provided")
    end
    runs
  end

  def assert(judge, tname, fb, yaml)
    xpaths = yaml['expected']
    return if xpaths.nil? || xpaths == []
    xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
    xpaths.each do |xp|
      raise(StandardError, "#{judge.name}/#{tname} doesn't match '#{xp}':\n#{xml}") if xml.xpath(xp).empty?
    end
  end
end
