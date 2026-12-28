# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'elapsed'
require 'time'
require_relative '../../judges'
require_relative '../../judges/impex'

# The +trim+ command.
#
# This class is instantiated by the +bin/judges+ command line interface. You
# are not supposed to instantiate it yourself.
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class Judges::Trim
  # Initialize.
  # @param [Loog] loog Logging facility
  def initialize(loog)
    @loog = loog
  end

  # Run the trim command (called by the +bin/judges+ script).
  # @param [Hash] opts Command line options (start with '--')
  # @param [Array] args List of command line arguments
  # @raise [RuntimeError] If not exactly one argument provided
  def run(opts, args)
    raise(ArgumentError, 'Exactly one argument required') unless args.size == 1
    impex = Judges::Impex.new(@loog, args[0])
    fb = impex.import
    elapsed(@loog, level: Logger::INFO) do
      kept = remaining(fb, opts['query'])
      deleted = fb.size - kept.size
      throw(:'⚠️ No facts deleted') if deleted.zero?
      impex.export(kept)
      throw(:"👍 #{deleted} fact(s) deleted")
    end
  end

  private

  # Track original positions in a temporary view, including when a selector
  # returns copies and the input has missing or repeated _id values.
  def remaining(fb, query)
    maps = fb.each.to_a
    key = '_judges_row'
    key = "#{key}_" while query.to_s.include?(key) || maps.any? { |map| map.key?(key) }
    view = Factbase.new(maps.map.with_index { |map, pos| map.merge(key => [pos]) })
    removed = view.query(query).each.to_h { |fact| [fact[key].first, true] }
    Factbase.new(maps.reject.with_index { |_, pos| removed.key?(pos) })
  end
end
