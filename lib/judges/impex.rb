# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'elapsed'
require 'factbase'
require 'fileutils'
require_relative '../judges'
require_relative '../judges/to_rel'

# Import/Export of factbases.
#
# This class provides functionality for importing and exporting Factbase
# objects to and from binary files. It handles file I/O operations with
# proper logging and error handling.
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class Judges::Impex
  # Initialize a new Impex instance.
  #
  # @param [Loog] loog Logging facility for recording import/export operations
  # @param [String] file File path for import/export operations
  # @example Create an Impex instance
  #   impex = Judges::Impex.new(logger, '/path/to/factbase.fb')
  def initialize(loog, file)
    raise(ArgumentError, 'The file is nil') if file.nil?
    @loog = loog
    @file = file
  end

  # Import factbase from file.
  #
  # Creates a new Factbase instance and imports data from the file specified
  # during initialization. The operation is timed and logged. If the file
  # doesn't exist, behavior depends on the strict parameter.
  #
  # @param [Boolean] strict Whether to raise error if file doesn't exist.
  #   When true (default), raises an error if file is missing.
  #   When false, logs a message and returns an empty factbase.
  # @return [Factbase] The imported factbase, or empty factbase if file
  #   doesn't exist and strict is false
  # @raise [RuntimeError] If file doesn't exist and strict is true
  # @yieldparam [String] bytes The bytes that were imported, if a file was read
  # @example Import with strict mode (default)
  #   fb = impex.import # Raises error if file missing
  # @example Import with non-strict mode
  #   fb = impex.import(strict: false) # Returns empty factbase if file missing
  def import(strict: true)
    fb = Factbase.new
    empty = !strict && File.file?(@file) && File.empty?(@file)
    if File.exist?(@file) && !File.directory?(@file) && !empty
      elapsed(@loog, level: Logger::INFO) do
        bytes = File.binread(@file)
        fb.import(bytes)
        bytes.bytesize.then do |size|
          yield(bytes) if block_given?
          throw(:"The factbase imported from #{@file.to_rel} (#{size} bytes, #{fb.size} facts)")
        end
      end
    else
      raise(StandardError, "The factbase is absent at #{@file.to_rel}") if strict && !File.directory?(@file)
      raise(StandardError, "The factbase path is a directory: #{@file.to_rel}") if File.directory?(@file)
      @loog.info("Nothing to import from #{@file.to_rel} (file not found)")
    end
    fb
  end

  # Import factbase from file into existing factbase.
  #
  # Imports data from the file into an existing Factbase instance rather
  # than creating a new one. This is useful when you need to merge data
  # into an already populated factbase. The operation is timed and logged.
  #
  # @param [Factbase] fb The factbase to import into. The imported data
  #   will be added to this existing factbase.
  # @raise [RuntimeError] If file doesn't exist
  # @example Import into existing factbase
  #   fb = Factbase.new
  #   # ... populate fb with some data ...
  #   impex.import_to(fb) # Adds data from file to existing facts
  def import_to(fb)
    unless File.exist?(@file) && !File.directory?(@file)
      raise(StandardError, "The factbase is absent at #{@file.to_rel}")
    end
    elapsed(@loog, level: Logger::INFO) do
      bytes = File.binread(@file)
      fb.import(bytes)
      throw(:"The factbase loaded from #{@file.to_rel} (#{bytes.bytesize} bytes, #{fb.size} facts)")
    end
  end

  # Export factbase to file.
  #
  # Exports the given Factbase instance to the file specified during
  # initialization. Creates any necessary parent directories automatically.
  # The operation is timed and logged with file size and fact count information.
  #
  # @param [Factbase] fb The factbase to export. All facts in this factbase
  #   will be serialized to the binary file format.
  # @example Export a factbase
  #   fb = Factbase.new
  #   # ... add facts to fb ...
  #   impex.export(fb) # Saves to file specified in constructor
  def export(fb)
    raise(StandardError, "The factbase path is a directory: #{@file.to_rel}") if File.directory?(@file)
    elapsed(@loog, level: Logger::INFO) do
      FileUtils.mkdir_p(File.dirname(@file))
      File.binwrite(@file, fb.export).then do |size|
        throw(:"Factbase exported to #{@file.to_rel} (#{size} bytes, #{fb.size} facts)")
      end
    end
  end
end
