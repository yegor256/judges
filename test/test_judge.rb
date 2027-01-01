# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'factbase'
require 'loog'
require 'tmpdir'
require_relative '../lib/judges'
require_relative '../lib/judges/judge'
require_relative '../lib/judges/options'
require_relative 'test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestJudge < Minitest::Test
  def test_basic_run
    Dir.mktmpdir do |d|
      save_it(File.join(d, "#{File.basename(d)}.rb"), '$fb.insert')
      fb = Factbase.new
      Judges::Judge.new(d, nil, Loog::NULL).run(fb, {}, {}, {})
      assert_equal(1, fb.size)
    end
  end

  def test_restores_env_after_run
    Dir.mktmpdir do |d|
      save_it(File.join(d, "#{File.basename(d)}.rb"), "raise 'no option' if ENV['ZRCY_LEAK'].nil?")
      Judges::Judge.new(d, nil, Loog::NULL).run(Factbase.new, {}, {}, Judges::Options.new(['zrcy_leak=s3cr3t']))
      assert_nil(ENV.fetch('ZRCY_LEAK', nil))
    end
  end

  def test_keeps_reserved_names_out_of_env
    Dir.mktmpdir do |d|
      save_it(File.join(d, "#{File.basename(d)}.rb"), '$fb.insert')
      Judges::Judge.new(d, nil, Loog::NULL).run(Factbase.new, {}, {}, Judges::Options.new(['path=/nowhere']))
      refute_equal('/nowhere', ENV.fetch('PATH', nil))
    end
  end

  def test_run_isolated
    Dir.mktmpdir do |d|
      save_it(File.join(d, "#{File.basename(d)}.rb"), '$fb.insert')
      judge = Judges::Judge.new(d, nil, Loog::NULL)
      one = Factbase.new
      judge.run(one, {}, {}, {})
      assert_equal(1, one.size)
      two = Factbase.new
      judge.run(two, {}, {}, {})
      assert_equal(1, two.size)
    end
  end

  def test_hides_constants_of_one_judge_from_another
    Dir.mktmpdir do |d|
      first = File.join(d, 'first')
      save_it(File.join(first, 'first.rb'), 'FIRST_LIMIT = 42')
      second = File.join(d, 'second')
      save_it(File.join(second, 'second.rb'), '$local[:seen] = defined?(FIRST_LIMIT) && FIRST_LIMIT')
      local = {}
      Judges::Judge.new(first, nil, Loog::NULL).run(Factbase.new, {}, {}, {})
      Judges::Judge.new(second, nil, Loog::NULL).run(Factbase.new, {}, local, {})
      assert_nil(local[:seen], 'A constant of one judge must not be visible to another one')
    end
  end

  def test_passes_local_vars_between_tests
    Dir.mktmpdir do |d|
      save_it(
        File.join(d, "#{File.basename(d)}.rb"),
        '
        $local[:foo] = 42 if $local[:foo].nil?
        $local[:foo] = $local[:foo] + 1
        '
      )
      judge = Judges::Judge.new(d, nil, Loog::NULL)
      local = {}
      judge.run(Factbase.new, {}, local, {})
      judge.run(Factbase.new, {}, local, {})
      judge.run(Factbase.new, {}, local, {})
      assert_equal(45, local[:foo])
    end
  end

  def test_keeps_log_buffers_independent
    Dir.mktmpdir do |root|
      dir = File.join(root, 'report')
      save_it(File.join(dir, 'report.rb'), '$loog.info($local.fetch(:message))')
      original = Loog::Buffer.new
      left = Loog::Buffer.new
      right = Loog::Buffer.new
      judge = Judges::Judge.new(dir, nil, original)
      copies = [left, right].map { |out| judge.with_loog(out) }
      copies.first.run(Factbase.new, {}, { message: 'pack-one' }, {})
      copies.last.run(Factbase.new, {}, { message: 'pack-two' }, {})
      judge.run(Factbase.new, {}, { message: 'pack-three' }, {})
      assert_equal(['pack-one'], left.to_s.scan(/pack-\w+/))
      assert_equal(['pack-two'], right.to_s.scan(/pack-\w+/))
      assert_equal(['pack-three'], original.to_s.scan(/pack-\w+/))
    end
  end

  def test_keeps_context_with_a_new_log
    Dir.mktmpdir do |root|
      dir = File.join(root, 'report')
      lib = File.join(root, 'lib')
      save_it(File.join(lib, 'helper.rb'), '$local[:loaded] = $judge')
      save_it(File.join(dir, 'report.rb'), '$local[:start] = $epoch')
      start = Time.utc(2025, 7, 3)
      local = {}
      Judges::Judge.new(dir, lib, Loog::NULL, epoch: start).with_loog(Loog::Buffer.new).run(Factbase.new, {}, local, {})
      assert_equal('report', local[:loaded])
      assert_equal(start, local[:start])
    end
  end

  def test_preserves_the_epoch_zone
    Dir.mktmpdir do |dir|
      save_it(File.join(dir, 'format/format.rb'), '$epoch.localtime("-08:00")')
      save_it(File.join(dir, 'report/report.rb'), '$local[:day] = $epoch.strftime("%F")')
      start = Time.new(2026, 1, 1, 1, 0, 0, '+00:00')
      local = {}
      fb = Factbase.new
      Judges::Judge.new(File.join(dir, 'format'), nil, Loog::NULL, epoch: start).run(fb, {}, {}, {})
      Judges::Judge.new(File.join(dir, 'report'), nil, Loog::NULL, epoch: start).run(fb, {}, local, {})
      assert_equal('2026-01-01', local[:day])
      assert_equal(0, start.utc_offset)
    end
  end

  def test_sets_judge_value_correctly
    Dir.mktmpdir do |d|
      j = 'this_is_it'
      dir = File.join(d, j)
      save_it(File.join(dir, "#{j}.rb"), '$loog.info("judge=" + $judge)')
      log = Loog::Buffer.new
      Judges::Judge.new(dir, nil, log).run(Factbase.new, {}, {}, {})
      assert_includes(log.to_s, "judge=#{j}")
    end
  end

  def test_sets_start_value_correctly
    Dir.mktmpdir do |d|
      j = 'this_is_it'
      dir = File.join(d, j)
      save_it(File.join(dir, "#{j}.rb"), "$loog.info(\"epoch=\#{$epoch}\")")
      log = Loog::Buffer.new
      time = Time.now
      Judges::Judge.new(dir, nil, log, epoch: time).run(Factbase.new, {}, {}, {})
      assert_includes(log.to_s, "epoch=#{time}")
    end
  end

  def test_loads_only_files_from_the_library
    Dir.mktmpdir do |dir|
      lib = File.join(dir, 'lib')
      FileUtils.mkdir_p(File.join(lib, 'archive.rb'))
      save_it(File.join(lib, 'helper.rb'), '$global[:answer] = 42')
      save_it(File.join(dir, "#{File.basename(dir)}.rb"), '$fb.insert.value = $global.fetch(:answer)')
      fb = Factbase.new
      Judges::Judge.new(dir, lib, Loog::NULL).run(fb, {}, {}, {})
      assert_equal(42, fb.query('(always)').first.value)
    end
  end

  def test_sets_kickoff_value_correctly
    Dir.mktmpdir do |d|
      j = 'this_is_it'
      dir = File.join(d, j)
      save_it(File.join(dir, "#{j}.rb"), '$local[:kickoff] = $kickoff')
      local = {}
      before = Time.now
      Judges::Judge.new(dir, nil, Loog::NULL, epoch: before - 60).run(Factbase.new, {}, local, {})
      kickoff = local[:kickoff]
      assert_kind_of(Time, kickoff, 'The judge must see $kickoff')
      assert_operator(kickoff, :>=, before, '$kickoff must not be earlier than the start of the run')
      assert_operator(kickoff, :<=, Time.now, '$kickoff must not be later than the end of the run')
    end
  end

  def test_with_broken_ruby_syntax
    assert_raises(StandardError) do
      Dir.mktmpdir do |d|
        dir = File.join(d, 'judges')
        save_it(File.join(dir, "#{File.basename(d)}.rb"), 'this$is$broken$syntax')
        Judges::Judge.new(dir, lib, Loog::NULL).run(Factbase.new, {}, {}, {})
      end
    end
  end

  def test_with_runtime_ruby_error
    assert_raises(StandardError) do
      Dir.mktmpdir do |d|
        dir = File.join(d, 'judges')
        save_it(File.join(dir, "#{File.basename(d)}.rb"), 'a < 1')
        Judges::Judge.new(dir, lib, Loog::NULL).run(Factbase.new, {}, {}, {})
      end
    end
  end

  def test_with_standard_error
    assert_raises(StandardError) do
      Dir.mktmpdir do |d|
        dir = File.join(d, 'judges')
        save_it(File.join(dir, "#{File.basename(d)}.rb"), 'raise "intentional"')
        Judges::Judge.new(dir, lib, Loog::NULL).run(Factbase.new, {}, {}, {})
      end
    end
  end

  def test_finds_tests_in_directory_with_brackets
    Dir.mktmpdir do |d|
      dir = File.join(d, 'judge[special]path')
      FileUtils.mkdir_p(dir)
      File.write(File.join(dir, 'judge[special]path.rb'), '$fb.insert.foo = 42')
      File.write(File.join(dir, 'test1.yml'), 'before: []')
      File.write(File.join(dir, 'test2.yml'), 'before: []')
      tests = Judges::Judge.new(dir, nil, Loog::NULL).tests
      assert_equal(2, tests.size)
      assert_includes(tests.map { |t| File.basename(t) }, 'test1.yml')
      assert_includes(tests.map { |t| File.basename(t) }, 'test2.yml')
    end
  end

  def test_ignores_pack_directories
    Dir.mktmpdir do |dir|
      pack = File.join(dir, 'active.yml')
      save_it(pack, 'input: []')
      save_it(File.join(dir, 'archive.yml/old.yml'), 'input: []')
      assert_equal([pack], Judges::Judge.new(dir, nil, Loog::NULL).tests)
    end
  end

  def test_finds_script_in_directory_with_brackets
    Dir.mktmpdir do |d|
      name = 'judge[v1]'
      dir = File.join(d, name)
      FileUtils.mkdir_p(dir)
      File.write(File.join(dir, "#{name}.rb"), '$fb.insert.bar = 1')
      assert_equal("#{name}.rb", Judges::Judge.new(dir, nil, Loog::NULL).script)
    end
  end

  def test_tests_are_sorted_in_directory_with_brackets
    Dir.mktmpdir do |d|
      name = 'judge[0-9]'
      dir = File.join(d, name)
      FileUtils.mkdir_p(dir)
      File.write(File.join(dir, "#{name}.rb"), '$fb.insert')
      File.write(File.join(dir, 'c.yml'), '')
      File.write(File.join(dir, 'a.yml'), '')
      File.write(File.join(dir, 'b.yml'), '')
      assert_equal(%w[a.yml b.yml c.yml], Judges::Judge.new(dir, nil, Loog::NULL).tests.map { |f| File.basename(f) })
    end
  end

  def test_runs_with_lib_in_bracket_path
    Dir.mktmpdir do |d|
      name = 'judge[custom]'
      dir = File.join(d, name)
      lib = File.join(dir, 'lib')
      FileUtils.mkdir_p(lib)
      File.write(File.join(lib, 'helper.rb'), 'module CustomHelper; VALUE = 99; end')
      File.write(File.join(dir, "#{name}.rb"), '$fb.insert.num = CustomHelper::VALUE')
      fb = Factbase.new
      Judges::Judge.new(dir, lib, Loog::NULL).run(fb, {}, {}, {})
      assert_equal(1, fb.size)
      assert_equal(99, fb.query('(always)').each.first.num)
    end
  end
end
