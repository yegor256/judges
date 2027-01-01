# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'loog'
require 'webmock/minitest'
require_relative '../../lib/judges'
require_relative '../../lib/judges/commands/push'
require_relative '../test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestPush < Minitest::Test
  def test_push_simple_factbase
    WebMock.disable_net_connect!
    stub_request(:get, 'https://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{https://example.org/lock/foo}).to_return(status: 302)
    stub_request(:post, %r{https://example.org/unlock/foo}).to_return(status: 302)
    stub_request(:put, 'https://example.org/push/foo').to_return(status: 200, body: '42')
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.foo_bar = 42
      File.binwrite(file, fb.export)
      Judges::Push.new(Loog::NULL).run(
        {
          'token' => '000',
          'host' => 'example.org',
          'port' => 443,
          'ssl' => true,
          'owner' => 'none'
        },
        ['foo', file]
      )
      Judges::Push.new(Loog::NULL).run(
        {
          'token' => '000',
          'host' => 'example.org',
          'port' => 443,
          'ssl' => true,
          'owner' => 'none',
          'zip' => false
        },
        ['foo', file]
      )
    end
  end

  def test_keeps_a_fractional_timeout
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.foo = 1
      File.binwrite(file, fb.export)
      seen = nil
      fake = Object.new
      fake.define_singleton_method(:lock) { |*| true }
      fake.define_singleton_method(:unlock) { |*| true }
      fake.define_singleton_method(:push) { |*| 42 }
      maker =
        lambda do |*_args, **kwargs|
          seen = kwargs[:timeout]
          fake
        end
      BazaRb.stub(:new, maker) do
        Judges::Push.new(Loog::NULL).run(
          {
            'token' => '000',
            'host' => 'example.org',
            'port' => 443,
            'ssl' => true,
            'owner' => 'none',
            'timeout' => 0.5
          },
          ['foo', file]
        )
      end
      assert_in_delta(0.5, seen)
    end
  end

  def test_fails_on_http_error
    WebMock.disable_net_connect!
    stub_request(:get, 'http://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{http://example.org/lock/foo}).to_return(status: 302)
    stub_request(:put, 'http://example.org/push/foo').to_return(status: 500)
    stub_request(:post, %r{http://example.org/unlock/foo}).to_return(status: 302)
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.foo_bar = 42
      File.binwrite(file, fb.export)
      assert_raises(StandardError) do
        Judges::Push.new(Loog::NULL).run(
          {
            'token' => '000',
            'host' => 'example.org',
            'port' => 80,
            'ssl' => false,
            'owner' => 'none'
          },
          ['foo', file]
        )
      end
    end
  end

  def test_fails_when_offline
    WebMock.disable_net_connect!
    assert_equal(
      'The push command needs the network, while --offline is set',
      assert_raises(StandardError) do
        Judges::Push.new(Loog::NULL).run({ 'offline' => true }, ['foo', 'file.fb'])
      end.message
    )
  end

  def test_original_error_on_unlock_failure
    WebMock.disable_net_connect!
    stub_request(:get, 'http://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{http://example.org/lock/foo}).to_return(status: 302)
    stub_request(:put, 'http://example.org/push/foo').to_return(status: 500)
    stub_request(:post, %r{http://example.org/unlock/foo}).to_return(status: 503)
    loog = Loog::Buffer.new
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.foo_bar = 42
      File.binwrite(file, fb.export)
      e =
        assert_raises(StandardError) do
          Judges::Push.new(loog).run(
            {
              'token' => '000',
              'host' => 'example.org',
              'port' => 80,
              'ssl' => false,
              'owner' => 'none',
              'retries' => 1
            },
            ['foo', file]
          )
        end
      assert_includes(e.message, '500')
      refute_includes(e.message, '503')
      assert_includes(loog.to_s, 'Failed to unlock')
    end
  end

  def test_stops_when_the_lock_is_taken
    stub_request(:get, 'https://example.org/csrf').to_return(body: 'test-csrf-token')
    lock = stub_request(:post, 'https://example.org/lock/report').to_return(status: 409)
    push = stub_request(:put, 'https://example.org/push/report').to_return(status: 200, body: '42')
    unlock = stub_request(:post, 'https://example.org/unlock/report').to_return(status: 302)
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'local.fb')
      fb = Factbase.new
      fb.insert.score = 42
      File.binwrite(path, fb.export)
      log = Loog::Buffer.new
      error =
        assert_raises(RuntimeError) do
          Judges::Push.new(log).run(
            {
              'host' => 'example.org',
              'port' => 443,
              'ssl' => true,
              'token' => '000',
              'owner' => 'runner'
            },
            ['report', path]
          )
        end
      assert_includes(error.message, 'already locked')
      assert_includes(error.message, 'report')
      assert_requested(lock, times: 1)
      assert_not_requested(push)
      assert_not_requested(unlock)
      refute_includes(log.to_s, 'Pushed')
    end
  end

  def test_unlock_error_on_clean_success
    WebMock.disable_net_connect!
    stub_request(:get, 'http://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{http://example.org/lock/foo}).to_return(status: 302)
    stub_request(:put, 'http://example.org/push/foo').to_return(status: 200, body: '42')
    stub_request(:post, %r{http://example.org/unlock/foo}).to_return(status: 503)
    Dir.mktmpdir do |d|
      file = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.foo_bar = 42
      File.binwrite(file, fb.export)
      assert_includes(
        assert_raises(StandardError) do
          Judges::Push.new(Loog::NULL).run(
            {
              'token' => '000',
              'host' => 'example.org',
              'port' => 80,
              'ssl' => false,
              'owner' => 'none',
              'retries' => 1
            },
            ['foo', file]
          )
        end.message,
        '503'
      )
    end
  end
end
