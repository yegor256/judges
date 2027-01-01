# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'loog'
require 'tmpdir'
require_relative '../lib/judges'
require_relative '../lib/judges/impex'
require_relative 'test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestImpex < Minitest::Test
  def test_basic
    Dir.mktmpdir do |d|
      impex = Judges::Impex.new(Loog::NULL, File.join(d, 'foo.rb'))
      assert_equal(0, impex.import(strict: false).size)
      fb = Factbase.new
      fb.insert.foo = 1
      impex.export(fb)
      assert_equal(1, impex.import.size)
    end
  end

  def test_strict_import
    Dir.mktmpdir do |d|
      error = assert_raises(StandardError) { Judges::Impex.new(Loog::NULL, File.join(d, 'x.rb')).import }
      assert_includes(error.message, 'The factbase is absent', error.message)
    end
  end

  def test_imports_into_existing_factbase
    Dir.mktmpdir do |d|
      file = File.join(d, 'slave.fb')
      slave = Factbase.new
      slave.insert.foo = 1
      File.binwrite(file, slave.export)
      master = Factbase.new
      master.insert.bar = 1
      Judges::Impex.new(Loog::NULL, file).import_to(master)
      assert_equal(2, master.size)
    end
  end

  def test_refuses_to_import_absent_file_into_factbase
    Dir.mktmpdir do |d|
      assert_raises(StandardError) { Judges::Impex.new(Loog::NULL, File.join(d, 'no.fb')).import_to(Factbase.new) }
    end
  end

  def test_creates_missing_parent_dirs_on_export
    Dir.mktmpdir do |d|
      file = File.join(d, 'a/b/x.fb')
      Judges::Impex.new(Loog::NULL, file).export(Factbase.new)
      assert_path_exists(file)
    end
  end

  def test_refuses_to_export_into_a_directory
    Dir.mktmpdir do |d|
      e = assert_raises(StandardError) { Judges::Impex.new(Loog::NULL, d).export(Factbase.new) }
      assert_includes(e.message, 'is a directory', e.message)
    end
  end

  def test_refuses_to_import_a_directory
    Dir.mktmpdir do |d|
      [true, false].each do |strict|
        e = assert_raises(StandardError) { Judges::Impex.new(Loog::NULL, d).import(strict:) }
        assert_includes(e.message, 'is a directory', "strict: #{strict}, #{e.message}")
      end
    end
  end

  def test_refuses_to_load_a_directory_into_a_factbase
    Dir.mktmpdir do |d|
      e = assert_raises(StandardError) { Judges::Impex.new(Loog::NULL, d).import_to(Factbase.new) }
      assert_includes(e.message, 'is absent', e.message)
    end
  end

  def test_refuses_a_nil_file
    assert_includes(assert_raises(ArgumentError) { Judges::Impex.new(Loog::NULL, nil) }.message, 'The file is nil')
  end

  def test_logs_imported_bytes_after_file_moves
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'source.fb')
      fb = Factbase.new
      fb.insert.what = 'release'
      bytes = fb.export
      File.binwrite(path, bytes)
      loog = Loog::Buffer.new
      imported =
        Judges::Impex.new(loog, path).import do |data|
          File.rename(path, "#{path}.previous")
          data.clear
        end
      assert_equal(1, imported.size)
      assert_equal('release', imported.query('(always)').each.first.what)
      assert_includes(loog.to_s, "#{bytes.bytesize} bytes")
    end
  end

  def test_imports_from_a_pipe
    skip('No named pipes on Windows') if Gem.win_platform?
    Dir.mktmpdir do |d|
      pipe = File.join(d, 'fifo')
      File.mkfifo(pipe)
      fb = Factbase.new
      fb.insert.foo = 42
      bytes = fb.export
      Thread.new { File.binwrite(pipe, bytes) }
      loog = Loog::Buffer.new
      assert_equal(1, Judges::Impex.new(loog, pipe).import.size)
      assert_includes(loog.to_s, "#{bytes.bytesize} bytes")
    end
  end
end
