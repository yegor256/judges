# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'factbase/to_xml'
require 'loog'
require 'nokogiri'
require_relative '../../lib/judges'
require_relative '../../lib/judges/commands/join'
require_relative '../test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestJoin < Minitest::Test
  def test_simple_join
    Dir.mktmpdir do |d|
      master = File.join(d, 'master.fb')
      one = Factbase.new
      one.insert.zz = 5
      File.binwrite(master, one.export)
      slave = File.join(d, 'slave.fb')
      two = Factbase.new
      two.insert.foo_bar = 42
      original = two.export
      File.binwrite(slave, original)
      loog = Loog::Buffer.new
      Judges::Join.new(loog).run({}, [master, slave])
      assert_equal(original, File.binread(slave))
      fb = Factbase.new
      fb.import(File.binread(master))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      refute_empty(xml.xpath('/fb/f[zz="5"]'), xml)
      refute_empty(xml.xpath('/fb/f[foo_bar="42"]'), xml)
      assert_includes(loog.to_s, 'Two factbases joined', loog.to_s)
    end
  end

  def test_copies_every_value_of_a_property
    Dir.mktmpdir do |d|
      master = File.join(d, 'master.fb')
      one = Factbase.new
      one.insert.zz = 5
      File.binwrite(master, one.export)
      slave = File.join(d, 'slave.fb')
      two = Factbase.new
      two.insert.then do |f|
        f.label = 'bug'
        f.label = 'urgent'
      end
      File.binwrite(slave, two.export)
      Judges::Join.new(Loog::NULL).run({}, [master, slave])
      fb = Factbase.new
      fb.import(File.binread(master))
      copied = fb.query('(exists label)').each.to_a.first
      refute_nil(copied)
      assert_equal(%w[bug urgent], copied['label'], 'every value of the property must be copied')
    end
  end

  def test_starts_numbering_in_an_empty_factbase
    Dir.mktmpdir do |d|
      master = File.join(d, 'master.fb')
      File.binwrite(master, Factbase.new.export)
      slave = File.join(d, 'slave.fb')
      source = Factbase.new
      source.insert._id = 7
      File.binwrite(slave, source.export)
      Judges::Join.new(Loog::NULL).run({}, [master, slave])
      joined = Factbase.new
      joined.import(File.binread(master))
      assert_equal([1], joined.query('(always)').first['_id'])
    end
  end

  def test_refuses_to_join_a_factbase_with_itself
    Dir.mktmpdir do |d|
      file = File.join(d, 'self.fb')
      fb = Factbase.new
      fb.insert.zz = 5
      File.binwrite(file, fb.export)
      assert_raises(ArgumentError) { Judges::Join.new(Loog::NULL).run({}, [file, File.join(d, '.', 'self.fb')]) }
      assert_equal(fb.export, File.binread(file), 'the factbase was changed')
    end
  end

  def test_refuses_to_join_hard_links
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      linked = File.join(d, 'alias.fb')
      fb = Factbase.new
      fb.insert.zz = 5
      original = fb.export
      File.binwrite(file, original)
      File.link(file, linked)
      assert_raises(ArgumentError) { Judges::Join.new(Loog::NULL).run({}, [file, linked]) }
      assert_equal(original, File.binread(file), 'the factbase was changed')
    end
  end

  def test_renumbers_the_facts_it_takes_in
    Dir.mktmpdir do |d|
      files =
        { 'master' => (2..4), 'slave' => (1..3) }.map do |name, ids|
          file = File.join(d, "#{name}.fb")
          fb = Factbase.new
          ids.each do |i|
            f = fb.insert
            f._id = i
            f.tag = name
          end
          File.binwrite(file, fb.export)
          file
        end
      Judges::Join.new(Loog::NULL).run({}, files)
      fb = Factbase.new
      fb.import(File.binread(files[0]))
      facts = fb.query('(always)').each.to_a
      assert_equal(6, facts.size)
      ids = facts.map { |f| f['_id'].first }
      assert_equal(ids.uniq, ids, "every _id must appear once, got #{ids.inspect}")
      assert_equal([2, 3, 4, 5, 6, 7], ids.sort)
      assert_equal(3, facts.count { |f| f.tag == 'slave' })
    end
  end

  def test_join_numbers_only_identified_rows
    Dir.mktmpdir do |dir|
      master = File.join(dir, 'master.fb')
      slave = File.join(dir, 'slave.fb')
      base = Factbase.new
      base.insert.then do |fact|
        fact.tag = 'existing'
        fact._id = 7
      end
      incoming = Factbase.new
      incoming.insert.tag = 'before'
      incoming.insert.then do |fact|
        fact.tag = 'first'
        fact._id = 7
      end
      incoming.insert.tag = 'between'
      incoming.insert.then do |fact|
        fact.tag = 'second'
        fact._id = 42
      end
      File.binwrite(master, base.export)
      File.binwrite(slave, incoming.export)
      Judges::Join.new(Loog::NULL).run({}, [master, slave])
      joined = Factbase.new
      joined.import(File.binread(master))
      assert_equal(
        [['existing', [7]], ['before', nil], ['first', [8]], ['between', nil], ['second', [9]]],
        joined.query('(always)').map { |fact| [fact.tag, fact['_id']] }
      )
    end
  end

  def test_increments_large_whole_float_ids
    Dir.mktmpdir do |dir|
      master = File.join(dir, 'master.fb')
      slave = File.join(dir, 'slave.fb')
      limit = 2**53
      first = Factbase.new
      first.insert._id = limit.to_f
      File.binwrite(master, first.export)
      second = Factbase.new
      [1, 2].each { |id| second.insert._id = id }
      File.binwrite(slave, second.export)
      Judges::Join.new(Loog::NULL).run({}, [master, slave])
      joined = Factbase.new
      joined.import(File.binread(master))
      ids = joined.query('(always)').map { |fact| fact['_id'].first }
      assert_equal([limit.to_f, limit + 1, limit + 2], ids)
      assert_instance_of(Float, ids.first)
    end
  end

  def test_keeps_a_fact_that_has_no_id
    Dir.mktmpdir do |d|
      master = File.join(d, 'master.fb')
      one = Factbase.new
      one.insert.then do |f|
        f._id = 1
        f.zz = 5
      end
      File.binwrite(master, one.export)
      slave = File.join(d, 'slave.fb')
      two = Factbase.new
      two.insert.foo = 42
      File.binwrite(slave, two.export)
      Judges::Join.new(Loog::NULL).run({}, [master, slave])
      fb = Factbase.new
      fb.import(File.binread(master))
      copied = fb.query('(eq foo 42)').each.to_a.first
      refute_nil(copied)
      assert_nil(copied['_id'], 'a fact with no _id must not be given one')
    end
  end

  def test_leaves_master_untouched_when_slave_is_empty
    Dir.mktmpdir do |d|
      master = File.join(d, 'master.fb')
      fb = Factbase.new
      fb.insert.zz = 5
      original = fb.export
      File.binwrite(master, original)
      stamp = Time.utc(2026, 1, 1)
      File.utime(stamp, stamp, master)
      slave = File.join(d, 'slave.fb')
      File.binwrite(slave, Factbase.new.export)
      loog = Loog::Buffer.new
      Judges::Join.new(loog).run({}, [master, slave])
      assert_equal(stamp, File.mtime(master))
      assert_equal(original, File.binread(master))
      assert_includes(loog.to_s, 'empty')
    end
  end

  def test_refuses_empty_factbase_joined_with_itself
    Dir.mktmpdir do |d|
      file = File.join(d, 'empty.fb')
      original = Factbase.new.export
      File.binwrite(file, original)
      assert_raises(ArgumentError) do
        Judges::Join.new(Loog::NULL).run({}, [file, File.join(d, '.', 'empty.fb')])
      end
      assert_equal(original, File.binread(file))
    end
  end

  def test_refuses_missing_master_when_slave_is_empty
    Dir.mktmpdir do |d|
      master = File.join(d, 'missing.fb')
      slave = File.join(d, 'slave.fb')
      File.binwrite(slave, Factbase.new.export)
      assert_raises(StandardError) do
        Judges::Join.new(Loog::NULL).run({}, [master, slave])
      end
      refute_path_exists(master)
    end
  end
end
