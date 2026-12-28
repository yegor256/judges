# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'backtrace'
require 'elapsed'
require 'factbase'
require 'factbase/churn'
require 'factbase/fact_as_yaml'
require 'factbase/logged'
require 'fileutils'
require 'logger'
require 'tago'
require 'timeout'
require_relative '../../judges'
require_relative '../../judges/impex'
require_relative '../../judges/judges'
require_relative '../../judges/options'
require_relative '../../judges/statistics'
require_relative '../../judges/to_rel'

# The +update+ command.
#
# This class is instantiated by the +bin/judges+ command line interface. You
# are not supposed to instantiate it yourself.
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class Judges::Update # rubocop:disable Metrics/ClassLength
  # Initialize.
  # @param [Loog] loog Logging facility
  def initialize(loog)
    @loog = loog
    @start = Time.now
  end

  # Run the update command (called by the +bin/judges+ script).
  # @param [Hash] opts Command line options (start with '--')
  # @param [Array] args List of command line arguments
  # @raise [RuntimeError] If not exactly two arguments provided or directory is missing
  def run(opts, args)
    raise(ArgumentError, 'Exactly two arguments required') unless args.size == 2
    dir = args[0]
    raise(StandardError, "The directory is absent: #{dir.to_rel}") unless File.directory?(dir)
    guard(opts['churn'], args[1], opts['options-file']) if opts['churn']
    protect(opts['churn'], dir, opts['lib']) if opts['churn']
    impex = Judges::Impex.new(@loog, args[1])
    fb = impex.import(strict: false)
    options = build_options(opts)
    judges = Judges::Judges.new(
      dir, opts['lib'], @loog,
      epoch: @start, shuffle: opts['shuffle'], boost: opts['boost'],
      demote: opts['demote'], seed: opts['seed']
    )
    churn = Factbase::Churn.new
    begin
      timed(opts['lifetime'] ? [opts['lifetime'] - (Time.now - @start), 0.001].max : nil) do
        loop_them(judges, fb, churn, opts, options)
      end
    rescue Timeout::Error, Timeout::ExitException
      @loog.info("Had to stop due to the --lifetime=#{opts['lifetime']}")
    ensure
      impex.export(fb)
      if opts['churn'] && churn
        FileUtils.mkdir_p(File.dirname(opts['churn']))
        raise(ArgumentError, 'The churn file would overwrite the factbase') if File.identical?(opts['churn'], args[1])
        File.write(opts['churn'], churn.to_s)
        @loog.info("Churn written to #{opts['churn']}: #{churn}")
      end
    end
  end

  private

  # Give each timer its own interrupt and cancel it before delivering deferred exceptions.
  def timed(seconds, &block)
    expired = Class.new(Timeout::ExitException)
    Thread.handle_interrupt(expired => :never) do
      Timeout.timeout(seconds, expired) do
        Thread.handle_interrupt(expired => :immediate, &block)
      end
    end
  rescue expired
    raise(Timeout::Error, 'execution expired')
  end

  def guard(churn, input, config)
    { 'input factbase' => input, 'options file' => config }.compact.each do |name, path|
      next unless File.expand_path(churn) == File.expand_path(path) || File.identical?(churn, path)
      raise(ArgumentError, "The churn file must differ from the #{name}")
    end
  end

  def protect(churn, dir, lib)
    return unless File.file?(churn)
    inputs = Dir.children(dir).map { |name| File.join(dir, name, "#{name}.rb") }
    inputs.concat(Dir.glob('*.rb', base: lib).map { |name| File.join(lib, name) }) if lib
    source = inputs.find { |file| File.identical?(file, churn) }
    raise(ArgumentError, "The churn file must differ from the Ruby source #{source.to_rel}") if source
  end

  def build_options(opts)
    options = Judges::Options.new(timeout: opts['timeout']&.to_f, lifetime: opts['lifetime']&.to_f)
    if options.lifetime && options.timeout && options.lifetime < options.timeout * 1.1
      raise(
        StandardError,
        "The --timeout=#{options.timeout} must be at least 10 percent smaller than --lifetime=#{options.lifetime}"
      )
    end
    options += Judges::Options.new(opts['option'])
    if opts['options-file']
      options += Judges::Options.new(
        File.readlines(opts['options-file'])
          .compact
          .reject { |ln| ln.strip.empty? }
          .map { |ln| ln.strip.split('=', 1).map(&:strip).join('=') }
      )
      @loog.debug("Options loaded from #{opts['options-file']}")
    end
    if options.empty?
      @loog.debug('No options provided by the --option flag')
    else
      @loog.debug("The following options provided:\n\t#{options.to_s.gsub("\n", "\n\t")}")
    end
    options
  end

  def log_summary(opts, fb)
    sum = fb.query('(eq what "judges-summary")').each.to_a
    if sum.empty?
      @loog.info('Summary fact not found') unless opts['summary'] == 'off'
    else
      @loog.info("Summary fact found:\n\t#{Factbase::FactAsYaml.new(sum.first).to_s.gsub("\n", "\n\t")}")
    end
  end

  # rubocop:disable-next Metrics/MethodLength
  def loop_them(judges, storage, churn, opts, options)
    fb = opts['log'] ? Factbase::Logged.new(storage, @loog) : storage
    c = 0
    ch = Factbase::Churn.new
    errors = []
    global = {}
    statistics = opts['statistics'] ? Judges::Statistics.new : nil
    log_summary(opts, fb)
    elapsed(@loog, level: Logger::INFO) do
      loop do
        if !opts['max-cycles'].nil? && c >= opts['max-cycles']
          @loog.info("Too many cycles already, as set by --max-cycles=#{opts['max-cycles']}, breaking")
          break
        end
        c += 1
        if c > 1
          if opts['lifetime'] && Time.now - @start > opts['lifetime'] * 0.51
            @loog.info("Not starting cycle ##{c}, no time left")
            c -= 1
            break
          end
          @loog.info("\nStarting cycle ##{c}#{" (out of #{opts['max-cycles']})" if opts['max-cycles']}...")
        end
        delta = cycle(opts, judges, fb, churn, options, errors, global, statistics)
        ch += delta
        if delta.zero?
          @loog.info("The update cycle ##{c} has made no changes to the factbase, let's stop")
          break
        end
        if opts['fail-fast'] && !errors.empty?
          @loog.info("Due to #{errors.count} errors we must stop at the update cycle ##{c}")
          break
        end
        @loog.info("The cycle #{c} did #{delta}")
      end
      throw(:"👍 Update completed in #{c} cycle(s), did #{ch}")
    end
    statistics&.report(@loog)
    summarize(fb, ch, errors, c, opts['summary'], storage) if %w[add append].include?(opts['summary'])
  end

  # Update the summary.
  #
  # The logged query cannot forward the id keyword. Using an absent
  # property on the underlying storage makes Factbase check the predicate
  # on each row instead of deleting unrelated facts with the same _id.
  #
  # @param [Factbase] fb The factbase
  # @param [Factbase::Churn] churn The churn
  # @param [Array<String>] errors List of errors
  # @param [Integer] cycles How many cycles
  # @param [Factbase] storage The factbase without the logging decorator
  def summarize(fb, churn, errors, cycles, mode, storage)
    before = fb.query('(eq what "judges-summary")').each.to_a
    if mode == 'add'
      storage.query('(eq what "judges-summary")').delete!(id: '')
      @loog.info('Summary fact deleted') unless before.empty?
    end
    if before.empty? || mode == 'add'
      s = fb.insert
    else
      s = before.first
      errs = s['error']&.size || 0
      @loog.info(
        "A summary found, with #{errs.positive? || 'no'} error#{'s' if errs > 1 || errs.zero?}: " \
        "#{%w[when cycles version inserted deleted added].map { |a| "#{a}=#{s[a]&.first}" }.join(', ')}"
      )
    end
    s.what = 'judges-summary'
    s.when = Time.now
    s.version = Judges::VERSION
    s.seconds = Time.now - @start
    s.cycles = cycles
    s.inserted = churn.inserted
    s.deleted = churn.deleted
    s.added = churn.added
    if errors.empty?
      @loog.info('No errors added to the summary')
    else
      errors.each { |e| s.error = e }
      @loog.info("#{errors.size} error#{'s' if errors.size > 1} added to the summary")
    end
  end

  # Run all judges in a full cycle, one by one.
  #
  # @param [Hash] opts The command line options
  # @param [Judges::Judges] judges The judges
  # @param [Factbase] fb The factbase
  # @param [Factbase::Churn] churn All modifications
  # @param [Judges::Options] options The options
  # @param [Array<String>] errors List of errors
  # @param [Hash] global The global hash, shared by all cycles of a run
  # @param [Judges::Statistics] statistics Statistics tracking object (optional)
  # @return [Factbase::Churn] How many modifications have been made in current cycle
  def cycle(opts, judges, fb, churn, options, errors, global, statistics = nil)
    delta = Factbase::Churn.new
    used = 0
    elapsed(@loog, level: Logger::INFO) do
      judges.each_with_index do |judge, idx|
        result = run_judge_in_cycle(judge, idx, opts, fb, churn, options, errors, global, statistics)
        next unless result
        used += 1
        delta += result if result.is_a?(Factbase::Churn)
      end
      throw(:"👍 #{used} judge(s) processed") if errors.empty?
      throw(:"❌ #{used} judge(s) processed with #{errors.size} errors")
    end
    if used.zero?
      raise(StandardError, 'No judges were used, while at least one expected to run') if opts['expect-judges']
      @loog.info('No judges were used (looks like an error); not failing because of --no-expect-judges')
    end
    unless errors.empty?
      raise(StandardError, "Failed to update correctly (#{errors.size} errors)") unless opts['quiet']
      @loog.info('Not failing because of the --quiet flag provided')
    end
    delta
  end

  def run_judge_in_cycle(judge, idx, opts, fb, churn, options, errors, global, statistics)
    return if skip_judge?(judge, idx, opts, errors, statistics)
    return unless include?(opts, judge.name)
    @loog.info("\n👉 Running #{judge.name} (##{idx}) at #{judge.dir.to_rel} (#{@start.ago} already)...")
    start = Time.now
    result = 'OK'
    impact = nil
    elapsed(@loog, level: Logger::INFO) do
      impact =
        one_judge(opts, fb, judge, global, options, errors) do |delta|
          impact = delta unless delta.zero?
          churn.append(delta.inserted, delta.deleted, delta.added)
        end
      throw(:"👍 The '#{judge.name}' judge made zero changes to #{fb.size} facts") if impact.zero?
      throw(:"👍 The '#{judge.name}' judge #{impact} out of #{fb.size} facts")
    end
    impact
  rescue StandardError, SyntaxError => e
    if e.is_a?(RuntimeError) && e.message == 'skip'
      result = 'SKIPPED'
    else
      @loog.warn(Backtrace.new(e))
      errors << e.message
      result = 'ERROR'
    end
    impact || true
  ensure
    statistics&.record(judge.name, Time.now - start, result, impact) if start
  end

  def skip_judge?(judge, _idx, opts, errors, statistics)
    if opts['fail-fast'] && !errors.empty?
      @loog.info("Not running #{judge.name.inspect} due to #{errors.count} errors above, in --fail-fast mode")
      statistics&.record(judge.name, 0, 'SKIPPED (fail-fast)') if include?(opts, judge.name)
      return true
    end
    if opts['lifetime'] && opts['timeout']
      remained = @start + opts['lifetime'] - Time.now
      if remained < opts['timeout'].to_f / 16
        @loog.info("Not running #{judge.name.inspect}, not enough time left (just #{remained.seconds})")
        statistics&.record(judge.name, 0, 'SKIPPED (timeout)') if include?(opts, judge.name)
        return true
      end
    end
    false
  end

  # Run a single judge.
  #
  # @param [Hash] opts The command line options
  # @param [Factbase] fb The factbase
  # @param [Judges::Judge] judge The judge
  # @param [Hash] global Global options
  # @param [Judges::Options] options The options
  # @param [Array<String>] errors List of errors
  # @yieldparam [Factbase::Churn] churn Changes made before completion or interruption
  # @return [Factbase::Churn] How many modifications have been made
  def one_judge(opts, fb, judge, global, options, errors)
    local = {}
    start = Time.now
    fb = Factbase::Tallied.new(fb)
    begin
      throw(:"👎 The '#{judge.name}' judge skipped, no time left") if
        opts['lifetime'] && Time.now - @start > opts['lifetime']
      failure = nil
      timed(opts['timeout']) do
        judge.run(fb, global, local, options)
      rescue Timeout::Error => e
        failure = e
      end
    rescue Timeout::Error => e
      if opts['lifetime'] && Time.now - @start >= opts['lifetime']
        @loog.info("Had to stop '#{judge.name}' due to the --lifetime=#{opts['lifetime']}")
      else
        @loog.error("Terminated due to --timeout=#{opts['timeout']}")
        errors << "Judge #{judge.name} stopped by timeout after #{start.ago}: #{e.message}"
      end
    ensure
      yield(fb.churn)
    end
    raise(failure) if failure
    fb.churn
  end

  def include?(opts, name)
    judges = opts['judge'] || []
    judges.empty? || judges.any?(name)
  end
end
