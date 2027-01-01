# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'factbase/to_xml'
require 'loog'
require 'nokogiri'
require_relative '../../lib/judges'
require_relative '../../lib/judges/commands/eval'
require_relative '../test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestEval < Minitest::Test
  def test_exports_to_original_directory_after_chdir
    previous = Dir.pwd
    Dir.mktmpdir do |dir|
      Dir.chdir(dir)
      Dir.mkdir('other')
      File.binwrite('other/base.fb', 'unchanged')
      command = Judges::Eval.new(Loog::NULL)
      command.run({}, ['base.fb', "Dir.chdir('other'); $fb.insert.foo = 42"])
      assert_equal(File.realpath(dir), Dir.pwd)
      fb = Factbase.new
      fb.import(File.binread('base.fb'))
      assert_equal(42, fb.query('(always)').first.foo)
      assert_equal('unchanged', File.binread('other/base.fb'))
      assert_raises(RuntimeError) { command.run({}, ['base.fb', "Dir.chdir('other'); raise 'oops'"]) }
      assert_equal(File.realpath(dir), Dir.pwd)
    ensure
      Dir.chdir(previous)
    end
  end

  def test_build_factbase_from_scratch
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      Judges::Eval.new(Loog::NULL).run({}, [file, '$fb.insert.foo = 42'])
      fb = Factbase.new
      fb.import(File.binread(file))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      refute_empty(xml.xpath('/fb/f[foo="42"]'), xml)
    end
  end

  def test_keeps_facts_of_existing_factbase
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      before = Factbase.new
      before.insert.foo = 42
      File.binwrite(file, before.export)
      Judges::Eval.new(Loog::NULL).run({}, [file, '$fb.insert.foo = 43'])
      fb = Factbase.new
      fb.import(File.binread(file))
      xml = Nokogiri::XML.parse(Factbase::ToXML.new(fb).xml)
      refute_empty(xml.xpath('/fb/f[foo="42"]'), xml)
      refute_empty(xml.xpath('/fb/f[foo="43"]'), xml)
    end
  end

  def test_reports_invalid_ruby_as_a_command_error
    Dir.mktmpdir do |d|
      error =
        assert_raises(StandardError) do
          Judges::Eval.new(Loog::NULL).run({}, [File.join(d, 'base.fb'), '1 +'])
        end
      assert_includes(error.message, 'is not valid Ruby', error.message)
      assert_instance_of(SyntaxError, error.cause)
    end
  end

  def test_reports_load_error_as_a_command_error
    Dir.mktmpdir do |d|
      fb = File.join(d, 'base.fb')
      error =
        assert_raises(StandardError) do
          Judges::Eval.new(Loog::NULL).run({}, [fb, "require 'nonexistent_gem_lib_xyz_123'"])
        end
      assert_includes(error.message, 'failed:', error.message)
      assert_instance_of(LoadError, error.cause)
    end
  end

  def test_reports_not_implemented_script_error
    Dir.mktmpdir do |d|
      fb = File.join(d, 'base.fb')
      error =
        assert_raises(StandardError) do
          Judges::Eval.new(Loog::NULL).run({}, [fb, "raise NotImplementedError, 'feature pending'"])
        end
      assert_includes(error.message, 'failed: feature pending', error.message)
      assert_instance_of(NotImplementedError, error.cause)
    end
  end

  def test_keeps_factbase_when_expression_fails
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.foo = 42
      original = fb.export
      File.binwrite(file, original)
      assert_raises(RuntimeError) do
        Judges::Eval.new(Loog::NULL).run({}, [file, '$fb.insert.foo = 43; raise "failed after insert"'])
      end
      assert_equal(original, File.binread(file))
    end
  end

  def test_logs_fact_operations_when_enabled
    Dir.mktmpdir do |d|
      loog = Loog::Buffer.new
      Judges::Eval.new(loog).run({ 'log' => true }, [File.join(d, 'base.fb'), '$fb.insert.foo = 42'])
      assert_includes(loog.to_s, "Set 'foo' to 42 (Integer)")
    end
  end

  def test_saves_logged_edits_to_an_existing_file
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'base.fb')
      fb = Factbase.new
      fb.insert.foo = 41
      File.binwrite(file, fb.export)
      loog = Loog::Buffer.new
      Judges::Eval.new(loog).run({ 'log' => true }, [file, '$fb.insert.foo = 42'])
      assert_includes(loog.to_s, "Set 'foo' to 42 (Integer)")
      saved = Factbase.new
      saved.import(File.binread(file))
      assert_equal([41, 42], saved.query('(exists foo)').each.map(&:foo).sort)
    end
  end

  def test_omits_fact_operation_logs_when_disabled
    Dir.mktmpdir do |d|
      loog = Loog::Buffer.new
      Judges::Eval.new(loog).run({ 'log' => false }, [File.join(d, 'base.fb'), '$fb.insert.foo = 42'])
      refute_includes(loog.to_s, "Set 'foo' to 42 (Integer)")
    end
  end

  def test_reports_script_error_with_expression_name
    Dir.mktmpdir do |d|
      expr = "require 'no_such_file_anywhere'"
      error =
        assert_raises(StandardError) do
          Judges::Eval.new(Loog::NULL).run({}, [File.join(d, 'base.fb'), expr])
        end
      assert_includes(error.message, expr, error.message)
    end
  end

  def test_restores_global_fb_after_run
    previous = $fb
    sentinel = Object.new
    $fb = sentinel
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      Judges::Eval.new(Loog::NULL).run({}, [file, '$fb.insert.foo = 1'])
      assert_same(sentinel, $fb)
      assert_raises(StandardError) do
        Judges::Eval.new(Loog::NULL).run({}, [file, '1 +'])
      end
      assert_same(sentinel, $fb)
    end
  ensure
    $fb = previous
  end

  def test_loads_a_relative_helper
    Dir.mktmpdir do |dir|
      Dir.chdir(dir) do
        File.write('seed.rb', '$fb.insert.what = "from local file"')
        file = File.join('output', 'base.fb')
        Judges::Eval.new(Loog::NULL).run({}, [file, 'require_relative "seed"'])
        fb = Factbase.new
        fb.import(File.binread(file))
        assert_equal('from local file', fb.query('(always)').first.what)
      end
    end
  end

  def test_isolates_eval_from_impex_local
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      Judges::Eval.new(Loog::NULL).run({}, [file, 'impex = nil; $fb.insert.foo = 7'])
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(7, fb.query('(always)').each.first.foo)
    end
  end

  def test_isolates_eval_from_run_locals
    previous = $fb
    sentinel = Object.new
    $fb = sentinel
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      Judges::Eval.new(Loog::NULL).run({}, [file, 'previous = nil; opts = nil; args = nil; $fb.insert.bar = 9'])
      assert_same(sentinel, $fb)
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(9, fb.query('(always)').each.first.bar)
    end
  ensure
    $fb = previous
  end

  def test_isolates_eval_from_instance_state
    Dir.mktmpdir do |d|
      loog = Loog::Buffer.new
      Judges::Eval.new(loog).run({}, [File.join(d, 'base.fb'), '@loog = nil; $fb.insert.baz = 11'])
      assert_includes(loog.to_s, 'Evaluated successfully')
    end
  end

  def test_allows_local_variables_inside_eval
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      Judges::Eval.new(Loog::NULL).run({}, [file, 'x = 42; $fb.insert.val = x'])
      fb = Factbase.new
      fb.import(File.binread(file))
      assert_equal(42, fb.query('(always)').each.first.val)
    end
  end
end
