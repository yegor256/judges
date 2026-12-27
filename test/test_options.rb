# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../lib/judges'
require_relative '../lib/judges/options'
require_relative 'test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestOptions < Minitest::Test
  def test_basic
    opts = Judges::Options.new(['token=a77', 'max=42'])
    assert_equal('a77', opts.token)
    assert_equal(42, opts.max)
  end

  def test_stips_spaces
    opts = Judges::Options.new(['  token=a77   ', 'max  =  42'])
    assert_equal('a77', opts.token)
    assert_equal(42, opts.max)
  end

  def test_case_insensitive
    assert_equal(2, Judges::Options.new(['aBcDeF=1', 'aBCDEf=2']).abcdef)
  end

  def test_with_nil
    opts = Judges::Options.new(nil)
    assert_raises(KeyError) { opts.foo }
    assert_empty(opts)
  end

  def test_with_empty_string
    opts = Judges::Options.new('   ')
    assert_raises(KeyError) { opts.foo }
    assert_empty(opts, opts)
  end

  def test_with_empty_strings
    opts = Judges::Options.new(['', nil])
    assert_raises(KeyError) { opts.foo }
    assert_empty(opts)
  end

  def test_with_string
    opts = Judges::Options.new('a=1,b=42')
    assert_equal(1, opts.a)
    assert_equal(42, opts.b)
  end

  def test_escaped_comma
    assert_equal({ MESSAGE: 'hello,world', DEBUG: 'true' }, Judges::Options.new('message=hello\\,world,debug').to_h)
  end

  def test_unrecognized_escape
    assert_equal({ PATH: 'C:\\tmp\\file' }, Judges::Options.new('path=C:\\tmp\\file').to_h)
  end

  def test_equals_less_token_in_string
    opts = Judges::Options.new('token=abc123,max_speed=100,debug')
    assert_equal('abc123', opts.token)
    assert_equal(100, opts.max_speed)
    assert_equal('true', opts.debug)
  end

  def test_equals_less_token_in_array
    opts = Judges::Options.new(['token=abc123', 'debug'])
    assert_equal('abc123', opts.token)
    assert_equal('true', opts.debug)
  end

  def test_keeps_the_commas_of_a_value_in_an_array
    assert_equal(
      { REPOSITORIES: 'yegor256/judges,yegor256/factbase', MAX: 42 },
      Judges::Options.new(['repositories=yegor256/judges,yegor256/factbase', 'max=42']).to_h
    )
  end

  def test_with_hash
    opts = Judges::Options.new('foo' => 42, 'bar' => 'hello')
    assert_equal(42, opts.foo)
    assert_equal('hello', opts.Bar)
    assert_raises(KeyError) { opts.xxx }
  end

  def test_rejects_whitespace_only_hash_keys
    assert_empty(Judges::Options.new('   ' => 'value').to_h)
    assert_empty(Judges::Options.new((' ' * 3).to_sym => 'value').to_h)
  end

  def test_drops_nil_values
    opts = Judges::Options.new('foo' => nil)
    assert_empty(opts)
    assert_raises(KeyError) { opts.foo }
  end

  def test_raises_on_absent_option
    assert_includes(assert_raises(KeyError) { Judges::Options.new(['token=abc123']).bogus }.message, 'bogus')
  end

  def test_responds_only_to_present_options
    opts = Judges::Options.new(['token=abc123'])
    refute_respond_to(opts, :bogus)
    assert_respond_to(opts, :token)
    assert_respond_to(opts, :TOKEN)
    assert_respond_to(opts, :to_h)
    assert_respond_to(opts, :[])
  end

  def test_index_access
    opts = Judges::Options.new(['token=abc123'])
    assert_equal('abc123', opts[:token])
    assert_equal('abc123', opts['token'])
    assert_equal('abc123', opts.TOKEN)
    assert_raises(KeyError) { opts[:bogus] }
  end

  def test_raises_on_absent_option_when_empty
    [
      Judges::Options.new,
      Judges::Options.new(nil),
      Judges::Options.new('   ')
    ].each do |opts|
      assert_raises(KeyError) { opts.foo }
    end
  end

  def test_converts_to_string
    s = Judges::Options.new('foo' => 44, 'bar' => 'long-string-maybe-secret').to_s
    assert_includes(s, 'FOO → 44 (Integer)', s)
    assert_includes(s, '"long****************cret"', s)
  end

  def test_masks_short_values
    rendered = Judges::Options.new('token' => 'hunter2').to_s
    refute_includes(rendered, 'hunter2', rendered)
    assert_includes(rendered, '"*******"', rendered)
  end

  def test_masks_a_long_number
    rendered = Judges::Options.new('token' => 1_234_567_890_123_456).to_s
    refute_includes(rendered, '1234567890123456', rendered)
    assert_includes(rendered, 'TOKEN → 1234********3456 (Integer)', rendered)
  end

  def test_masks_a_secret_that_became_a_number
    rendered = Judges::Options.new(['github_token=1234567890123456']).to_s
    refute_includes(rendered, '1234567890123456', rendered)
  end

  def test_merge
    opts = Judges::Options.new(['a = 1', 'b = 4']) + Judges::Options.new(['a = 44', 'c = 3'])
    assert_equal(44, opts.a)
    assert_equal(3, opts.c)
  end

  def test_keeps_options_after_editing_hash
    options = Judges::Options.new(%w[mode=dry limit=7])
    snapshot = options.to_h
    snapshot[:MODE].replace('live')
    snapshot.delete(:LIMIT)
    snapshot[:EXTRA] = 'added'
    assert_equal({ MODE: 'dry', LIMIT: 7 }, options.to_h)
    assert_equal(7, options.limit)
  end

  def test_keeps_options_after_editing_a_string_value
    options = Judges::Options.new(%w[mode=dry])
    options.mode.replace('live')
    assert_equal('dry', options.mode)
  end

  def test_merge_by_symbols
    opts = Judges::Options.new(a: 42) + Judges::Options.new(b: 7)
    assert_equal(42, opts.a, opts)
    assert_equal(7, opts.b, opts)
  end

  def test_merge_does_not_mutate_receiver
    a = Judges::Options.new(['a = 1'])
    assert_equal(2, (a + Judges::Options.new(['b = 2'])).to_h.size)
    assert_equal(1, a.to_h.size, 'receiver must not absorb keys from the other operand')
    refute(a.to_h.key?(:b))
  end

  def test_keeps_a_value_whose_first_line_is_a_number
    opts = Judges::Options.new('secret' => "12345\nnot-a-number")
    assert_equal("12345\nnot-a-number", opts.secret, opts)
  end

  def test_keeps_the_padding_of_a_zero_padded_value
    opts = Judges::Options.new(['pin=007'])
    assert_equal('007', opts.pin, opts)
  end

  def test_still_converts_a_plain_number
    opts = Judges::Options.new(['max=42', 'zero=0'])
    assert_equal(42, opts.max, opts)
    assert_equal(0, opts.zero, opts)
  end

  def test_converts_negative_numbers
    opts = Judges::Options.new(['delta=-1', 'offset=-42', 'zero=-0'])
    assert_equal(-1, opts.delta, opts)
    assert_equal(-42, opts.offset, opts)
    assert_equal(0, opts.zero, opts)
  end

  def test_mixed_case_repeated_keys_in_array
    opts = Judges::Options.new(['timeout=1', 'TIMEOUT=2', 'timeout=3'])
    assert_equal(3, opts.timeout)
    assert_equal(3, opts.TIMEOUT)
    assert_equal(3, opts.to_h[:TIMEOUT])
  end

  def test_mixed_case_repeated_keys_in_string
    opts = Judges::Options.new('timeout=1,TIMEOUT=2,timeout=3')
    assert_equal(3, opts.timeout)
    assert_equal(3, opts.TIMEOUT)
    assert_equal(3, opts.to_h[:TIMEOUT])
  end

  def test_mixed_case_repeated_array_last_upper
    opts = Judges::Options.new(['TIMEOUT=1', 'timeout=2', 'TIMEOUT=3'])
    assert_equal(3, opts.timeout)
    assert_equal(3, opts.to_h[:TIMEOUT])
  end

  def test_mixed_case_repeated_string_last_upper
    opts = Judges::Options.new('TIMEOUT=1,timeout=2,TIMEOUT=3')
    assert_equal(3, opts.timeout)
    assert_equal(3, opts.to_h[:TIMEOUT])
  end

  def test_mixed_case_repeated_keys_with_spaces
    opts = Judges::Options.new([' timeout = 1 ', ' TIMEOUT = 2 ', ' timeout = 3 '])
    assert_equal(3, opts.timeout)
    assert_equal(3, opts.TIMEOUT)
  end

  def test_mixed_case_repeated_keys_with_flags
    opts = Judges::Options.new(['debug', 'DEBUG=false', 'debug'])
    assert_equal('true', opts.debug)
    assert_equal('true', opts.DEBUG)
  end

  def test_mixed_case_repeated_keys_with_strings
    opts = Judges::Options.new(['name=first', 'NAME=second', 'name=third'])
    assert_equal('third', opts.name)
    assert_equal('third', opts.NAME)
  end

  def test_keeps_pairs_given_at_construction
    pairs = ['timeout=1']
    opts = Judges::Options.new(pairs)
    pairs << 'max=2'
    assert_equal(1, opts.timeout)
    assert_nil(opts.max)
  end
end
