# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'factbase/indexed/indexed_factbase'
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

  def test_yields_the_original_bytes
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'latest.fb')
      loader = Judges::Impex.new(Loog::NULL, path)
      fb = Factbase::IndexedFactbase.new(Factbase.new)
      fb.insert.score = 42
      raw = fb.export
      File.binwrite(path, raw)
      seen = []
      first = loader.import { |bytes| seen << bytes }
      assert_equal([42], first.query('(always)').map(&:score))
      assert_equal([raw], seen)
      plain = first.export
      refute_equal(raw, plain)
      File.binwrite(path, plain)
      assert_equal([42], loader.import { |bytes| seen << bytes }.query('(always)').map(&:score))
      assert_equal([raw, plain], seen)
    end
  end

  def test_skips_yield_on_failed_import
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'latest.fb')
      loader = Judges::Impex.new(Loog::NULL, path)
      seen = []
      assert_equal(0, loader.import(strict: false) { |bytes| seen << bytes }.size)
      File.binwrite(path, '')
      assert_raises(StandardError) { loader.import { |bytes| seen << bytes } }
      assert_empty(seen)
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
