# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/judges'
require_relative '../lib/judges/categories'
require_relative 'test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestCategories < Minitest::Test
  def test_basic
    cats = Judges::Categories.new(%w[foo bar], ['bad'])
    assert(cats.ok?(%w[foo other]))
    assert(cats.ok?(%w[other more bar]))
    refute(cats.ok?(%w[bad other]))
    refute(cats.ok?(['other']))
    refute(cats.ok?('hey'))
    refute(cats.ok?(nil))
  end

  def test_disable_dominates_no_matter_order
    cats = Judges::Categories.new(%w[foo bar], ['bad'])
    refute(cats.ok?(%w[bad other]))
    refute(cats.ok?(%w[foo bad]))
    refute(cats.ok?(%w[other bad foo]))
  end

  def test_all_enabled
    cats = Judges::Categories.new([], ['bad'])
    assert(cats.ok?(nil))
    assert(cats.ok?('hey'))
    assert(cats.ok?(%w[foo other]))
    assert(cats.ok?(%w[other more bar]))
    refute(cats.ok?(%w[bad other]))
  end

  def test_accepts_scalar_enable_and_disable
    assert(Judges::Categories.new('foo', nil).ok?('foo'))
    refute(Judges::Categories.new(nil, 'bad').ok?('bad'))
  end

  def test_accepts_comma_separated_lists
    cats = Judges::Categories.new('foo,bar', 'bad,sad')
    assert(cats.ok?('bar'))
    refute(cats.ok?('sad'))
    refute(cats.ok?('other'))
  end

  def test_accepts_a_list_with_spaces
    cats = Judges::Categories.new('foo, bar', 'bad, sad')
    assert(cats.ok?('bar'))
    assert(cats.ok?('foo'))
    refute(cats.ok?('sad'))
    refute(cats.ok?(' bar'))
  end

  def test_accepts_an_empty_list
    cats = Judges::Categories.new('', '')
    assert(cats.ok?(nil))
    assert(cats.ok?('anything'))
  end

  def test_strips_blank_filters
    cats = Judges::Categories.new(['  ', ' , '], [' , slow', ''])
    assert(cats.ok?(nil))
    assert(cats.ok?('quick'))
    assert(cats.ok?(''))
    refute(cats.ok?('slow'))
  end

  def test_keeps_named_filters
    cats = Judges::Categories.new([' , fast', 'slow,  '], 'slow')
    assert(cats.ok?('fast'))
    refute(cats.ok?(''))
    refute(cats.ok?(nil))
    refute(cats.ok?('slow'))
    refute(cats.ok?(%w[fast slow]))
  end

  def test_matches_numeric_category
    assert(Judges::Categories.new(['2024'], nil).ok?(2024))
    refute(Judges::Categories.new(nil, ['2024']).ok?([2024]))
  end
end
