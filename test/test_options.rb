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
    assert_nil(opts.foo)
    assert_empty(opts)
  end

  def test_with_empty_string
    opts = Judges::Options.new('   ')
    assert_nil(opts.foo)
    assert_empty(opts, opts)
  end

  def test_with_empty_strings
    opts = Judges::Options.new(['', nil])
    assert_nil(opts.foo)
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
    assert_nil(opts.xxx)
  end

  def test_rejects_whitespace_only_hash_keys
    assert_empty(Judges::Options.new('   ' => 'value').to_h)
    assert_empty(Judges::Options.new((' ' * 3).to_sym => 'value').to_h)
  end

  def test_with_nil_values
    assert_nil(Judges::Options.new('foo' => nil).foo)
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

  def test_snapshots_mutable_option_strings
    pair = +'timeout=5'
    name = +'first'
    array = Judges::Options.new([pair])
    hash = Judges::Options.new({ name:, enabled: false })
    pair.replace('max=10')
    name.replace('second')
    assert_equal(5, array.timeout)
    assert_nil(array.max)
    assert_equal('first', hash.name)
    refute(hash.enabled)
  end

  def test_keeps_pairs_given_at_construction
    pairs = ['timeout=1']
    opts = Judges::Options.new(pairs)
    pairs << 'max=2'
    assert_equal(1, opts.timeout)
    assert_nil(opts.max)
  end

  def test_hash_option_reaches_value
    assert_equal('4f2a9c1', Judges::Options.new(['hash=4f2a9c1']).hash)
  end

  def test_method_option_reaches_value
    assert_equal('POST', Judges::Options.new(['method=POST']).method)
  end

  def test_display_option_reaches_value
    assert_equal('wide', Judges::Options.new(['display=wide']).display)
  end

  def test_class_option_reaches_value
    opts = Judges::Options.new(['class=xl', 'token=abc'])
    assert_equal('xl', opts.class)
    assert_equal('abc', opts.token)
  end

  def test_common_object_method_options
    opts = Judges::Options.new(%w[clone=shallow dup=deep freeze=true tap=beer then=done])
    assert_equal('shallow', opts.clone)
    assert_equal('deep', opts.dup)
    assert_equal('true', opts.freeze)
    assert_equal('beer', opts.tap)
    assert_equal('done', opts.then)
  end

  def test_bracket_access
    opts = Judges::Options.new(['hash=4f2a9c1', 'method=GET'])
    assert_equal('4f2a9c1', opts[:hash])
    assert_equal('4f2a9c1', opts['hash'])
    assert_equal('GET', opts[:method])
    assert_nil(opts[:missing])
  end

  def test_object_methods_fallback_when_absent
    opts = Judges::Options.new(nil)
    assert_kind_of(Integer, opts.hash)
    assert_same(Judges::Options, opts.class)
    assert_same(opts, opts.freeze)
  end

  def test_all_conflicting_object_method_options
    opts = Judges::Options.new(%w[hash=4f2a9c1 method=POST display=wide class=xl format=json])
    assert_equal('4f2a9c1', opts.hash)
    assert_equal('POST', opts.method)
    assert_equal('wide', opts.display)
    assert_equal('xl', opts.class)
    assert_equal('json', opts.format)
  end

  def test_can_thaw_a_copy_without_unfreezing_options
    opts = Judges::Options.new('count=42').freeze
    copy = opts.clone(freeze: false)
    assert_predicate(opts, :frozen?)
    refute_predicate(copy, :frozen?)
    refute_same(opts, copy)
    assert_equal(42, copy.count)
    assert_equal(opts.to_h, copy.to_h)
  end

  def test_can_freeze_a_clone_of_mutable_options
    opts = Judges::Options.new('name=foo')
    copy = opts.clone(freeze: true)
    assert_predicate(copy, :frozen?)
    refute_predicate(opts, :frozen?)
    assert_equal('foo', copy.name)
    refute_predicate(opts.clone, :frozen?)
  end

  def test_plain_clone_keeps_frozen_state
    opts = Judges::Options.new('count=17').freeze
    copy = opts.clone
    assert_predicate(copy, :frozen?)
    refute_same(opts, copy)
    assert_equal(17, copy[:count])
  end

  def test_bracket_access_for_unwrapped_object_methods
    opts = Judges::Options.new(%w[object_id=abc inspect=xyz])
    assert_kind_of(Integer, opts.object_id)
    assert_equal('abc', opts['object_id'])
    assert_equal('abc', opts[:object_id])
    assert_match(/Judges::Options/, opts.inspect)
    assert_equal('xyz', opts['inspect'])
    assert_equal('xyz', opts[:inspect])
  end
end
