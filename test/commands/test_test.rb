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
  def test_skips_xml_for_empty_expectations
    Dir.mktmpdir do |dir|
      save_it(File.join(dir, 'foo/foo.rb'), '$fb.insert.what = "tested"')
      save_it(File.join(dir, 'foo/verify.rb'), 'raise "missing fact" unless $fb.size == 1')
      save_it(File.join(dir, 'foo/pack.yml'), "expected: []\nafter: [verify.rb]")
      loog = Loog::Buffer.new
      Factbase::ToXML.stub(:new, ->(_) { flunk('Empty expectations must not serialize the factbase') }) do
        Judges::Test.new(loog).run({}, [dir])
      end
      assert_includes(loog.to_s, '1 tests passed')
    end
  end

  def test_runs_pack_with_quoted_false_skip
    Dir.mktmpdir do |dir|
      save_it(File.join(dir, 'foo/foo.rb'), '$fb.insert.what = "tested"')
      save_it(File.join(dir, 'foo/active.yml'), "skip: 'false'\nexpected:\n  - /fb/f[what='missing']")
      save_it(File.join(dir, 'foo/control.yml'), "skip: false\nexpected:\n  - /fb/f[what='tested']")
      loog = Loog::Buffer.new
      assert_raises(StandardError) { Judges::Test.new(loog).run({}, [dir]) }
      assert_match(%r{foo/active\s+\S+\s+ERROR}, loog.to_s)
      assert_match(%r{foo/control\s+\S+\s+OK}, loog.to_s)
    end
  end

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

  def test_pack_timing_after_clock_rewind
    Dir.mktmpdir do |dir|
      save_it(File.join(dir, 'foo/foo.rb'), '$fb.insert.what = "tested"')
      save_it(File.join(dir, 'foo/pack.yml'), "expected:\n  - /fb/f[what='tested']\n")
      loog = Loog::Buffer.new
      wall = Time.utc(2026, 1, 1)
      Time.stub(:now, -> { wall -= 10 }) do
        Judges::Test.new(loog).run({}, [dir])
      end
      assert_match(%r{foo/pack\s+\d+\.\d{3}\s+OK}, loog.to_s)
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

  def test_rejects_recovered_xml_in_xpath
    Dir.mktmpdir do |dir|
      save_it(File.join(dir, 'foo/foo.rb'), '$fb.insert.what = "b\x01ad"')
      save_it(File.join(dir, 'foo/check.yml'), "expected:\n  - /fb/f[what='bad']")
      loog = Loog::Buffer.new
      assert_raises(StandardError) { Judges::Test.new(loog).run({}, [dir]) }
      assert_includes(loog.to_s, 'foo/check')
      assert_includes(loog.to_s, 'Invalid XML')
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

  def test_restores_directory_after_pack_assertions
    cwd = Dir.pwd
    Dir.mktmpdir do |dir|
      save_it(File.join(dir, 'foo/foo.rb'), 'nil')
      save_it(File.join(dir, 'foo/a.yml'), 'after: [enter.rb, check.rb]')
      save_it(File.join(dir, 'foo/enter.rb'), "Dir.chdir(#{dir.inspect})")
      save_it(File.join(dir, 'foo/check.rb'), "raise 'wrong directory' unless File.identical?('.', #{dir.inspect})")
      save_it(File.join(dir, 'foo/b.yml'), 'after: [original.rb]')
      save_it(File.join(dir, 'foo/original.rb'), "raise 'directory leaked' unless File.identical?('.', #{cwd.inspect})")
      loog = Loog::Buffer.new
      Judges::Test.new(loog).run({}, [dir])
      assert_includes(loog.to_s, '2 tests passed')
      assert_equal(cwd, Dir.pwd)
    ensure
      Dir.chdir(cwd) unless File.identical?('.', cwd)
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

  def test_preserves_pack_environment
    key = 'JUDGES_AFTER_PACK_MODE'
    previous = ENV.fetch(key, nil)
    ENV[key] = 'original'
    Dir.mktmpdir do |dir|
      save_it(File.join(dir, 'foo/foo.rb'), '')
      save_it(File.join(dir, 'foo/a.yml'), "after: [set.rb, check.rb]\n")
      save_it(File.join(dir, 'foo/set.rb'), "ENV['#{key}'] = 'temporary'")
      save_it(File.join(dir, 'foo/check.rb'), "raise unless ENV['#{key}'] == 'temporary'")
      save_it(File.join(dir, 'foo/b.yml'), "after: [verify.rb]\n")
      save_it(File.join(dir, 'foo/verify.rb'), "raise unless ENV['#{key}'] == 'original'")
      Judges::Test.new(Loog::NULL).run({}, [dir])
      assert_equal('original', ENV.fetch(key))
    end
  ensure
    ENV[key] = previous
  end

  def test_restores_environment_on_failure
    key = 'JUDGES_AFTER_PACK_MODE'
    previous = ENV.delete(key)
    Dir.mktmpdir do |dir|
      save_it(File.join(dir, 'foo/foo.rb'), '')
      save_it(File.join(dir, 'foo/a.yml'), "after: [broken.rb]\n")
      save_it(File.join(dir, 'foo/broken.rb'), "ENV['#{key}'] = 'temporary'\nraise 'broken assertion'")
      assert_raises(StandardError) { Judges::Test.new(Loog::NULL).run({}, [dir]) }
      refute(ENV.key?(key), 'the failing assertion left its environment variable behind')
    end
  ensure
    ENV[key] = previous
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

  def test_rejects_an_invalid_library_path
    Dir.mktmpdir do |dir|
      jobs = File.join(dir, 'jobs')
      file = File.join(dir, 'file')
      save_it(file, 'not a directory')
      save_it(File.join(jobs, 'foo/foo.rb'), "raise 'bad input'")
      save_it(File.join(jobs, 'foo/x.yml'), 'expected_failure: true')
      { File.join(dir, 'nolib') => 'is absent', file => 'is not a directory' }.each do |lib, message|
        error = assert_raises(StandardError) { Judges::Test.new(Loog::NULL).run({ 'lib' => lib }, [jobs]) }
        assert_includes(error.message, File.basename(lib))
        assert_includes(error.message, message)
      end
    end
  end

  def test_rejects_a_helper_that_exits
    Dir.mktmpdir do |dir|
      jobs = File.join(dir, 'jobs')
      lib = File.join(dir, 'lib')
      save_it(File.join(jobs, 'foo/foo.rb'), "raise 'bad input'")
      save_it(File.join(jobs, 'foo/x.yml'), 'expected_failure: true')
      save_it(File.join(lib, 'loader.rb'), 'exit(1)')
      loog = Loog::Buffer.new
      assert_raises(StandardError) { Judges::Test.new(loog).run({ 'lib' => lib }, [jobs]) }
      assert_includes(loog.to_s, 'Failed to load')
      assert_includes(loog.to_s, 'loader.rb')
    end
  end

  def test_rejects_a_library_failure
    Dir.mktmpdir do |dir|
      jobs = File.join(dir, 'jobs')
      lib = File.join(dir, 'lib')
      helper = File.join(lib, 'loader.rb')
      marker = File.join(dir, 'ran')
      save_it(File.join(jobs, 'foo/foo.rb'), "File.write(#{marker.inspect}, 'yes'); raise 'bad input'")
      save_it(File.join(jobs, 'foo/x.yml'), 'expected_failure: [bad input]')
      save_it(helper, "raise 'bad input'")
      assert_raises(StandardError) { Judges::Test.new(Loog::NULL).run({ 'lib' => lib }, [jobs]) }
      refute_path_exists(marker)
      save_it(helper, 'nil')
      Judges::Test.new(Loog::NULL).run({ 'lib' => lib }, [jobs])
      assert_equal('yes', File.read(marker))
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

  def test_with_skipping_judge
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'raise "skip";')
      save_it(
        File.join(d, 'foo/x.yml'),
        <<-YAML
        input: []
        expected:
          - /fb[not(f)]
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

  def test_rejects_empty_failure_patterns
    Dir.mktmpdir do |dir|
      save_it(File.join(dir, 'foo/foo.rb'), 'raise "different error"')
      ['null', "''"].each do |item|
        save_it(File.join(dir, 'foo/check.yml'), "expected_failure: [wanted, #{item}]")
        loog = Loog::Buffer.new
        assert_raises(StandardError) { Judges::Test.new(loog).run({}, [dir]) }
        assert_includes(loog.to_s, 'expected_failure')
      end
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

  def test_matches_a_nested_timeout
    Dir.mktmpdir do |dir|
      save_it(File.join(dir, 'foo/foo.rb'), "raise Timeout::Error, 'queue wait expired'")
      save_it(File.join(dir, 'foo/x.yml'), "timeout: 30\nexpected_failure: [queue wait expired]\n")
      save_it(File.join(dir, 'foo/untimed.yml'), "expected_failure: [queue wait expired]\n")
      loog = Loog::Buffer.new
      Judges::Test.new(loog).run({}, [dir])
      assert_includes(loog.to_s, '2 tests passed')
    end
  end

  def test_rejects_an_expired_pack
    Dir.mktmpdir do |dir|
      save_it(File.join(dir, 'foo/foo.rb'), 'sleep(5)')
      save_it(File.join(dir, 'foo/x.yml'), "timeout: 0.1\nexpected_failure: true\n")
      loog = Loog::Buffer.new
      assert_raises(StandardError) { Judges::Test.new(loog).run({}, [dir]) }
      assert_includes(loog.to_s, 'Test timed out after 0.1 seconds')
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

  def test_isolates_repeated_strings
    Dir.mktmpdir do |dir|
      save_it(
        File.join(dir, 'foo/foo.rb'),
        <<~RUBY
          first = $fb.query('(eq _id 1)').each.first
          first.label.upcase!
          first['tag'].last.upcase!
        RUBY
      )
      save_it(
        File.join(dir, 'foo/twice.yml'),
        <<~YAML
          repeat: 2
          input:
            - _id: 1
              label: alpha
              tag: [one, two]
          expected:
            - /fb/f[_id=1 and label='ALPHA' and tag/v[2]='TWO']
            - /fb/f[_id=2 and label='alpha' and tag/v[2]='two']
        YAML
      )
      loog = Loog::Buffer.new
      Judges::Test.new(loog).run({}, [dir])
      assert_includes(loog.to_s, '1 tests passed')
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

  def test_checks_each_run_for_quoted_false
    Dir.mktmpdir do |dir|
      save_it(File.join(dir, 'sample/sample.rb'), '$fb.insert.value = 42')
      pack = File.join(dir, 'sample/twice.yml')
      yaml = "runs: 2\nexpected:\n  - /fb[count(f)=2]\n"
      save_it(pack, "#{yaml}assert_once: 'true'\n")
      Judges::Test.new(Loog::NULL).run({}, [dir])
      save_it(pack, "#{yaml}assert_once: 'false'\n")
      log = Loog::Buffer.new
      assert_raises(StandardError) { Judges::Test.new(log).run({}, [dir]) }
      assert_includes(log.to_s, "doesn't match '/fb[count(f)=2]'")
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

  def test_summary_shows_skipped_when_skip_true
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.bar = 4')
      save_it(
        File.join(d, 'foo/skipped.yml'),
        "skip: true\nexpected:\n  - /fb/f[bar='99']"
      )
      save_it(
        File.join(d, 'foo/passed.yml'),
        "input: []\nexpected:\n  - /fb/f[bar='4']"
      )
      loog = Loog::Buffer.new
      Judges::Test.new(loog).run({}, [d])
      assert_match(%r{foo/skipped\s+[\d.]+\s+SKIPPED}, loog.to_s)
      assert_match(%r{foo/passed\s+[\d.]+\s+OK}, loog.to_s)
      refute_match(%r{foo/skipped\s+[\d.]+\s+OK}, loog.to_s)
    end
  end

  def test_summary_shows_skipped_on_disable
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.bar = 4')
      save_it(
        File.join(d, 'foo/slow.yml'),
        "category: slow\nexpected:\n  - /fb/f[bar='99']"
      )
      save_it(
        File.join(d, 'foo/fast.yml'),
        "category: fast\ninput: []\nexpected:\n  - /fb/f[bar='4']"
      )
      loog = Loog::Buffer.new
      Judges::Test.new(loog).run({ 'disable' => ['slow'] }, [d])
      assert_match(%r{foo/slow\s+[\d.]+\s+SKIPPED}, loog.to_s)
      assert_match(%r{foo/fast\s+[\d.]+\s+OK}, loog.to_s)
      refute_match(%r{foo/slow\s+[\d.]+\s+OK}, loog.to_s)
    end
  end

  def test_summary_shows_skipped_alongside_error
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.bar = 4')
      save_it(
        File.join(d, 'foo/skipped.yml'),
        "skip: true\nexpected:\n  - /fb/f[bar='99']"
      )
      save_it(
        File.join(d, 'foo/failed.yml'),
        "input: []\nexpected:\n  - /fb/f[bar='99']"
      )
      loog = Loog::Buffer.new
      Judges::Test.new(loog).run({ 'quiet' => true }, [d])
      assert_match(%r{foo/skipped\s+[\d.]+\s+SKIPPED}, loog.to_s)
      assert_match(%r{foo/failed\s+[\d.]+\s+ERROR}, loog.to_s)
      refute_match(%r{foo/skipped\s+[\d.]+\s+OK}, loog.to_s)
    end
  end
end
