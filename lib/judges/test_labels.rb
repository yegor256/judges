# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'ellipsized'
require_relative '../judges'

# Short labels for the Script column of a test summary.
class Judges::TestLabels
  # @param [Array<String>] scripts Full judge/test names
  def initialize(scripts)
    @counts = scripts.map { |script| script.ellipsized(50) }.tally
  end

  # @param [String] script Full judge/test name
  # @return [String] Abbreviated name, or the full name wrapped to fit the column
  def [](script)
    short = script.ellipsized(50)
    return short if @counts[short] == 1
    judge, pack = script.split('/', 2)
    ["#{judge}/", pack].flat_map { |part| part.scan(/.{1,60}/m) }.map { |line| line.ljust(60) }.join("\n  ")
  end
end
