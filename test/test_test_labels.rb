# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/judges/test_labels'
require_relative 'test__helper'

# Tests of the Script column in a test summary.
class TestTestLabels < Minitest::Test
  def test_wraps_distinct_long_pack_names
    names = %w[first second].map { |part| "judge/#{'a' * 64}-#{part}-#{'b' * 64}" }
    labels = Judges::TestLabels.new(names)
    refute_equal(labels[names.first], labels[names.last])
    names.each do |name|
      lines = labels[name].split("\n  ")
      lines.each { |line| assert_operator(line.length, :<=, 60) }
      assert_equal(name, lines.map(&:rstrip).join)
    end
  end
end
