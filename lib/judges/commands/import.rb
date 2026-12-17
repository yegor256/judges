# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'elapsed'
require 'time'
require_relative '../../judges'
require_relative '../../judges/impex'
require_relative '../../judges/to_rel'

# The +import+ command.
#
# This class is instantiated by the +bin/judges+ command line interface. You
# are not supposed to instantiate it yourself.
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class Judges::Import
  # Initialize.
  # @param [Loog] loog Logging facility
  def initialize(loog)
    @loog = loog
  end

  # Run the import command (called by the +bin/judges+ script).
  # @param [Hash] opts Command line options (start with '--')
  # @param [Array] args List of command line arguments
  # @raise [RuntimeError] If not exactly two arguments provided or file not found
  def run(opts, args)
    raise(ArgumentError, 'Exactly two arguments required') unless args.size == 2
    raise(StandardError, "File not found #{args[0].to_rel}") unless File.exist?(args[0])
    raise(StandardError, "The path #{args[0].to_rel} is a directory, not a file") if File.directory?(args[0])
    raise(ArgumentError, "The output path is a directory: #{args[1].to_rel}") if File.directory?(args[1])
    if File.exist?(args[1]) && File.identical?(args[0], args[1])
      raise(ArgumentError, 'The output must not overwrite the input YAML')
    end
    elapsed(@loog, level: Logger::INFO) do
      yaml = facts(args[0])
      @loog.info("YAML loaded from #{args[0].to_rel} (#{yaml.size} facts)")
      impex = Judges::Impex.new(@loog, args[1])
      fb = impex.import(strict: false)
      if opts['log']
        require('factbase/logged')
        fb = Factbase::Logged.new(fb, @loog)
      end
      yaml.each do |i|
        f = fb.insert
        i.each do |p, v|
          (v.is_a?(Array) ? v : [v]).each do |value|
            f.public_send(:"#{p}=", value)
          end
        end
      end
      impex.export(fb)
      throw(:"👍 Import of #{yaml.size} facts completed")
    end
  end

  private

  # Read the facts out of a YAML file.
  # @param [String] file The path of the file to read
  # @return [Array] The list of facts found in it
  def facts(file)
    yaml = YAML.load_file(file, permitted_classes: [Time])
    raise(StandardError, "The file #{file.to_rel} is empty, nothing to import") if yaml.nil?
    unless yaml.is_a?(Array)
      raise(StandardError, "The file #{file.to_rel} must hold an array of facts, while #{yaml.class} found")
    end
    yaml.each_with_index do |fact, index|
      unless fact.is_a?(Hash)
        raise(
          StandardError,
          "The fact ##{index} in #{file.to_rel} must be a map of properties, while #{fact.class} found"
        )
      end
      fact.each_key do |key|
        next if key.is_a?(String)
        raise(
          StandardError,
          "The key #{key} of the fact ##{index} in #{file.to_rel} is not a string, " \
          "quote it if you meant 'on', 'off', 'yes' or 'no'"
        )
      end
    end
    yaml
  end
end
