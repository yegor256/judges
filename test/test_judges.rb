# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'loog'
require 'tmpdir'
require_relative '../lib/judges'
require_relative '../lib/judges/judges'
require_relative 'test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestJudges < Minitest::Test
  def test_basic
    Dir.mktmpdir do |d|
      dir = File.join(d, 'foo')
      save_it(File.join(dir, 'foo.rb'), 'hey')
      save_it(File.join(dir, 'something.yml'), "---\nfoo: 42")
      found = 0
      Judges::Judges.new(d, nil, Loog::NULL).each do |p|
        assert_equal('foo.rb', p.script)
        found += 1
        assert_equal('something.yml', File.basename(p.tests.first))
      end
      assert_equal(1, found)
    end
  end

  def test_shuffles_them
    Dir.mktmpdir do |d|
      names = %w[apple banana blueberry mellon orange papaya pear strawberry grapes pineapple grapefruit].sort
      names.each do |n|
        save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
      end
      list = Judges::Judges.new(d, nil, Loog::NULL, shuffle: 'b').each.to_a
      assert_equal('banana', list[1].name)
      assert_equal('blueberry', list[2].name)
      refute_equal(names.join(' '), list.map(&:name).join(' '))
      list = Judges::Judges.new(d, nil, Loog::NULL, shuffle: '').each.to_a
      refute_equal(names.join(' '), list.map(&:name).join(' '))
    end
  end

  def test_shuffles_and_boosts
    Dir.mktmpdir do |d|
      names = %w[red blue green black orange pink yellow].sort
      names.each do |n|
        save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
      end
      list = Judges::Judges.new(d, nil, Loog::NULL, shuffle: '', boost: ['yellow']).each.to_a
      assert_equal('yellow', list[0].name)
      refute_equal((names - ['yellow']).join(' '), list[1..].map(&:name).join(' '))
    end
  end

  def test_keeps_them_all
    colors = %w[blue orange yellow black white pink magenta]
    ['', 'b', 'ye'].each do |pfx|
      Dir.mktmpdir do |d|
        names = colors.sort
        names.each do |n|
          save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
        end
        after = Judges::Judges.new(d, nil, Loog::NULL, shuffle: pfx).each.to_a.map(&:name)
        assert_equal(names.size, after.size)
        names.each { |n| assert_includes(after, n, "#{n.inspect} is missing, with #{pfx.inspect}") }
        after.each { |n| assert_includes(names, n, "#{n.inspect} is extra, with #{pfx.inspect}") }
      end
    end
  end

  def test_get_one
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'boo/boo.rb'), 'hey')
      assert_equal('boo.rb', Judges::Judges.new(d, nil, Loog::NULL).get('boo').script)
    end
  end

  def test_refuses_a_file_as_a_judge
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'boo/boo.rb'), 'hey')
      assert_includes(
        assert_raises(StandardError) do
          Judges::Judges.new(d, nil, Loog::NULL).get('boo/boo.rb')
        end.message,
        'a directory is expected'
      )
    end
  end

  def test_refuses_a_directory_without_a_script
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'boo/hello.rb'), 'hey')
      assert_includes(
        assert_raises(StandardError) do
          Judges::Judges.new(d, nil, Loog::NULL).get('boo')
        end.message,
        'has no boo.rb inside'
      )
    end
  end

  def test_list_only_direct_subdirs
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'first/first.rb'), '')
      save_it(File.join(d, 'second/second.rb'), '')
      save_it(File.join(d, 'second/just-file.rb'), '')
      save_it(File.join(d, 'wrong.rb'), '')
      save_it(File.join(d, 'another/wrong/wrong.rb'), '')
      save_it(File.join(d, 'bad/hello.rb'), '')
      assert_equal(2, Judges::Judges.new(d, nil, Loog::NULL).each.to_a.size)
    end
  end

  def test_list_with_empty_dir
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'wrong.rb'), '')
      save_it(File.join(d, 'another/wrong/wrong.rb'), '')
      save_it(File.join(d, 'bad/hello.rb'), '')
      assert_empty(Judges::Judges.new(d, nil, Loog::NULL).each.to_a)
    end
  end

  def test_demotes_judges
    Dir.mktmpdir do |d|
      names = %w[alpha beta gamma delta epsilon].sort
      names.each do |n|
        save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
      end
      demoted = Judges::Judges.new(d, nil, Loog::NULL, demote: %w[beta delta]).each.to_a.map(&:name)[-2..]
      assert_includes(demoted, 'beta')
      assert_includes(demoted, 'delta')
    end
  end

  def test_same_seed_produces_same_order
    Dir.mktmpdir do |d|
      names = %w[alpha beta gamma delta epsilon zeta eta theta].sort
      names.each do |n|
        save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
      end
      assert_equal(
        Judges::Judges.new(d, nil, Loog::NULL, seed: 42).each.to_a.map(&:name),
        Judges::Judges.new(d, nil, Loog::NULL, seed: 42).each.to_a.map(&:name), 'Same seed should produce same order'
      )
    end
  end

  def test_different_seed_produces_different_order
    Dir.mktmpdir do |d|
      names = %w[alpha beta gamma delta epsilon zeta eta theta].sort
      names.each do |n|
        save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
      end
      refute_equal(
        Judges::Judges.new(d, nil, Loog::NULL, seed: 42).each.to_a.map(&:name),
        Judges::Judges.new(d, nil, Loog::NULL, seed: 99).each.to_a.map(&:name),
        'Different seeds should produce different orders'
      )
    end
  end

  def test_default_seed_gives_a_new_order_every_run
    Dir.mktmpdir do |d|
      names = %w[alpha beta gamma delta epsilon zeta eta theta].sort
      names.each do |n|
        save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
      end
      refute_equal(
        1,
        Array.new(20) { Judges::Judges.new(d, nil, Loog::NULL).each.to_a.map(&:name) }.uniq.size,
        'Without a seed the order must not be the same every time'
      )
    end
  end

  def test_boost_and_demote_together
    Dir.mktmpdir do |d|
      names = %w[one two three four five six].sort
      names.each do |n|
        save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
      end
      result = Judges::Judges.new(
        d, nil, Loog::NULL,
        boost: %w[six two], demote: %w[one four], shuffle: 'xyz'
      ).each.to_a.map(&:name)
      boosted = result[0..1]
      assert_includes(boosted, 'six')
      assert_includes(boosted, 'two')
      demoted = result[-2..]
      assert_includes(demoted, 'one')
      assert_includes(demoted, 'four')
    end
  end

  def test_boost_with_wildcard_patterns
    Dir.mktmpdir do |d|
      names = %w[test_alpha test_beta production_gamma production_delta other].sort
      names.each do |n|
        save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
      end
      boosted = Judges::Judges.new(d, nil, Loog::NULL, boost: ['test_*']).each.to_a.map(&:name)[0..1]
      assert_includes(boosted, 'test_alpha')
      assert_includes(boosted, 'test_beta')
    end
  end

  def test_demote_with_wildcard_patterns
    Dir.mktmpdir do |d|
      names = %w[alpha beta zzz_gamma zzz_delta epsilon omega].sort
      names.each do |n|
        save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
      end
      refute_equal(
        %w[zzz_delta zzz_gamma], Judges::Judges.new(d, nil, Loog::NULL, seed: 7).each.to_a.map(&:name)[-2..].sort,
        'the zzz judges are last even without demotion'
      )
      demoted = Judges::Judges.new(d, nil, Loog::NULL, demote: ['zzz*'], seed: 7).each.to_a.map(&:name)[-2..]
      assert_includes(demoted, 'zzz_gamma')
      assert_includes(demoted, 'zzz_delta')
    end
  end

  def test_each_with_index_without_a_block
    Dir.mktmpdir do |d|
      %w[alpha beta gamma].each { |n| save_it(File.join(d, n, "#{n}.rb"), 'hey') }
      js = Judges::Judges.new(d, nil, Loog::NULL)
      assert_kind_of(Enumerator, js.each_with_index)
      assert_equal(3, js.each_with_index.to_a.size)
    end
  end

  def test_each_with_index_yields_two_values
    Dir.mktmpdir do |d|
      %w[alpha beta gamma].each { |n| save_it(File.join(d, n, "#{n}.rb"), 'hey') }
      seen = []
      Judges::Judges.new(d, nil, Loog::NULL).each_with_index do |j| # rubocop:disable Lint/UnexpectedBlockArity, Lint/RedundantWithIndex
        seen << j
      end
      assert_equal(3, seen.size)
      seen.each { |j| assert_kind_of(Judges::Judge, j, 'a one-parameter block must get the judge alone') }
    end
  end

  def test_each_with_index_returns_itself
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo', 'foo.rb'), 'hey')
      js = Judges::Judges.new(d, nil, Loog::NULL)
      seen = 0
      assert_same(js, js.each_with_index { |_j, _i| seen += 1 })
      assert_equal(1, seen)
    end
  end

  def test_each_forwards_epoch_to_judge
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'puts 1')
      epoch = Time.utc(2020, 1, 2, 3, 4, 5)
      yielded = Judges::Judges.new(d, nil, Loog::NULL, epoch:).each.to_a
      assert_equal(1, yielded.size)
      assert_equal(epoch, yielded.first.instance_variable_get(:@epoch))
    end
  end

  def test_demote_matches_dot_literally
    Dir.mktmpdir do |d|
      %w[my.judge myxjudge myzz].each do |n|
        save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
      end
      assert_equal(
        %w[myxjudge myzz my.judge],
        Judges::Judges.new(d, nil, Loog::NULL, shuffle: 'my', demote: ['my.judge']).each.to_a.map(&:name)
      )
    end
  end

  def test_demote_matches_plus_literally
    Dir.mktmpdir do |d|
      ['a+b', 'ab'].each do |n|
        save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
      end
      assert_equal(
        ['ab', 'a+b'],
        Judges::Judges.new(d, nil, Loog::NULL, shuffle: 'a', demote: ['a+b']).each.to_a.map(&:name)
      )
    end
  end

  def test_demote_expands_asterisk_next_to_a_dot
    Dir.mktmpdir do |d|
      %w[x.alpha x.beta xyalpha].each do |n|
        save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
      end
      assert_equal(
        %w[xyalpha x.alpha x.beta],
        Judges::Judges.new(d, nil, Loog::NULL, shuffle: 'x', demote: ['x.*']).each.to_a.map(&:name)
      )
    end
  end

  def test_boost_and_demote_with_wildcards_together
    Dir.mktmpdir do |d|
      names = %w[priority_one priority_two normal_alpha normal_beta slow_gamma slow_delta].sort
      names.each do |n|
        save_it(File.join(File.join(d, n), "#{n}.rb"), 'puts 1')
      end
      result = Judges::Judges.new(d, nil, Loog::NULL, boost: ['priority*'], demote: ['slow*']).each.to_a.map(&:name)
      boosted = result[0..1]
      assert_includes(boosted, 'priority_one')
      assert_includes(boosted, 'priority_two')
      demoted = result[-2..]
      assert_includes(demoted, 'slow_gamma')
      assert_includes(demoted, 'slow_delta')
    end
  end

  def test_refuses_a_nil_directory
    assert_includes(
      assert_raises(ArgumentError) { Judges::Judges.new(nil, nil, Loog::NULL) }.message,
      'The directory is nil'
    )
  end

  def test_refuses_traversal_outside_directory
    Dir.mktmpdir do |d|
      inner = File.join(d, 'judges')
      save_it(File.join(inner, 'inside/inside.rb'), 'puts 1')
      save_it(File.join(d, 'outside/outside.rb'), 'puts 2')
      assert_includes(
        assert_raises(ArgumentError) do
          Judges::Judges.new(inner, nil, Loog::NULL).get('../outside')
        end.message,
        'direct subdirectory'
      )
    end
  end

  def test_refuses_nested_subdirectory_in_get
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'a/nested/nested.rb'), 'puts 1')
      assert_includes(
        assert_raises(ArgumentError) do
          Judges::Judges.new(d, nil, Loog::NULL).get('a/nested')
        end.message,
        'direct subdirectory'
      )
    end
  end

  def test_refuses_dot_and_parent_in_get
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'a/a.rb'), 'puts 1')
      js = Judges::Judges.new(d, nil, Loog::NULL)
      ['.', '..', ''].each do |name|
        assert_raises(ArgumentError) { js.get(name) }
      end
    end
  end

  def test_rejects_escaped_subpath_in_get
    Dir.mktmpdir do |d|
      inner = File.join(d, 'judges')
      save_it(File.join(inner, 'alpha/alpha.rb'), 'puts 1')
      save_it(File.join(d, 'escape/escape.rb'), 'puts 2')
      js = Judges::Judges.new(inner, nil, Loog::NULL)
      assert_equal('alpha', js.get('alpha/').name)
      assert_raises(ArgumentError) { js.get('alpha/../../escape') }
    end
  end

  def test_discovers_judges_with_brackets
    Dir.mktmpdir do |d|
      root = File.join(d, 'repo[1]', 'judges')
      save_it(File.join(root, 'alpha/alpha.rb'), 'puts 1')
      save_it(File.join(root, 'beta/beta.rb'), 'puts 2')
      assert_equal(%w[beta alpha], Judges::Judges.new(root, nil, Loog::NULL, boost: ['beta']).each.to_a.map(&:name))
    end
  end

  def test_discovers_judges_with_braces
    Dir.mktmpdir do |d|
      root = File.join(d, 'suite{a,b}', 'judges')
      save_it(File.join(root, 'gamma/gamma.rb'), 'puts 1')
      assert_equal(['gamma'], Judges::Judges.new(root, nil, Loog::NULL).each.to_a.map(&:name))
    end
  end

  def test_runs_judge_under_brackets
    Dir.mktmpdir do |d|
      root = File.join(d, 'work[0-9]', 'judges')
      save_it(File.join(root, 'delta/delta.rb'), '$fb.insert.tag = "ok"')
      fb = Factbase.new
      Judges::Judges.new(root, nil, Loog::NULL).each { |j| j.run(fb, {}, {}, {}) }
      assert_equal(1, fb.size)
      assert_equal('ok', fb.query('(always)').each.first.tag)
    end
  end
end
