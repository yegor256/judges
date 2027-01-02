# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'English'
require 'baza-rb'
require 'elapsed'
require 'fileutils'
require 'iri'
require 'tmpdir'
require 'typhoeus'
require_relative '../../judges'
require_relative '../durable_placeholder'

# The +download+ command.
#
# This class is instantiated by the +bin/judges+ command line interface. You
# are not supposed to instantiate it yourself.
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class Judges::Download
  # Initialize.
  # @param [Loog] loog Logging facility
  def initialize(loog)
    @loog = loog
  end

  # Run the download command (called by the +bin/judges+ script).
  # @param [Hash] opts Command line options (start with '--')
  # @param [Array] args List of command line arguments
  # @raise [RuntimeError] If not exactly two arguments provided
  def run(opts, args)
    raise(ArgumentError, 'Exactly two arguments required') unless args.size == 2
    raise(StandardError, 'The download command needs the network, while --offline is set') if opts['offline']
    jname = args[0]
    path = args[1]
    raise(StandardError, "The path is a directory: #{path}") if File.directory?(path)
    name = File.basename(path)
    baza = BazaRb.new(
      opts['host'], opts['port'].to_i, opts['token'],
      ssl: opts['ssl'],
      timeout: (opts['timeout'] || 30).to_f,
      loog: @loog,
      retries: (opts['retries'] || 3).to_i
    )
    elapsed(@loog, level: Logger::INFO) do
      id = baza.durable_find(jname, name)
      if id.nil? || id.to_s.strip.empty?
        @loog.info("Durable '#{name}' not found in '#{jname}'")
        return
      end
      id = id.to_i
      @loog.info("Durable ##{id} ('#{name}') found in '#{jname}'")
      baza.durable_lock(id, opts['owner'] || 'default')
      begin
        download(baza, id, path, name)
        throw(:"👍 Downloaded durable ##{id} to #{path} (#{File.size(path)} bytes)")
      ensure
        unlock(baza, id, opts['owner'] || 'default')
      end
    end
  end

  private

  # Unlock the durable, preserving any in-flight exception.
  # @param [BazaRb] baza The durable storage client
  # @param [Integer] id The durable ID
  # @param [String] owner The lock owner
  def unlock(baza, id, owner)
    inflight = $ERROR_INFO
    baza.durable_unlock(id, owner)
  rescue StandardError => e
    raise if inflight.nil? || inflight.is_a?(UncaughtThrowError)
    msg = "Failed to unlock durable ##{id}: #{e.message}"
    @loog&.warn(msg)
    $loog&.warn(msg) if $loog && $loog != @loog
  end

  # Download the durable to a temporary location before replacing the target.
  # @param [BazaRb] baza The durable storage client
  # @param [Integer] id The durable ID
  # @param [String] path The destination path
  # @param [String] name The durable file name
  def download(baza, id, path, name)
    parent = File.dirname(path)
    FileUtils.mkdir_p(parent)
    Dir.mktmpdir('.judges-', parent) do |dir|
      downloaded = File.join(dir, name)
      baza.durable_load(id, downloaded)
      if Judges::DurablePlaceholder.incomplete?(downloaded)
        raise(StandardError, "Durable ##{id} is an incomplete upload; retry 'judges upload'")
      end
      File.rename(downloaded, path)
    end
  end
end
