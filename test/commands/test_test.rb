# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'loog'
require_relative '../../lib/judges'
require_relative '../../lib/judges/commands/test'
require_relative '../test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestTest < Minitest::Test
  def test_positive
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.query("(eq foo 42)").each { |f| f.bar = 4 }')
      save_it(
        File.join(d, 'foo/something.yml'),
        <<-YAML
        input:
          -
            foo: 42
        expected:
          - /fb[count(f)=1]
          - /fb/f[foo='42']
          - /fb/f[bar='4']
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_refuses_a_judge_name_that_matches_nothing
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.bar = 4')
      save_it(
        File.join(d, 'foo/something.yml'),
        <<-YAML
        input: []
        expected:
          - /fb[count(f)=1]
        YAML
      )
      e =
        assert_raises(StandardError) do
          Judges::Test.new(Loog::NULL).run({ 'judge' => ['nosuchjudge'] }, [d])
        end
      assert_includes(e.message, 'No judge matches --judge=nosuchjudge', e.message)
      assert_includes(e.message, 'foo', e.message)
    end
  end

  def test_negative
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.query("(eq foo 42)").each { |f| f.bar = 4 }')
      save_it(
        File.join(d, 'foo/something.yml'),
        <<-YAML
        input:
          -
            foo: 42
        expected:
          - /fb[count(f)=1]
          - /fb/f[foo='42']
          - /fb/f[bar='5']
        YAML
      )
      loog = Loog::Buffer.new
      assert_raises(StandardError) do
        Judges::Test.new(loog).run({}, [d])
      end
      assert_includes(loog.to_s, "/fb/f[bar='5']", loog.to_s)
    end
  end

  def test_reports_unparsable_pack_as_one_failure
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.bar = 4')
      save_it(File.join(d, 'foo/broken.yml'), "input:\n  - foo: 42\n \tbad: yes\n")
      save_it(
        File.join(d, 'foo/good.yml'),
        <<-YAML
        input:
          -
            foo: 42
        expected:
          - /fb[count(f)=2]
        YAML
      )
      assert_includes(
        assert_raises(StandardError) { Judges::Test.new(Loog::NULL).run({}, [d]) }.message,
        '1 tests failed'
      )
    end
  end

  def test_with_options
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = $options.bar')
      save_it(
        File.join(d, 'foo/something.yml'),
        <<-YAML
        input: []
        options:
          bar: 42
        expected:
          - /fb[count(f)=1]
          - /fb/f[foo='42']
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_keeps_every_value_of_a_list_in_input
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.query("(exists many)").each { |f| f.seen = f["many"].join(",") }')
      save_it(
        File.join(d, 'foo/something.yml'),
        <<-YAML
        input:
          -
            many: [1, 2, -10]
        expected:
          - /fb[count(f)=1]
          - /fb/f[seen='1,2,-10']
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_with_before
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'first/first.rb'), 'x = $fb.size; $fb.insert.foo = x')
      save_it(File.join(d, 'second/second.rb'), '$fb.insert.bar = 55')
      save_it(
        File.join(d, 'second/something.yml'),
        <<-YAML
        input:
          -
            hi: 42
        before:
          - first
        expected:
          - /fb[count(f)=3]
          - /fb/f[hi=42]
          - /fb/f[foo=1]
          - /fb/f[bar=55]
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_one_judge_negative
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        expected:
          - /fb[count(f)=1]
        YAML
      )
      e =
        assert_raises(StandardError) do
          Judges::Test.new(Loog::NULL).run({ 'judge' => ['foo'] }, [d])
        end
      assert_includes(e.message, 'failed', e.message)
    end
  end

  def test_with_after_assertion
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42;')
      save_it(File.join(d, 'foo/assert.rb'), 'raise unless $fb.size == 1')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        after:
          - assert.rb
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_assert_once_honored
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        runs: 3
        assert_once: false
        input: []
        expected:
          - /fb/f[foo = 42]
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_runs_flag_overrides_runs_of_the_pack
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = $fb.size')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        runs: 1
        input: []
        expected:
          - /fb[count(f)=3]
        YAML
      )
      loog = Loog::Buffer.new
      Judges::Test.new(loog).run({ 'runs' => 3 }, [d])
      assert_includes(loog.to_s, 'All 1 judge(s) and 1 tests passed', loog.to_s)
    end
  end

  def test_with_expected_failure
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'raise "this is intentional";')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        expected_failure:
          - intentional
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_with_expected_failure_no_string
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'raise "this is intentional";')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        expected_failure: true
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_empty_expected_failure_pass
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        expected_failure: []
        expected:
          - /fb/f[foo='42']
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_empty_expected_failure_fail
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'raise "boom error"')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        expected_failure: []
        YAML
      )
      loog = Loog::Buffer.new
      assert_raises(StandardError) do
        Judges::Test.new(loog).run({}, [d])
      end
      assert_includes(loog.to_s, 'boom error')
    end
  end

  def test_with_expected_failure_integer
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'raise "HTTP 404 not found";')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        expected_failure:
          - 404
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_with_expected_failure_integer_mismatch
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'raise "HTTP 500 error";')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        expected_failure:
          - 404
        YAML
      )
      loog = Loog::Buffer.new
      assert_raises(StandardError) do
        Judges::Test.new(loog).run({}, [d])
      end
      assert_includes(loog.to_s, 'not what was expected')
    end
  end

  def test_with_expected_failure_multiple_integers
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'raise "Gateway error: 502";')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        expected_failure:
          - 500
          - 502
          - 504
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_with_timeout_success
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        timeout: 5
        expected:
          - /fb[count(f)=1]
          - /fb/f[foo='42']
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_refuses_an_infinite_timeout
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        timeout: .inf
        YAML
      )
      loog = Loog::Buffer.new
      assert_includes(
        assert_raises(StandardError) do
          Judges::Test.new(loog).run({}, [d])
        end.message,
        '1 tests failed'
      )
      assert_includes(loog.to_s, 'A finite timeout is expected')
    end
  end

  def test_with_timeout_failure
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'sleep(10)')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        timeout: 1
        YAML
      )
      assert_raises(StandardError) do
        Judges::Test.new(Loog::NULL).run({}, [d])
      end
    end
  end

  def test_with_timeout_in_after_script
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(File.join(d, 'foo/assert.rb'), 'sleep(10)')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        timeout: 1
        after:
          - assert.rb
        YAML
      )
      assert_raises(StandardError) do
        Judges::Test.new(Loog::NULL).run({}, [d])
      end
    end
  end

  def test_ellipsized_long_script_name
    Dir.mktmpdir do |d|
      save_it(
        File.join(d, 'code-contribution-was-rewarded/code-contribution-was-rewarded.rb'),
        '$fb.query("(always)")'
      )
      save_it(File.join(d, 'code-contribution-was-rewarded/contributed-many.yml'), 'input:')
      save_it(File.join(d, 'code-contribution-was-rewarded/reward-contribution-with-review.yml'), 'input:')
      loog = Loog::Buffer.new
      Judges::Test.new(loog).run({}, [d])
      loog.to_s.then do |o|
        assert_match('code-contribution-was-rewarded/contributed-many', o)
        assert_match('code-contribution-was-re...ontribution-with-review', o)
      end
    end
  end

  def test_rejects_directory_without_its_own_script
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 1')
      save_it(File.join(d, 'bar/baz.rb'), '$fb.insert.bar = 1')
      assert_includes(
        assert_raises(StandardError) { Judges::Test.new(Loog::NULL).run({}, [d]) }.message,
        'bar/bar.rb is absent'
      )
    end
  end

  def test_goes_on_after_broken_after_script
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'aaa/aaa.rb'), '$fb.insert.foo = 1')
      save_it(File.join(d, 'aaa/x.yml'), "after:\n  - absent.rb")
      save_it(File.join(d, 'bbb/bbb.rb'), '$fb.insert.foo = 1')
      save_it(File.join(d, 'bbb/broken.rb'), 'this is (( broken')
      save_it(File.join(d, 'bbb/y.yml'), "after:\n  - broken.rb")
      save_it(File.join(d, 'ccc/ccc.rb'), '$fb.insert.foo = 1')
      save_it(File.join(d, 'ccc/z.yml'), 'input: []')
      loog = Loog::Buffer.new
      assert_raises(StandardError) { Judges::Test.new(loog).run({}, [d]) }
      assert_equal(%w[ERROR ERROR OK], %w[aaa/x bbb/y ccc/z].map { |t| loog.to_s[/#{t}\s+\S+\s+(\w+)/, 1] })
    end
  end

  def test_shares_global_with_before_judge
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'setup/setup.rb'), '$global[:token] = "abc"')
      save_it(File.join(d, 'user/user.rb'), 'raise "no token" if $global[:token].nil?; $fb.insert.what = "user"')
      save_it(File.join(d, 'user/x.yml'), "before:\n  - setup\nexpected:\n  - /fb/f[what='user']")
      Judges::Test.new(Loog::NULL).run({ 'judge' => ['user'] }, [d])
      assert_path_exists(d)
    end
  end

  def test_accepts_a_correct_layout
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 1')
      save_it(File.join(d, 'foo/simple.yml'), "input:\nexpected:\n  - /fb[count(f)=1]")
      Judges::Test.new(Loog::NULL).run({}, [d])
    end
  end

  def test_renumbers_id_given_as_array
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.bar = 1')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        repeat: 2
        input:
          -
            _id: [7]
            foo: 1
        expected:
          - /fb[count(f[_id=1])=1]
          - /fb[count(f[_id=2])=1]
          - /fb[not(f[_id=7])]
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_escapes_dots_in_pack_name
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.bar = 1')
      save_it(File.join(d, 'foo/test.v1.yml'), "expected:\n  - /fb[f[bar=999]]\n")
      save_it(File.join(d, 'foo/testXv1.yml'), "expected:\n  - /fb[f[bar=1]]\n")
      loog = Loog::Buffer.new
      Judges::Test.new(loog).run({ 'judge' => ['foo/testXv1'] }, [d])
      assert_includes(loog.to_s, '1 tests passed')
      refute_includes(loog.to_s, 'test.v1')
    end
  end

  def test_escapes_brackets_and_parens
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.bar = 1')
      save_it(File.join(d, 'foo/case[1].yml'), "expected:\n  - /fb[f[bar=1]]\n")
      save_it(File.join(d, 'foo/unmatched(paren.yml'), "expected:\n  - /fb[f[bar=1]]\n")
      ['foo/case[1]', 'foo/unmatched(paren'].each do |target|
        loog = Loog::Buffer.new
        Judges::Test.new(loog).run({ 'judge' => [target] }, [d])
        assert_includes(loog.to_s, '1 tests passed')
      end
    end
  end

  def test_with_string_runs
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.bar = 1')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        runs: '2'
        input: []
        expected:
          - /fb[count(f)=2]
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_with_string_timeout
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        timeout: '5'
        expected:
          - /fb[count(f)=1]
          - /fb/f[foo='42']
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_with_string_timeout_in_after_script
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(File.join(d, 'foo/assert.rb'), 'raise unless $fb.size == 1')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        timeout: '5'
        after:
          - assert.rb
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_refuses_invalid_runs
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        runs: '0'
        YAML
      )
      loog = Loog::Buffer.new
      assert_includes(
        assert_raises(StandardError) do
          Judges::Test.new(loog).run({}, [d])
        end.message,
        '1 tests failed'
      )
      assert_match(%r{The 'runs' in .*foo/x\.yml must be a positive integer, while "0" \(String\) found}, loog.to_s)
    end
  end

  def test_refuses_negative_runs
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        runs: -1
        YAML
      )
      loog = Loog::Buffer.new
      assert_includes(
        assert_raises(StandardError) do
          Judges::Test.new(loog).run({}, [d])
        end.message,
        '1 tests failed'
      )
      assert_match(%r{The 'runs' in .*foo/x\.yml must be a positive integer, while -1 \(Integer\) found}, loog.to_s)
    end
  end

  def test_refuses_malformed_string_runs
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        runs: '2junk'
        YAML
      )
      loog = Loog::Buffer.new
      assert_includes(
        assert_raises(StandardError) do
          Judges::Test.new(loog).run({}, [d])
        end.message,
        '1 tests failed'
      )
      assert_match(
        %r{The 'runs' in .*foo/x\.yml must be a positive integer, while "2junk" \(String\) found},
        loog.to_s
      )
    end
  end

  def test_refuses_float_runs
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        runs: 1.5
        YAML
      )
      loog = Loog::Buffer.new
      assert_includes(
        assert_raises(StandardError) do
          Judges::Test.new(loog).run({}, [d])
        end.message,
        '1 tests failed'
      )
      assert_match(%r{The 'runs' in .*foo/x\.yml must be a positive integer, while 1\.5 \(Float\) found}, loog.to_s)
    end
  end

  def test_refuses_invalid_timeout
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        timeout: '0'
        YAML
      )
      loog = Loog::Buffer.new
      assert_includes(
        assert_raises(StandardError) do
          Judges::Test.new(loog).run({}, [d])
        end.message,
        '1 tests failed'
      )
      assert_match(
        %r{The 'timeout' in .*foo/x\.yml must be a positive integer, while "0" \(String\) found},
        loog.to_s
      )
    end
  end

  def test_refuses_negative_timeout
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        timeout: -5
        YAML
      )
      loog = Loog::Buffer.new
      assert_includes(
        assert_raises(StandardError) do
          Judges::Test.new(loog).run({}, [d])
        end.message,
        '1 tests failed'
      )
      assert_match(
        %r{The 'timeout' in .*foo/x\.yml must be a positive integer, while -5 \(Integer\) found},
        loog.to_s
      )
    end
  end

  def test_refuses_malformed_string_timeout
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        timeout: '5seconds'
        YAML
      )
      loog = Loog::Buffer.new
      assert_includes(
        assert_raises(StandardError) do
          Judges::Test.new(loog).run({}, [d])
        end.message,
        '1 tests failed'
      )
      assert_match(
        %r{The 'timeout' in .*foo/x\.yml must be a positive integer, while "5seconds" \(String\) found},
        loog.to_s
      )
    end
  end

  def test_refuses_float_timeout
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        timeout: 1.5
        YAML
      )
      loog = Loog::Buffer.new
      assert_includes(
        assert_raises(StandardError) do
          Judges::Test.new(loog).run({}, [d])
        end.message,
        '1 tests failed'
      )
      assert_match(
        %r{The 'timeout' in .*foo/x\.yml must be a positive integer, while 1\.5 \(Float\) found},
        loog.to_s
      )
    end
  end

  def test_with_string_repeat
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.bar = 1')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        repeat: '2'
        input:
          - what: y
        expected:
          - /fb[count(f)=3]
        YAML
      )
      Judges::Test.new(Loog::NULL).run({}, [d])
      assert_path_exists(d)
    end
  end

  def test_refuses_non_numeric_repeat
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        repeat: two
        input:
          - what: y
        YAML
      )
      loog = Loog::Buffer.new
      assert_includes(
        assert_raises(StandardError) do
          Judges::Test.new(loog).run({}, [d])
        end.message,
        '1 tests failed'
      )
      assert_match(
        %r{The 'repeat' in .*foo/x\.yml must be a positive integer, while "two" \(String\) found},
        loog.to_s
      )
    end
  end

  def test_refuses_float_repeat
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        repeat: 1.5
        input:
          - what: y
        YAML
      )
      loog = Loog::Buffer.new
      assert_includes(
        assert_raises(StandardError) do
          Judges::Test.new(loog).run({}, [d])
        end.message,
        '1 tests failed'
      )
      assert_match(%r{The 'repeat' in .*foo/x\.yml must be a positive integer, while 1\.5 \(Float\) found}, loog.to_s)
    end
  end

  def test_refuses_non_positive_repeat
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        repeat: 0
        input:
          - what: y
        YAML
      )
      loog = Loog::Buffer.new
      assert_includes(
        assert_raises(StandardError) do
          Judges::Test.new(loog).run({}, [d])
        end.message,
        '1 tests failed'
      )
      assert_match(%r{The 'repeat' in .*foo/x\.yml must be a positive integer, while 0 \(Integer\) found}, loog.to_s)
    end
  end

  def test_with_string_timeout_failure
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'sleep(10)')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        timeout: '1'
        YAML
      )
      loog = Loog::Buffer.new
      assert_raises(StandardError) do
        Judges::Test.new(loog).run({}, [d])
      end
      assert_includes(loog.to_s, 'Test timed out after 1 seconds')
    end
  end
end
