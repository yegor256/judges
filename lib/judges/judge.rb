# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'elapsed'
require 'factbase/tallied'
require 'octokit'
require 'tago'
require 'timeout'
require_relative '../judges'
require_relative '../judges/pretty_exception'
require_relative '../judges/to_rel'

# A single judge.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class Judges::Judge
  # A helper failed to load before the judge script ran.
  class LibraryError < StandardError; end

  RESERVED = %w[
    PATH HOME SHELL TMPDIR PWD USER LANG
    GEM_HOME GEM_PATH RUBYOPT RUBYLIB LD_PRELOAD LD_LIBRARY_PATH
  ].freeze

  attr_reader :dir

  # Ctor.
  # @param [String] dir The directory with the judge
  # @param [String] lib The directory with the lib/
  # @param [Loog] loog The logging facility
  def initialize(dir, lib, loog, epoch: Time.now)
    @dir = dir
    @lib = lib
    @loog = loog
    @epoch = epoch
  end

  # Returns the string representation of the judge.
  #
  # @return [String] The name of the judge (same as the directory name)
  def to_s
    name
  end

  # A new judge, with a different log.
  #
  # @param [Loog] loog New log
  # @return [Judges::Judge] Similar judge, but log is different
  def with_loog(loog)
    Judges::Judge.new(@dir, @lib, loog, epoch: @epoch)
  end

  # Executes the judge script with the provided factbase and configuration.
  #
  # This method sets up the execution environment by creating global variables,
  # loading library files, and running the judge script. It tracks execution time
  # and captures any errors that occur during execution.
  #
  # @param [Factbase] fb The factbase instance to operate on
  # @param [Hash] global Global configuration options shared across all judges
  # @param [Hash] local Local configuration options specific to this judge
  # @param [Judges::Options] options Command-line options object
  # @return [nil] Nothing
  # @raise [RuntimeError] If the lib directory doesn't exist, the script can't be loaded, or execution fails
  # rubocop:disable-next Metrics/MethodLength
  def run(fb, global, local, options)
    $fb = fb
    $judge = File.basename(@dir)
    $options = options
    $loog = @loog
    $global = global
    $global.delete(:fb)
    $local = local
    $epoch = @epoch.dup
    $kickoff = Time.now
    libraries unless @lib.nil?
    s = File.join(@dir, script)
    raise(StandardError, "Can't load '#{s}'") unless File.exist?(s)
    env = ENV.to_h
    options.to_h.each do |k, v|
      n = k.to_s
      if RESERVED.include?(n)
        @loog.warn("The #{n} option is not copied into ENV, this name is reserved")
        next
      end
      ENV.store(n, v.to_s)
    end
    elapsed(@loog, good: "#{$judge} completed", level: Logger::INFO) do
      load(s, true)
      nil
      # rubocop:disable Lint/RescueException
    rescue Exception => e
      # rubocop:enable Lint/RescueException
      raise(e) if e.is_a?(RuntimeError) && e.message == 'skip'
      e = Judges::PrettyException.new(e) if e.is_a?(Octokit::ServerError)
      @loog.error(Backtrace.new(e))
      raise(e) if e.is_a?(StandardError)
      raise(e) if e.is_a?(Timeout::ExitException)
      raise(StandardError, "#{e.message} (#{e.class.name})")
    ensure
      $fb = $judge = $options = $loog = $epoch = $kickoff = nil
      ENV.replace(env)
    end
  end

  # Returns the name of the judge.
  #
  # The name is derived from the directory name containing the judge.
  #
  # @return [String] The base name of the judge directory
  def name
    File.basename(@dir)
  end

  # Returns the name of the main Ruby script file for this judge.
  #
  # The script file must have the same name as the judge directory with a .rb extension.
  # For example, if the judge directory is "quality", the script must be "quality.rb".
  #
  # @return [String] The filename of the judge script (e.g., "judge_name.rb")
  # @raise [RuntimeError] If the expected script file is not found in the judge directory
  def script
    b = "#{File.basename(@dir)}.rb"
    files = Dir.glob('*.rb', base: @dir)
    raise(StandardError, "No #{b} script in #{@dir.to_rel} among #{files}") unless files.include?(b)
    b
  end

  # Returns all YAML test files in the judge directory.
  #
  # Test files are expected to have a .yml extension and contain test data
  # used to validate the judge's behavior.
  #
  # @return [Array<String>] Array of absolute paths to all .yml files in the judge directory
  def tests
    Dir.glob('*.yml', base: @dir).sort.map { |f| File.join(@dir, f) }.select { |path| File.file?(path) }
  end

  private

  def libraries
    raise(LibraryError, "Lib dir #{@lib.to_rel} is absent") unless File.exist?(@lib)
    raise(LibraryError, "Lib #{@lib.to_rel} is not a directory") unless File.directory?(@lib)
    Dir.glob('*.rb', base: @lib).sort.each do |f|
      path = File.absolute_path(f, @lib)
      require_relative(path) if File.file?(path)
    rescue StandardError, ScriptError, SystemExit => e
      raise(LibraryError, "Failed to load #{path.to_rel}: #{e.message}")
    end
  end
end
