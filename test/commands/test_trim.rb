# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'loog'
require 'nokogiri'
require 'time'
require_relative '../../lib/judges'
require_relative '../../lib/judges/commands/trim'
require_relative '../test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestTrim < Minitest::Test
  def test_does_not_rewrite_when_no_facts_match
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.foo = 42
      File.binwrite(file, fb.export)
      stamp = Time.utc(2026, 1, 1)
      File.utime(stamp, stamp, file)
      Judges::Trim.new(Loog::NULL).run({ 'query' => '(eq foo 99)' }, [file])
      assert_equal(stamp, File.mtime(file))
    end
  end

  def test_trims_only_the_first_match_without_ids
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'base.fb')
      fb = Factbase.new
      [7, 7, 3].each { |value| fb.insert.score = value }
      File.binwrite(file, fb.export)
      Judges::Trim.new(Loog::NULL).run({ 'query' => '(head 1 (always))' }, [file])
      after = Factbase.new
      after.import(File.binread(file))
      assert_equal([{ 'score' => [7] }, { 'score' => [3] }], after.each.to_a)
    end
  end

  def test_keeps_nonmatching_facts_with_a_shared_id
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'base.fb')
      rows = [7, 3].map { |n| { '_id' => [1], '_judges_row' => [2], 'score' => [n] } }
      File.binwrite(file, Factbase.new(rows).export)
      Judges::Trim.new(Loog::NULL).run({ 'query' => '(eq score 7)' }, [file])
      after = Factbase.new
      after.import(File.binread(file))
      assert_equal([rows.last], after.each.to_a)
    end
  end

  def test_persists_an_empty_factbase
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'base.fb')
      fb = Factbase.new
      fb.insert.foo = 42
      File.binwrite(file, fb.export)
      log = Loog::Buffer.new
      Judges::Trim.new(log).run({ 'query' => '(eq foo 42)' }, [file])
      assert_includes(log.to_s, '1 fact(s) deleted')
      assert_path_exists(file)
      after = Factbase.new
      after.import(File.binread(file))
      assert_empty(after.each.to_a)
    end
  end

  def test_reuses_the_file_after_trimming_everything
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'base.fb')
      io = Judges::Impex.new(Loog::NULL, file)
      before = Factbase.new
      %w[alpha beta].each { |name| before.insert.name = name }
      io.export(before)
      Judges::Trim.new(Loog::NULL).run({ 'query' => '(always)' }, [file])
      nextgen = io.import
      nextgen.insert.name = 'gamma'
      io.export(nextgen)
      assert_equal(['gamma'], io.import.each.map { |row| row.fetch('name').first })
    end
  end

  def test_trims_factbase
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      before = Factbase.new
      %w[keep keep-too].each do |n|
        f = before.insert
        f.name = n
        f.time = Time.parse('2026-01-02T00:00:00Z')
      end
      dropped = before.insert
      dropped.name = 'drop'
      dropped.time = Time.parse('2025-12-31T00:00:00Z')
      File.binwrite(file, before.export)
      Judges::Trim.new(Loog::NULL).run(
        { 'query' => "(lt time #{Time.parse('2026-01-01T00:00:00Z').iso8601})" }, [file]
      )
      after = Factbase.new
      after.import(File.binread(file))
      names = after.query('(always)').each.to_a.map { |f| f['name'].first }
      assert_equal(2, after.size)
      assert_equal(%w[keep keep-too], names.sort)
      refute_includes(names, 'drop')
    end
  end

  def test_keeps_the_file_when_nothing_matches
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      before = Factbase.new
      gone = before.insert
      gone.name = 'gone'
      gone.time = Time.parse('2020-01-01T00:00:00Z')
      File.binwrite(file, before.export)
      log = Loog::Buffer.new
      Judges::Trim.new(log).run({ 'query' => "(lt time #{Time.parse('2019-01-01T00:00:00Z').iso8601})" }, [file])
      after = Factbase.new
      after.import(File.binread(file))
      assert_equal(1, after.size)
      assert_equal(['gone'], after.query('(always)').each.to_a.first['name'])
      assert_includes(log.to_s, 'No facts deleted')
    end
  end
end
