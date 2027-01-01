# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'factbase/to_xml'
require 'loog'
require 'loog/tee'
require 'nokogiri'
require 'webmock/minitest'
require_relative '../../lib/judges'
require_relative '../../lib/judges/commands/update'
require_relative '../test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestUpdate < Minitest::Test
  def test_keeps_events_sharing_the_summary_id
    [false, true].each do |log|
      Dir.mktmpdir do |dir|
        save_it(File.join(dir, 'foo/foo.rb'), 'nil')
        file = File.join(dir, 'base.fb')
        fb = Factbase.new
        event = fb.insert
        event._id = 7
        event.what = 'event'
        summary = fb.insert
        summary._id = 7
        summary.what = 'event' if log
        summary.what = 'judges-summary'
        File.binwrite(file, fb.export)
        Judges::Update.new(Loog::NULL).run({ 'log' => log, 'summary' => 'add', 'max-cycles' => 1 }, [dir, file])
        after = Factbase.new
        after.import(File.binread(file))
        assert_equal([['event'], ['judges-summary']], after.each.map { |fact| fact['what'] })
      end
    end
  end

  def test_rejects_churn_that_references_the_input
    links = %i[symlink hardlink]
    %i[same relative symlink hardlink missing].each do |mode|
      Dir.mktmpdir do |dir|
        save_it(File.join(dir, 'sample/sample.rb'), '$fb.insert.value = 42')
        file = File.join(dir, 'base.fb')
        original = Factbase.new.tap { |fb| fb.insert.value = 7 }.export
        File.binwrite(file, original) unless mode == :missing
        churn = file
        if links.include?(mode)
          churn = File.join(dir, 'churn.txt')
          File.public_send(mode == :symlink ? :symlink : :link, file, churn)
        elsif mode == :relative
          churn = File.join(dir, '.', 'base.fb')
        end
        assert_raises(ArgumentError) do
          Judges::Update.new(Loog::NULL).run({ 'churn' => churn, 'max-cycles' => 1 }, [dir, file])
        end
        if mode == :missing
          refute_path_exists(file)
        else
          assert_equal(original, File.binread(file))
        end
      end
    end
  end

  def test_rejects_churn_at_options_file
    Dir.mktmpdir do |dir|
      config = File.join(dir, 'options.txt')
      save_it(config, "team=blue\n")
      save_it(File.join(dir, 'foo/foo.rb'), '$fb.insert.tag = $options.team')
      file = File.join(dir, 'base.fb')
      linked = File.join(dir, 'churn.txt')
      File.link(config, linked)
      [config, linked].each do |churn|
        opts = { 'options-file' => config, 'churn' => churn, 'max-cycles' => 1 }
        assert_raises(ArgumentError) { Judges::Update.new(Loog::NULL).run(opts, [dir, file]) }
        assert_equal("team=blue\n", File.read(config))
        refute_path_exists(file)
      end
    end
  end

  def test_build_factbase_from_scratch
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'return if $fb.size > 2; $fb.insert.zzz = $options.foo_bar + 1')
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'option' => ['foo_bar=42'] }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      refute_empty(xml.xpath('/fb/f[zzz="43"]'), xml)
    end
  end

  def test_refuses_an_absent_lib_once
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'alpha/alpha.rb'), '$fb.insert.a = 1')
      save_it(File.join(d, 'beta/beta.rb'), '$fb.insert.b = 1')
      log = Loog::Buffer.new
      error =
        assert_raises(StandardError) do
          Judges::Update.new(log).run({ 'lib' => File.join(d, 'nosuch') }, [d, File.join(d, 'base.fb')])
        end
      assert_includes(error.message, 'is absent', error.message)
      refute_includes(log.to_s, 'Running alpha', log.to_s)
    end
  end

  def test_sets_epoch_to_update_start
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), "$loog.info(\"captured-epoch=\#{$epoch.class}\")")
      log = Loog::Buffer.new
      Judges::Update.new(log).run({}, [d, File.join(d, 'base.fb')])
      assert_includes(log.to_s, 'captured-epoch=Time')
    end
  end

  def test_with_only_one_judge
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'return if $fb.size > 2; $fb.insert')
      save_it(File.join(d, 'bar/bar.rb'), '-&- bug here -&-')
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'judge' => ['foo'] }, [d, file])
      assert_path_exists(file)
      assert_raises(StandardError) { Judges::Update.new(Loog::NULL).run({}, [d, file]) }
    end
  end

  def test_cancels_slow_execution
    Dir.mktmpdir do |d|
      100.times do |i|
        save_it(File.join(d, "foo-#{i}/foo-#{i}.rb"), '$fb.insert.foo = 0.05; sleep 2;')
      end
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'lifetime' => 2, 'timeout' => 0.1, 'quiet' => true }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      refute_empty(xml.xpath('/fb/f[foo]'), xml)
      assert_operator(xml.xpath('/fb/f[foo]').size, :<, 100)
    end
  end

  def test_exports_after_overlapping_timeouts
    Dir.mktmpdir do |d|
      save_it(
        File.join(d, 'foo/foo.rb'),
        '$fb.insert.foo = 1; Thread.handle_interrupt(Exception => :never) { sleep 2.25 }'
      )
      file = File.join(d, 'base.fb')
      churn = File.join(d, 'churn.txt')
      Judges::Update.new(Loog::NULL).run(
        { 'lifetime' => 2, 'timeout' => 1, 'quiet' => true, 'churn' => churn }, [d, file]
      )
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(1, fb.query('(exists foo)').each.to_a.size)
      assert_equal('1i/0d/1a', File.read(churn))
    end
  end

  def test_interrupts_judge_at_lifetime_limit
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 1; sleep 10')
      file = File.join(d, 'base.fb')
      log = Loog::Buffer.new
      Judges::Update.new(log).then do |update|
        sleep(1.25)
        update.run({ 'lifetime' => 2, 'timeout' => 1, 'quiet' => true }, [d, file])
      end
      assert_includes(log.to_s, 'Had to stop due to the --lifetime=2')
      refute_includes(log.to_s, 'Terminated due to --timeout=1')
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(1, fb.query('(exists foo)').each.to_a.size)
    end
  end

  def test_cancels_slow_judge
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'sleep 10; $fb.insert.foo = 1')
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'timeout' => 0.1, 'quiet' => true }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      assert_empty(xml.xpath('/fb/f'), xml)
    end
  end

  def test_accepts_changes_from_slow_judge
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 1; sleep 10')
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'timeout' => 0.1, 'quiet' => true, 'fail-fast' => true }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      refute_empty(xml.xpath('/fb/f[foo]'), xml)
    end
  end

  def test_reports_changes_from_slow_judge
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 1; sleep 10')
      file = File.join(d, 'base.fb')
      log = Loog::Buffer.new
      Judges::Update.new(Loog::Tee.new(log, Loog::NULL)).run(
        { 'timeout' => 0.1, 'quiet' => true, 'fail-fast' => true },
        [d, file]
      )
      assert_includes(log.to_s, 'did 1i/0d/1a')
      assert_includes(log.to_s, 'Update completed in 1 cycle(s), did 1i/0d/1a')
      fb = Factbase.new
      fb.import(File.binread(file))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      refute_empty(xml.xpath('/fb/f[foo]'), xml)
    end
  end

  def test_fail_fast_ignores_unselected_judges
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'zzz/zzz.rb'), 'raise "boom"')
      save_it(File.join(d, 'aaa/aaa.rb'), '$fb.insert')
      loog = Loog::Buffer.new
      Judges::Update.new(loog).run(
        { 'judge' => ['zzz'], 'fail-fast' => true, 'quiet' => true, 'boost' => 'zzz', 'max-cycles' => 1 },
        [d, File.join(d, 'base.fb')]
      )
      refute_includes(loog.to_s, 'Not running "aaa"')
    end
  end

  def test_exports_fb_only_once
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 1;')
      log = Loog::Buffer.new
      Judges::Update.new(Loog::Tee.new(log, Loog::NULL)).run(
        { 'quiet' => true, 'max-cycles' => 2 },
        [d, File.join(d, 'base.fb')]
      )
      assert_equal(1, log.to_s.scan('Factbase exported to').count)
    end
  end

  def test_exports_fb_despite_judge_syntax_error
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 1')
      save_it(File.join(d, 'bar/bar.rb'), 'this$is$a$broken$Ruby$script')
      file = File.join(d, 'base.fb')
      assert_raises(StandardError) do
        Judges::Update.new(Loog::NULL).run({ 'quiet' => false, 'max-cycles' => 1 }, [d, file])
      end
      fb = Factbase.new
      fb.import(File.binread(file))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      refute_empty(xml.xpath('/fb/f[foo]'), xml)
    end
  end

  def test_hands_judges_a_fractional_timeout
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.t = $options.timeout')
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'timeout' => 0.5, 'lifetime' => 10, 'quiet' => true }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_in_delta(0.5, fb.query('(exists t)').each.first.t)
    end
  end

  def test_exports_all_judges_despite_lifetime_timeout
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 1')
      save_it(
        File.join(d, 'bar/bar.rb'),
        '$fb.insert.bar = 2; raise "boom" if $fb.query("(eq bar 2)").each.to_a.size >= 2'
      )
      file = File.join(d, 'base.fb')
      assert_raises(StandardError) do
        Judges::Update.new(Loog::NULL).run({ 'quiet' => false, 'max-cycles' => 2 }, [d, file])
      end
      fb = Factbase.new
      fb.import(File.binread(file))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      assert_equal(2, xml.xpath('/fb/f[foo]').size)
      assert_equal(2, xml.xpath('/fb/f[bar]').size)
    end
  end

  def test_keeps_global_across_cycles
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$global[:n] = ($global[:n] || 0) + 1; $fb.insert.seen = $global[:n]')
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'max-cycles' => 3 }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(1, fb.query('(eq seen 3)').each.to_a.size)
    end
  end

  def test_gives_every_judge_an_empty_local
    Dir.mktmpdir do |d|
      %w[first second].each do |j|
        save_it(File.join(d, "#{j}/#{j}.rb"), '$fb.insert.seen = $local.size; $local[$judge] = true')
      end
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'max-cycles' => 2 }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(4, fb.size)
      assert_equal(4, fb.query('(eq seen 0)').each.to_a.size, 'a judge found something in $local it did not put there')
    end
  end

  def test_extend_existing_factbase
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.foo_bar = 42
      File.binwrite(file, fb.export)
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.tt = 4')
      Judges::Update.new(Loog::NULL).run({ 'max-cycles' => 1 }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      refute_empty(xml.xpath('/fb/f[tt="4"]'), xml)
      refute_empty(xml.xpath('/fb/f[foo_bar="42"]'), xml)
    end
  end

  def test_update_with_error
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'this$is$a$broken$Ruby$script')
      Judges::Update.new(Loog::NULL).run({ 'quiet' => true, 'max-cycles' => 2 }, [d, File.join(d, 'base.fb')])
    end
  end

  def test_update_with_options_in_file
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = $options.bar')
      file = File.join(d, 'base.fb')
      opts = File.join(d, 'opts.txt')
      save_it(opts, "   bar = helloo  \n  bar =   444\n\n")
      Judges::Update.new(Loog::NULL).run({ 'quiet' => true, 'max-cycles' => 1, 'options-file' => opts }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      refute_empty(xml.xpath('/fb/f[foo="444"]'), xml)
    end
  end

  def test_terminates_on_lifetime
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'sleep 999')
      file = File.join(d, 'base.fb')
      log = Loog::Buffer.new
      Judges::Update.new(Loog::Tee.new(log, Loog::NULL)).run({ 'lifetime' => 0.1 }, [d, file])
      assert_includes(log.to_s, 'due to the --lifetime=0.1')
      assert_path_exists(file)
    end
  end

  def test_passes_timeout_and_lifetime_through
    %w[lifetime timeout].each do |o|
      Dir.mktmpdir do |d|
        save_it(File.join(d, 'foo/foo.rb'), "$loog.info '#{o}=' + $options.#{o}.to_s")
        log = Loog::Buffer.new
        Judges::Update.new(Loog::Tee.new(log, Loog::NULL)).run({ o => 666 }, [d, File.join(d, 'base.fb')])
        assert_includes(log.to_s, "#{o}=666")
      end
    end
  end

  def test_update_with_error_no_quiet
    assert_raises(StandardError) do
      Dir.mktmpdir do |d|
        save_it(File.join(d, 'foo/foo.rb'), 'a < 1')
        Judges::Update.new(Loog::NULL).run({ 'quiet' => false }, [d, File.join(d, 'base.fb')])
      end
    end
  end

  def test_update_with_error_and_summary
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'this$is$a$broken$Ruby$script')
      file = File.join(d, 'base.fb')
      2.times do
        Judges::Update.new(Loog::NULL).run({ 'quiet' => true, 'summary' => 'add', 'max-cycles' => 2 }, [d, file])
      end
      fb = Factbase.new
      fb.import(File.binread(file))
      sums = fb.query('(eq what "judges-summary")').each.to_a
      assert_equal(1, sums.size)
      sum = sums.first
      assert_includes(sum.error, 'unexpected global variable', sum.error)
      refute_nil(sum.seconds)
    end
  end

  def test_counts_the_churn_in_the_summary
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '3.times { |i| $fb.insert.foo = i }')
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'quiet' => true, 'summary' => 'add', 'max-cycles' => 1 }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      sum = fb.query('(eq what "judges-summary")').each.first
      assert_equal([3, 0], [sum.inserted, sum.deleted], sum.to_s)
    end
  end

  def test_summarizes_added_cycles_and_version
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.then { |f| f.foo = 1; f.bar = 2 }')
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'quiet' => true, 'summary' => 'add', 'max-cycles' => 2 }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      sum = fb.query('(eq what "judges-summary")').each.first
      assert_equal([4, 2, Judges::VERSION], [sum.added, sum.cycles, sum.version], sum.to_s)
    end
  end

  def test_runs_no_cycle_when_none_is_allowed
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 42')
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'quiet' => true, 'max-cycles' => 0 }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(0, fb.size)
    end
  end

  def test_keeps_the_summary_when_cut_short
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 1')
      file = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.then do |f|
        f.what = 'judges-summary'
        f.error = 'from the previous run'
      end
      File.binwrite(file, fb.export)
      up = Judges::Update.new(Loog::NULL)
      up.define_singleton_method(:summarize) { |*| raise(StandardError, 'the process died here') }
      assert_raises(StandardError) { up.run({ 'quiet' => true, 'summary' => 'add', 'max-cycles' => 1 }, [d, file]) }
      fb = Factbase.new
      fb.import(File.binread(file))
      sums = fb.query('(eq what "judges-summary")').each.to_a
      assert_equal(1, sums.size, 'a run that dies before the summary is written must not lose the old one')
      assert_equal('from the previous run', sums.first['error'].first, sums.first.to_s)
    end
  end

  def test_appends_to_existing_summary
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'mistake here')
      file = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.then do |f|
        f.what = 'judges-summary'
        f.error = 'first'
        f.error = 'second'
      end
      File.binwrite(file, fb.export)
      Judges::Update.new(Loog::NULL).run({ 'quiet' => true, 'summary' => 'append', 'max-cycles' => 2 }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      sums = fb.query('(eq what "judges-summary")').each.to_a
      assert_equal(1, sums.size)
      assert_equal(3, sums.first['error'].size)
    end
  end

  def test_fail_fast_stops_cycle
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'error/error.rb'), 'invalid$ruby$syntax')
      save_it(File.join(d, 'valid/valid.rb'), '$fb.insert')
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run(
        { 'fail-fast' => true, 'quiet' => true, 'max-cycles' => 3, 'boost' => 'error' },
        [d, file]
      )
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(0, fb.size)
    end
  end

  def test_isolates_churns
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'first/first.rb'), '$global[:fb] ||= $fb; 2 + 2')
      save_it(File.join(d, 'second/second.rb'), '$global[:fb] ||= $fb; $global[:fb].insert')
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'max-cycles' => 3, 'boost' => 'first' }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(3, fb.size)
    end
  end

  def test_runs_another_cycle_after_facts_change
    Dir.mktmpdir do |d|
      save_it(
        File.join(d, 'alpha/alpha.rb'),
        '$fb.query("(and (exists who) (absent name))").each { |f| f.name = "jeff" }'
      )
      save_it(File.join(d, 'beta/beta.rb'), '$fb.query("(and (exists issue) (absent who))").each { |f| f.who = 7 }')
      file = File.join(d, 'base.fb')
      File.binwrite(file, Factbase.new.tap { |fb| fb.insert.issue = 1 }.export)
      Judges::Update.new(Loog::NULL).run({ 'max-cycles' => 5, 'boost' => 'alpha' }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      fact = fb.query('(exists issue)').each.first
      assert_equal(['jeff'], fact['name'], "alpha must see the 'who' that beta set in the cycle before: #{fact}")
    end
  end

  def test_fails_when_no_judges_used
    assert_raises(StandardError) do
      Dir.mktmpdir do |d|
        save_it(File.join(d, 'foo/foo.rb'), '$fb.insert')
        Judges::Update.new(Loog::NULL).run(
          { 'judge' => ['nonexistent'], 'expect-judges' => true },
          [d, File.join(d, 'base.fb')]
        )
      end
    end
  end

  def test_fails_when_empty_directory
    assert_raises(StandardError) do
      Dir.mktmpdir do |d|
        Judges::Update.new(Loog::NULL).run({ 'expect-judges' => true }, [d, File.join(d, 'base.fb')])
      end
    end
  end

  def test_fails_when_directory_is_absent
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      assert_includes(
        assert_raises(StandardError) do
          Judges::Update.new(Loog::NULL).run({}, [File.join(d, 'absent'), file])
        end.message,
        'The directory is absent'
      )
      refute_path_exists(file, 'The factbase must not be touched')
    end
  end

  def test_no_failure_when_expect_judges_false
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'expect-judges' => false }, [d, file])
      assert_path_exists(file)
    end
  end

  def test_no_failure_with_missing_judge_unexpected
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert')
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'judge' => ['nonexistent'], 'expect-judges' => false }, [d, file])
      assert_path_exists(file)
    end
  end

  def test_seed_parameter_is_passed_through
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert')
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'seed' => 42, 'max-cycles' => 1, 'timeout' => 1 }, [d, file])
      assert_path_exists(file)
    end
  end

  def test_churn_file_creation
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 1; $fb.insert.bar = 2')
      churn = File.join(d, 'churn.txt')
      Judges::Update.new(Loog::NULL).run({ 'churn' => churn, 'max-cycles' => 1 }, [d, File.join(d, 'base.fb')])
      assert_path_exists(churn)
      assert_match(%r{\d+i/\d+d/\d+a}, File.read(churn))
    end
  end

  def test_creates_parent_directories_of_churn_file
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 1')
      churn = File.join(d, 'reports/latest/churn.txt')
      Judges::Update.new(Loog::NULL).run({ 'churn' => churn, 'max-cycles' => 1 }, [d, File.join(d, 'base.fb')])
      assert_equal('1i/0d/1a', File.read(churn))
    end
  end

  def test_skipped_judge
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 1')
      save_it(File.join(d, 'bar/bar.rb'), "raise 'skip'\n$fb.insert.foo = 2")
      save_it(File.join(d, 'qwe/qwe.rb'), '$fb.insert.foo = 3')
      file = File.join(d, 'base.fb')
      loog = Loog::Buffer.new
      Judges::Update.new(loog).run({ 'statistics' => true, 'max-cycles' => 1, 'quiet' => true }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(2, fb.query('(always)').to_a.size)
      assert_match(%r{bar\s+\d\.\d{3}\s+\d\s+N/A\s+SKIPPED}, loog.to_s)
    end
  end

  def test_exports_churn_to_file_on_lifetime
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.foo = 1; sleep 999')
      churn = File.join(d, 'churn.txt')
      Judges::Update.new(Loog::NULL).run({ 'lifetime' => 0.1, 'churn' => churn }, [d, File.join(d, 'base.fb')])
      assert_path_exists(churn)
      assert_includes(File.read(churn), '1i/0d/1a')
    end
  end

  def test_log_pretty_github_exception
    WebMock.disable_net_connect!
    text = 'very long body ' * 1000
    stub_request(:get, 'https://api.github.com/rate_limit')
    .with(
      headers: {
        'Accept' => 'application/vnd.github.v3+json',
        'Accept-Encoding' => 'gzip;q=1.0,deflate;q=0.6,identity;q=0.3',
        'Content-Type' => 'application/json',
        'User-Agent' => 'Octokit Ruby Gem 10.0.0'
      }
    )
    .to_return(
      status: 200,
      body: { rate: { remaining: 1000, limit: 1000 } }.to_json,
      headers: { 'X-RateLimit-Remaining' => '999' }
    )
    stub_request(:get, 'https://api.github.com/repos/test/test/pulls/42')
    .with(
      headers: {
        'Accept' => 'application/vnd.github.v3+json',
        'Accept-Encoding' => 'gzip;q=1.0,deflate;q=0.6,identity;q=0.3',
        'Content-Type' => 'application/json',
        'User-Agent' => 'Octokit Ruby Gem 10.0.0'
      }
    )
    .to_return(
      status: 504,
      body: text,
      headers: { 'Content-Type' => 'text/html; charset=utf-8' }
    )
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), <<~RUBY)
        require 'octokit'
        require 'faraday'
        o = Octokit::Client.new
        o.auto_paginate = true
        o.per_page = 100
        o.connection_options = {
          request: {
            open_timeout: 15,
            timeout: 15
          }
        }
        o.middleware =
          Faraday::RackBuilder.new do |builder|
            builder.use(Octokit::Response::RaiseError)
            builder.adapter(Faraday.default_adapter)
          end
        o.pull_request('test/test', 42)
      RUBY
      file = File.join(d, 'base.fb')
      loog = Loog::Buffer.new
      assert_raises(StandardError) do
        Judges::Update.new(loog).run({}, [d, file])
      end
      out = loog.to_s
      assert_match(
        [
          'Octokit::ServerError: ',
          ['GET https://api.github.com/repos/test/test/pulls/42: 504 - ', text].join.ellipsized(100, :right)
        ].join,
        out
      )
      refute_match('PrettyException', out)
    end
  end

  def test_lifetime_timer_accounts_for_start
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      timeouts = []
      fake =
        lambda do |sec, _expired, &block|
          timeouts << sec
          block.call
        end
      now = Time.now
      update = Time.stub(:now, now - 1.5) { Judges::Update.new(Loog::NULL) }
      Timeout.stub(:timeout, fake) do
        Time.stub(:now, now) do
          update.run({ 'lifetime' => 4.0, 'max-cycles' => 0, 'quiet' => true }, [d, file])
        end
      end
      assert_equal(1, timeouts.size)
      assert_in_delta(2.5, timeouts.first, 0.0001)
      assert_operator(timeouts.first, :<, 4.0)
    end
  end

  def test_lifetime_timer_floors_at_minimum
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      timeouts = []
      fake =
        lambda do |sec, _expired, &block|
          timeouts << sec
          block.call
        end
      Timeout.stub(:timeout, fake) do
        update = Judges::Update.new(Loog::NULL)
        update.instance_variable_set(:@start, Time.now - 10.0)
        update.run({ 'lifetime' => 2.0, 'max-cycles' => 0, 'quiet' => true }, [d, file])
      end
      assert_equal(1, timeouts.size)
      assert_in_delta(0.001, timeouts.first, 0.0001)
    end
  end

  def test_lifetime_timer_nil_when_unset
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      timeouts = []
      fake =
        lambda do |sec, _expired, &block|
          timeouts << sec
          block.call
        end
      Timeout.stub(:timeout, fake) do
        Judges::Update.new(Loog::NULL).run({ 'max-cycles' => 0, 'quiet' => true }, [d, file])
      end
      assert_equal(1, timeouts.size)
      assert_nil(timeouts.first)
    end
  end

  def test_terminates_early_when_time_spent
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'sleep 0.4; $fb.insert.foo = 1')
      file = File.join(d, 'base.fb')
      log = Loog::Buffer.new
      update = Judges::Update.new(Loog::Tee.new(log, Loog::NULL))
      update.instance_variable_set(:@start, Time.now - 0.2)
      update.run({ 'lifetime' => 0.35, 'quiet' => true }, [d, file])
      assert_includes(log.to_s, 'due to the --lifetime=0.35')
      fb = Factbase.new
      fb.import(File.binread(file))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      assert_empty(xml.xpath('/fb/f[foo]'), xml)
    end
  end

  def test_judge_own_timeout_not_attributed_to_flag
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), "raise Timeout::Error, 'internal timeout'")
      log = Loog::Buffer.new
      Judges::Update.new(log).run({ 'timeout' => 30, 'quiet' => true }, [d, File.join(d, 'base.fb')])
      refute_includes(log.to_s, 'Terminated due to --timeout=30')
      refute_includes(log.to_s, 'stopped by timeout')
      assert_includes(log.to_s, 'internal timeout')
    end
  end

  def test_judge_nested_timeout_not_attributed_to_flag
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), 'Timeout.timeout(0.01) { sleep 1 }')
      log = Loog::Buffer.new
      Judges::Update.new(log).run({ 'timeout' => 30, 'quiet' => true }, [d, File.join(d, 'base.fb')])
      refute_includes(log.to_s, 'Terminated due to --timeout=30')
      refute_includes(log.to_s, 'stopped by timeout')
      assert_includes(log.to_s, 'execution expired')
    end
  end

  def test_judge_timeout_error_recorded_in_summary
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), "raise Timeout::Error, 'custom error'")
      file = File.join(d, 'base.fb')
      log = Loog::Buffer.new
      Judges::Update.new(log).run({ 'timeout' => 30, 'quiet' => true, 'summary' => 'add' }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      sums = fb.query('(eq what "judges-summary")').each.to_a
      assert_equal(1, sums.size)
      assert_includes(sums.first.error, 'custom error')
      refute_includes(log.to_s, 'Terminated due to --timeout=30')
    end
  end

  def test_judge_timeout_error_fails_without_quiet
    assert_raises(StandardError) do
      Dir.mktmpdir do |d|
        save_it(File.join(d, 'foo/foo.rb'), "raise Timeout::Error, 'broke'")
        Judges::Update.new(Loog::NULL).run({ 'timeout' => 30, 'quiet' => false }, [d, File.join(d, 'base.fb')])
      end
    end
  end

  def test_counts_only_processed_judges_in_cycle
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'alpha/alpha.rb'), '$fb.insert.foo = 1')
      save_it(File.join(d, 'beta/beta.rb'), '$fb.insert.foo = 2')
      save_it(File.join(d, 'gamma/gamma.rb'), '$fb.insert.foo = 3')
      loog = Loog::Buffer.new
      Judges::Update.new(loog).run({ 'judge' => ['alpha'], 'max-cycles' => 1 }, [d, File.join(d, 'base.fb')])
      assert_includes(loog.to_s, '1 judge(s) processed')
      refute_includes(loog.to_s, '3 judge(s) processed')
    end
  end

  def test_counts_only_processed_judges_with_fail_fast
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'alpha/alpha.rb'), "raise 'boom'")
      save_it(File.join(d, 'beta/beta.rb'), '$fb.insert.foo = 2')
      save_it(File.join(d, 'gamma/gamma.rb'), '$fb.insert.foo = 3')
      loog = Loog::Buffer.new
      Judges::Update.new(loog).run(
        { 'boost' => ['alpha'], 'fail-fast' => true, 'quiet' => true, 'max-cycles' => 1 },
        [d, File.join(d, 'base.fb')]
      )
      assert_includes(loog.to_s, '1 judge(s) processed with 1 errors')
      refute_includes(loog.to_s, '3 judge(s) processed')
    end
  end

  def test_keeps_churn_when_judge_raises
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'alpha/alpha.rb'), '$fb.insert.foo = 1; raise "boom"')
      file = File.join(d, 'base.fb')
      churn = File.join(d, 'churn.txt')
      loog = Loog::Buffer.new
      Judges::Update.new(loog).run(
        { 'quiet' => true, 'max-cycles' => 2, 'summary' => 'add', 'churn' => churn }, [d, file]
      )
      assert_includes(loog.to_s, 'Update completed in 2 cycle(s), did 2i/0d/2a')
      assert_equal('2i/0d/2a', File.read(churn))
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(2, fb.query('(eq what "judges-summary")').each.first.inserted)
    end
  end

  def test_reports_churn_in_stats_on_error
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'alpha/alpha.rb'), '$fb.insert.foo = 1; raise "boom"')
      loog = Loog::Buffer.new
      Judges::Update.new(loog).run(
        { 'quiet' => true, 'max-cycles' => 1, 'statistics' => true }, [d, File.join(d, 'base.fb')]
      )
      assert_match(%r{alpha\s+\d\.\d{3}\s+1\s+1i/0d/1a\s+ERROR}, loog.to_s)
    end
  end

  def test_keeps_na_in_stats_on_zero_churn_error
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'alpha/alpha.rb'), 'raise "boom"')
      loog = Loog::Buffer.new
      Judges::Update.new(loog).run(
        { 'quiet' => true, 'max-cycles' => 2, 'statistics' => true }, [d, File.join(d, 'base.fb')]
      )
      assert_includes(loog.to_s, 'Update completed in 1 cycle(s), did nothing')
      assert_match(%r{alpha\s+\d\.\d{3}\s+1\s+N/A\s+ERROR}, loog.to_s)
    end
  end

  def test_rechecks_churn_after_creating_the_factbase
    skip('Creating symbolic links requires extra privileges on Windows') if Gem.win_platform?
    Dir.mktmpdir do |dir|
      save_it(File.join(dir, 'sample/sample.rb'), '$fb.insert.value = 42')
      file = File.join(dir, 'base.fb')
      churn = File.join(dir, 'churn.txt')
      File.symlink(file, churn)
      assert_includes(
        assert_raises(ArgumentError) do
          Judges::Update.new(Loog::NULL).run({ 'churn' => churn, 'max-cycles' => 1 }, [dir, file])
        end.message,
        'churn'
      )
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(42, fb.query('(always)').first.value)
    end
  end

  def test_keeps_delete_churn_when_judge_raises
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.foo = 1
      File.binwrite(file, fb.export)
      save_it(File.join(d, 'alpha/alpha.rb'), '$fb.query("(eq foo 1)").delete!; raise "boom"')
      loog = Loog::Buffer.new
      Judges::Update.new(loog).run({ 'quiet' => true, 'max-cycles' => 2 }, [d, file])
      assert_includes(loog.to_s, 'Update completed in 2 cycle(s), did 0i/1d/0a')
    end
  end

  def test_options_file_with_bom
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.token = $options.token')
      opts = File.join(d, 'opts.txt')
      File.write(opts, "\xEF\xBB\xBFtoken=my-secret\ncolor=blue\n")
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'quiet' => true, 'max-cycles' => 1, 'options-file' => opts }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(['my-secret'], fb.query('(always)').each.to_a.first['token'])
    end
  end

  def test_options_file_with_bom_and_empty_lines
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.alpha = $options.alpha')
      opts = File.join(d, 'opts.txt')
      File.write(opts, "\xEF\xBB\xBF\n\nalpha=first\n")
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'quiet' => true, 'max-cycles' => 1, 'options-file' => opts }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(['first'], fb.query('(always)').each.to_a.first['alpha'])
    end
  end

  def test_options_file_keys_without_bom_artifact
    Dir.mktmpdir do |d|
      save_it(File.join(d, 'foo/foo.rb'), '$fb.insert.has_token = $options.token == "abc" ? "yes" : "no"')
      opts = File.join(d, 'opts.txt')
      File.write(opts, "\xEF\xBB\xBFtoken=abc\n")
      file = File.join(d, 'base.fb')
      Judges::Update.new(Loog::NULL).run({ 'quiet' => true, 'max-cycles' => 1, 'options-file' => opts }, [d, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(['yes'], fb.query('(always)').each.to_a.first['has_token'])
    end
  end
end
