# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'yaml'
require_relative '../judges'

# Reads the settings from a judge's YAML test pack.
module Judges::TestPack
  # Read a pack, reporting repeated top-level keys before one overwrites another.
  # @param [String] file Path to the YAML test pack
  # @return [Object] The loaded YAML document
  def self.read(file)
    doc = YAML.parse_file(file)
    return unless doc
    classes = Psych::ClassLoader::Restricted.new([Time.name], [])
    reader = Psych::Visitors::NoAliasRuby.new(Psych::ScalarScanner.new(classes), classes)
    if doc.root.is_a?(Psych::Nodes::Mapping)
      seen = {}
      doc.root.children.each_slice(2) do |key, _|
        name = reader.accept(key)
        line = key.start_line + 1
        if seen.key?(name)
          raise(ArgumentError, "#{file}:#{line}: duplicate pack key #{name.inspect} (first on line #{seen[name]})")
        end
        seen[name] = line
      end
    end
    reader.accept(doc)
  end
end
