# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'factbase/to_xml'
require 'loog'
require 'nokogiri'
require_relative '../../lib/judges'
require_relative '../../lib/judges/commands/import'
require_relative '../test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestImport < Minitest::Test
  def test_import_from_yaml
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      yaml = File.join(d, 'input.yml')
      save_it(
        yaml,
        <<-YAML
        -
          foo: 42
          bar: 2024-03-04T22:22:22Z
          t: Hello, world!
        -
          z: 3.14
        YAML
      )
      Judges::Import.new(Loog::NULL).run({}, [yaml, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      refute_empty(xml.xpath('/fb[count(f)=2]'), xml)
    end
  end

  def test_keeps_factbase_on_empty_import
    Dir.mktmpdir do |dir|
      yaml = File.join(dir, 'empty.yaml')
      file = File.join(dir, 'facts.fb')
      File.write(yaml, '[]')
      importer = Judges::Import.new(Loog::NULL)
      importer.run({}, [yaml, file])
      assert_path_exists(file)
      fb = Factbase.new
      fb.insert.what = 'existing'
      bytes = fb.export
      File.binwrite(file, bytes)
      saved = Time.utc(2001)
      File.utime(saved, saved, file)
      importer.run({}, [yaml, file])
      assert_equal(saved, File.mtime(file))
      assert_equal(bytes, File.binread(file))
    end
  end

  def test_refuses_an_empty_file
    Dir.mktmpdir do |d|
      yaml = File.join(d, 'input.yml')
      File.write(yaml, '')
      e =
        assert_raises(StandardError) do
          Judges::Import.new(Loog::NULL).run({}, [yaml, File.join(d, 'base.fb')])
        end
      assert_includes(e.message, 'is empty, nothing to import', e.message)
    end
  end

  def test_imports_multi_valued_properties
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      yaml = File.join(d, 'input.yml')
      save_it(
        yaml,
        <<-YAML
        -
          tag:
          - first
          - second
        YAML
      )
      Judges::Import.new(Loog::NULL).run({}, [yaml, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(%w[first second], fb.query('(always)').first['tag'])
    end
  end

  def test_preserves_the_batch_on_failure
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'base.fb')
      original = Factbase.new
      original.insert.what = 'existing'
      previous = original.export
      File.binwrite(file, previous)
      yaml = File.join(dir, 'input.yml')
      File.write(yaml, "- what: first\n- what: {nested: map}\n")
      importer = Judges::Import.new(Loog::NULL)
      assert_includes(assert_raises(StandardError) { importer.run({}, [yaml, file]) }.message, "type 'Hash'")
      assert_equal(previous, File.binread(file), 'a failed batch must preserve the destination')
      File.write(yaml, "- what: first\n- what: second\n")
      importer.run({}, [yaml, file])
      restored = Factbase.new
      restored.import(File.binread(file))
      assert_equal(%w[existing first second], restored.query('(always)').each.map(&:what).sort)
    end
  end

  def test_refuses_a_file_that_is_not_an_array
    Dir.mktmpdir do |d|
      yaml = File.join(d, 'input.yml')
      save_it(yaml, "foo: 42\n")
      e =
        assert_raises(StandardError) do
          Judges::Import.new(Loog::NULL).run({}, [yaml, File.join(d, 'base.fb')])
        end
      assert_includes(e.message, 'must hold an array of facts, while Hash found', e.message)
    end
  end

  def test_refuses_an_array_of_scalars
    Dir.mktmpdir do |d|
      yaml = File.join(d, 'input.yml')
      save_it(yaml, "- just a string\n- 42\n")
      error =
        assert_raises(StandardError) do
          Judges::Import.new(Loog::NULL).run({}, [yaml, File.join(d, 'base.fb')])
        end
      assert_includes(error.message, 'must be a map of properties, while String found', error.message)
    end
  end

  def test_refuses_duplicate_properties
    Dir.mktmpdir do |d|
      yaml = File.join(d, 'input.yml')
      file = File.join(d, 'base.fb')
      save_it(yaml, "- tag: first\n- tag: second\n  'tag': third\n")
      error =
        assert_raises(ArgumentError) do
          Judges::Import.new(Loog::NULL).run({}, [yaml, file])
        end
      assert_includes(error.message, 'input.yml')
      assert_includes(error.message, 'fact #1')
      assert_includes(error.message, 'tag')
      refute_path_exists(file)
    end
  end

  def test_refuses_duplicate_properties_inside_merges
    Dir.mktmpdir do |dir|
      yaml = File.join(dir, 'input.yml')
      file = File.join(dir, 'base.fb')
      original = Factbase.new
      original.insert.tag = 'existing'
      previous = original.export
      File.binwrite(file, previous)
      mapping = "{tag: first, 'tag': second}"
      [mapping, "[#{mapping}]", "{<<: #{mapping}}"].each do |source|
        File.write(yaml, "- tag: valid\n- <<: #{source}\n")
        error = assert_raises(ArgumentError) { Judges::Import.new(Loog::NULL).run({}, [yaml, file]) }
        assert_includes(error.message, 'input.yml')
        assert_includes(error.message, 'Duplicate property "tag" in fact #1')
        assert_equal(previous, File.binread(file))
      end
    end
  end

  def test_keeps_local_overrides_of_merged_properties
    Dir.mktmpdir do |dir|
      yaml = File.join(dir, 'input.yml')
      file = File.join(dir, 'base.fb')
      File.write(yaml, "- <<: [{tag: first}, {tag: second, count: 7}]\n  tag: local\n")
      Judges::Import.new(Loog::NULL).run({}, [yaml, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      fact = fb.query('(always)').first
      assert_equal(['local'], fact['tag'])
      assert_equal([7], fact['count'])
    end
  end

  def test_checks_each_fact_separately
    Dir.mktmpdir do |d|
      yaml = File.join(d, 'input.yml')
      file = File.join(d, 'base.fb')
      save_it(yaml, "- tag: first\n- tag: second\n")
      Judges::Import.new(Loog::NULL).run({}, [yaml, file])
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(%w[first second], fb.query('(always)').map(&:tag).sort)
    end
  end

  def test_refuses_a_directory_as_yaml
    Dir.mktmpdir do |d|
      dir = File.join(d, 'input.yml')
      FileUtils.mkdir_p(dir)
      file = File.join(d, 'base.fb')
      e =
        assert_raises(StandardError) do
          Judges::Import.new(Loog::NULL).run({}, [dir, file])
        end
      assert_instance_of(StandardError, e)
      assert_includes(e.message, 'is a directory', e.message)
      refute_path_exists(file)
    end
  end

  def test_refuses_identical_input_and_output
    Dir.mktmpdir do |d|
      yaml = File.join(d, 'data.yml')
      original = "- foo: 42\n"
      File.write(yaml, original)
      assert_includes(
        assert_raises(ArgumentError) do
          Judges::Import.new(Loog::NULL).run({}, [yaml, File.join(d, '.', 'data.yml')])
        end.message,
        'input YAML'
      )
      assert_equal(original, File.read(yaml))
    end
  end

  def test_refuses_hard_linked_input_and_output
    Dir.mktmpdir do |d|
      yaml = File.join(d, 'data.yml')
      linked = File.join(d, 'alias.yml')
      original = "- foo: 42\n"
      File.write(yaml, original)
      File.link(yaml, linked)
      assert_raises(ArgumentError) do
        Judges::Import.new(Loog::NULL).run({}, [yaml, linked])
      end
      assert_equal(original, File.read(yaml))
    end
  end

  def test_refuses_directory_output_upfront
    Dir.mktmpdir do |d|
      yaml = File.join(d, 'broken.yml')
      File.write(yaml, "not: [valid\n")
      out = File.join(d, 'existing')
      FileUtils.mkdir_p(out)
      assert_includes(
        assert_raises(ArgumentError) do
          Judges::Import.new(Loog::NULL).run({}, [yaml, out])
        end.message,
        'directory'
      )
    end
  end
end
