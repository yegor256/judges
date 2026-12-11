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

  def test_names_the_fact_with_a_bad_value
    Dir.mktmpdir do |d|
      yaml = File.join(d, 'input.yml')
      save_it(yaml, "- {what: a, done: 1}\n- {what: b, done: 2}\n- {what: c, done: true}\n")
      e =
        assert_raises(StandardError) do
          Judges::Import.new(Loog::NULL).run({}, [yaml, File.join(d, 'base.fb')])
        end
      assert_includes(e.message, "The fact #2 in #{yaml.to_rel} can't be imported", e.message)
      assert_includes(e.message, "The type 'TrueClass' of 'done' is not allowed", e.message)
    end
  end

  def test_names_the_fact_with_an_empty_value
    Dir.mktmpdir do |d|
      yaml = File.join(d, 'input.yml')
      save_it(yaml, "- {what: a}\n- {what: b, note: }\n")
      e =
        assert_raises(StandardError) do
          Judges::Import.new(Loog::NULL).run({}, [yaml, File.join(d, 'base.fb')])
        end
      assert_includes(e.message, 'The fact #1 in', e.message)
      assert_includes(e.message, "can't be nil", e.message)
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
