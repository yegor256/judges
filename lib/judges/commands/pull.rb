# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'English'
require 'baza-rb'
require 'elapsed'
require 'iri'
require 'typhoeus'
require_relative '../../judges'
require_relative '../../judges/impex'

# The +pull+ command.
#
# This class is instantiated by the +bin/judges+ command line interface. You
# are not supposed to instantiate it yourself.
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class Judges::Pull
  # Initialize.
  # @param [Loog] loog Logging facility
  def initialize(loog)
    @loog = loog
  end

  # Run the pull command (called by the +bin/judges+ script).
  # @param [Hash] opts Command line options (start with '--')
  # @param [Array] args List of command line arguments
  # @raise [RuntimeError] If not exactly two arguments provided
  def run(opts, args)
    raise(ArgumentError, 'Exactly two arguments required') unless args.size == 2
    raise(StandardError, 'The pull command needs the network, while --offline is set') if opts['offline']
    fb = Factbase.new
    baza = BazaRb.new(
      opts['host'], opts['port'].to_i, opts['token'],
      ssl: opts['ssl'],
      timeout: (opts['timeout'] || 30).to_f,
      loog: @loog,
      retries: (opts['retries'] || 3).to_i
    )
    name = args[0]
    elapsed(@loog, level: Logger::INFO) do
      if baza.name_exists?(name)
        jid = wait(name, baza, baza.recent(name), opts['wait'])
        baza.lock(name, opts['owner'])
        begin
          verify(baza, name, jid)
          fb.import(baza.pull(jid))
          Judges::Impex.new(@loog, args[1]).export(fb)
        ensure
          unlock(baza, name, opts['owner'])
        end
        throw(:"👍 Pulled #{fb.size} facts by name '#{name}'")
      else
        throw(:"⚠️ Nothing to pull - name '#{name}' not found on server")
      end
    end
  end

  private

  # Unlock the factbase, preserving any in-flight exception.
  # @param [BazaRb] baza The client
  # @param [String] name The factbase name
  # @param [String] owner The lock owner
  def unlock(baza, name, owner)
    inflight = $ERROR_INFO
    baza.unlock(name, owner)
  rescue StandardError => e
    raise if inflight.nil? || inflight.is_a?(UncaughtThrowError)
    msg = "Failed to unlock '#{name}': #{e.message}"
    @loog&.warn(msg)
    $loog&.warn(msg) if $loog && $loog != @loog
  end

  # Check the selected job again under the lock, after waiting without it.
  def verify(baza, name, jid)
    current = baza.recent(name)
    unless current == jid
      raise(StandardError, "The latest job for '#{name}' changed from ##{jid} to ##{current}, retry pull")
    end
    return if baza.exit_code(jid).zero?
    @loog.warn("STDOUT of the job ##{jid} (from the server):\n#{baza.stdout(jid)}")
    raise(StandardError, "The job ##{jid} ('#{name}') is broken, maybe you should expire it")
  end

  def wait(name, baza, id, limit)
    raise(StandardError, 'Waiting time is nil') if limit.nil?
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    loop do
      break if baza.finished?(id)
      duration = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
      if limit <= 0 || duration >= limit
        raise(StandardError, "Time is over, the job ##{id} ('#{name}') is still not completed")
      end
      @loog.debug("Still waiting for the job ##{id} ('#{name}') to finish... (#{format('%.2f', duration)}s already)")
      sleep([1, limit - duration].min)
    end
    id
  end
end
