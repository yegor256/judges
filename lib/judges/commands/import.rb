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
      impex.export(fb) unless yaml.empty? && File.file?(args[1])
      throw(:"👍 Import of #{yaml.size} facts completed")
    end
  end

  private

  # Read the facts out of a YAML file, checking the original keys before
  # a mapping with repeated names can silently drop values.
  # @param [String] file The path of the file to read
  # @return [Array] The list of facts found in it
  def facts(file)
    doc = YAML.parse_file(file)
    classes = Psych::ClassLoader::Restricted.new([Time.name], [])
    reader = Psych::Visitors::NoAliasRuby.new(Psych::ScalarScanner.new(classes), classes)
    yaml = reader.accept(doc) if doc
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
      validate(doc.root.children[index], reader, index, file)
    end
    yaml
  end

  # Check the keys of one fact or one of its merge sources.
  # Each source has its own keys, so a local override is still valid.
  # @param [Psych::Nodes::Mapping] mapping The original mapping
  # @param [Psych::Visitors::NoAliasRuby] reader The key reader
  # @param [Integer] index The index of the fact
  # @param [String] file The source file
  def validate(mapping, reader, index, file)
    seen = {}
    mapping.children.each_slice(2) do |key, value|
      name = reader.accept(key)
      if seen.key?(name)
        raise(ArgumentError, "Duplicate property #{name.inspect} in fact ##{index} of #{file.to_rel}, use a list")
      end
      seen[name] = true
      next unless name == '<<' && key.tag != 'tag:yaml.org,2002:str'
      (value.sequence? ? value.children : [value]).each do |source|
        validate(source, reader, index, file) if source.mapping?
      end
    end
  end
end
