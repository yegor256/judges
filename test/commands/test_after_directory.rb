# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'loog'
require 'tmpdir'
require_relative '../../lib/judges/commands/test'
require_relative '../test__helper'

# Working directory across assertion scripts and test packs.
class TestAfterDirectory < Minitest::Test
  def test_restores_directory_after_failure
    cwd = Dir.pwd
    Dir.mktmpdir do |root|
      path = File.join(root, 'observed')
      save_it(File.join(root, 'foo/foo.rb'), 'nil')
      save_it(File.join(root, 'foo/a.yml'), 'after: [enter.rb, broken.rb]')
      save_it(File.join(root, 'foo/enter.rb'), "Dir.chdir(#{root.inspect})")
      save_it(File.join(root, 'foo/broken.rb'), <<~RUBY)
        raise 'wrong location' unless File.identical?('.', #{root.inspect})
        raise 'failure after chdir'
      RUBY
      save_it(File.join(root, 'foo/b.yml'), 'after: [observe.rb]')
      save_it(File.join(root, 'foo/observe.rb'), "File.write(#{path.inspect}, Dir.pwd)")
      log = Loog::Buffer.new
      assert_includes(assert_raises(StandardError) { Judges::Test.new(log).run({}, [root]) }.message, '1 tests failed')
      assert_includes(log.to_s, 'failure after chdir')
      assert_path_exists(path)
      assert_equal(cwd, File.read(path))
      assert_equal(cwd, Dir.pwd)
    ensure
      Dir.chdir(cwd) unless File.identical?('.', cwd)
    end
  end
end
