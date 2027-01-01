# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'loog'
require 'webmock/minitest'
require_relative '../../lib/judges'
require_relative '../../lib/judges/commands/download'
require_relative '../../lib/judges/commands/upload'
require_relative '../test__helper'

class TestDurableLock < Minitest::Test
  def test_upload_stops_when_the_durable_is_busy
    refused(Judges::Upload, :put)
  end

  def test_download_stops_when_the_durable_is_busy
    refused(Judges::Download, :get)
  end

  private

  def refused(command, transfer)
    host = 'https://example.org'
    stub_request(:get, "#{host}/durable-find?file=data.fb&pname=reports").to_return(body: '42')
    stub_request(:get, "#{host}/csrf").to_return(body: 'test-csrf-token')
    lock = stub_request(:post, "#{host}/durables/42/lock").to_return(status: 409)
    unlock = stub_request(:post, "#{host}/durables/42/unlock").to_return(status: 302)
    opts = { 'token' => '000', 'host' => 'example.org', 'port' => 443, 'ssl' => true, 'retries' => 1 }
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'data.fb')
      File.write(file, 'local data')
      assert_raises(BazaRb::ServerFailure) { command.new(Loog::NULL).run(opts, ['reports', file]) }
      assert_requested(lock, times: 1)
      assert_not_requested(transfer, "#{host}/durables/42")
      assert_not_requested(unlock)
      assert_equal('local data', File.read(file))
    end
  end
end
