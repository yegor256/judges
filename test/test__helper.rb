# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

$stdout.sync = true

require 'coverage'
require 'simplecov'
require 'simplecov-cobertura'
unless Coverage.running? || ENV['PICKS']
  SimpleCov.command_name('test')
  SimpleCov.formatter = SimpleCov::Formatter::MultiFormatter.new(
    [
      SimpleCov::Formatter::HTMLFormatter,
      SimpleCov::Formatter::CoberturaFormatter
    ]
  )
  SimpleCov.minimum_coverage(90)
  SimpleCov.minimum_coverage_by_file(80)
  SimpleCov.start do
    add_filter 'test/'
    add_filter 'vendor/'
    add_filter 'target/'
    add_filter 'Rakefile'
    track_files 'lib/**/*.rb'
    track_files '*.rb'
  end
end

require 'minitest/autorun'
require 'minitest/mock'
require 'minitest/reporters'
Minitest::Reporters.use!([Minitest::Reporters::SpecReporter.new])
Minitest.load(:minitest_reporter)

if ENV['RACK_ENV'] == 'test'
  require 'minitest/retry'
  Minitest::Retry.use!
end

class Minitest::Test
  def save_it(file, content)
    require('fileutils')
    FileUtils.mkdir_p(File.dirname(file))
    File.binwrite(file, content)
  end
end
