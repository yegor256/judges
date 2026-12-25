# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'yaml'
require_relative '../judges'

# Load a test pack without losing repeated properties in its input facts.
module Judges::TestInput
  # Read the YAML test pack.
  # @param [String] file Test pack path
  # @return [Object] YAML document
  def self.read(file)
    doc = YAML.parse_file(file)
    return unless doc
    classes = Psych::ClassLoader::Restricted.new([Time.name], [])
    reader = Psych::Visitors::NoAliasRuby.new(Psych::ScalarScanner.new(classes), classes)
    if doc.root.mapping?
      doc.root.children.each_slice(2) do |key, list|
        next unless list.sequence? && reader.accept(key) == 'input'
        list.children.each do |fact|
          next unless fact.mapping?
          seen = {}
          fact.children.each_slice(2) do |prop, _|
            name = reader.accept(prop)
            if seen.key?(name)
              raise(ArgumentError, "#{file}:#{prop.start_line + 1}: duplicate input property #{name.inspect}")
            end
            seen[name] = true
          end
        end
      end
    end
    reader.accept(doc)
  end
end
