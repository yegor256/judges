# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'factbase'

Then(/^the selected judges in "([^"]+)" are "([^"]+)"$/) do |file, names|
  fb = Factbase.new
  fb.import(File.binread(file))
  actual = fb.query('(exists selected)').each.map(&:selected).sort
  unless actual == names.split(',')
    raise(StandardError, "Expected #{names} in #{file}, got #{actual.inspect}")
  end
end
