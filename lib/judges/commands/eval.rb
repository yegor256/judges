# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'elapsed'
require_relative '../../judges'
require_relative '../../judges/impex'

# The +eval+ command.
#
# This class is instantiated by the +bin/judges+ command line interface. You
# are not supposed to instantiate it yourself.
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class Judges::Eval
  # Initialize.
  # @param [Loog] loog Logging facility
  def initialize(loog)
    @loog = loog
  end

  # Run the eval command (called by the +bin/judges+ script).
  # @param [Hash] opts Command line options (start with '--')
  # @param [Array] args List of command line arguments
  # @raise [RuntimeError] If not exactly two arguments provided
  def run(opts, args)
    raise(ArgumentError, 'Exactly two arguments required') unless args.size == 2
    impex = Judges::Impex.new(@loog, args[0])
    elapsed(@loog, level: Logger::INFO) do
      previous = $fb
      begin
        $fb = impex.import(strict: false)
        if opts['log']
          require('factbase/logged')
          $fb = Factbase::Logged.new($fb, @loog)
        end
        directory = Dir.pwd
        begin
          eval(args[1], TOPLEVEL_BINDING.dup, File.join(directory, '(eval)')) # rubocop:disable Security/Eval
        rescue SyntaxError => e
          raise(StandardError, "The expression #{args[1].inspect} is not valid Ruby: #{e.message}", cause: e)
        rescue ScriptError => e
          raise(StandardError, "The expression #{args[1].inspect} failed: #{e.message}", cause: e)
        ensure
          Dir.chdir(directory) unless File.identical?(directory, '.')
        end
        impex.export($fb)
        throw(:'👍 Evaluated successfully')
      ensure
        $fb = previous
      end
    end
  end
end
