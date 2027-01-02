# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'loog'
require 'webmock/minitest'
require 'zlib'
require_relative '../../lib/judges'
require_relative '../../lib/judges/commands/upload'
require_relative '../test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestUpload < Minitest::Test
  def test_rejects_an_incomplete_marker_as_content
    WebMock.disable_net_connect!
    stub_request(:get, 'https://example.org/durable-find?file=report.dat&pname=project')
      .to_return(status: 200, body: '42')
    stub_request(:get, 'https://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{https://example.org/durables/42/lock}).to_return(status: 302)
    stub_request(:put, 'https://example.org/durables/42').to_return(status: 200)
    stub_request(:post, %r{https://example.org/durables/42/unlock}).to_return(status: 302)
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'report.dat')
      Judges::DurablePlaceholder.write(path)
      assert_raises(ArgumentError) do
        Judges::Upload.new(Loog::NULL).run(
          { 'token' => 'test', 'host' => 'example.org', 'port' => 443, 'ssl' => true }, ['project', path]
        )
      end.tap { |error| assert_match(/incomplete upload marker/, error.message) }
    end
    assert_not_requested(:get, 'https://example.org/durable-find?file=report.dat&pname=project')
  end

  def test_upload_simple_durable
    WebMock.disable_net_connect!
    content = 'Hello, World!'
    stub_request(:get, 'https://example.org/durable-find?file=upload.txt&pname=myjudge').to_return(status: 404)
    stub_request(:get, 'https://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, 'https://example.org/durable-place')
      .with(body: /.*file=upload\.txt.*/)
      .to_return(status: 302, headers: { 'X-Zerocracy-DurableId' => '42' })
    stub_request(:post, %r{https://example.org/durables/42/lock}).to_return(status: 302)
    stub_request(:put, %r{https://example.org/durables/42}).to_return(status: 200)
    stub_request(:post, %r{https://example.org/durables/42/unlock}).to_return(status: 302)
    Dir.mktmpdir do |d|
      file = File.join(d, 'upload.txt')
      File.binwrite(file, content)
      loog = Loog::Buffer.new
      Judges::Upload.new(loog).run(
        {
          'token' => '000',
          'host' => 'example.org',
          'port' => 443,
          'ssl' => true,
          'owner' => 'default'
        },
        ['myjudge', file]
      )
      assert_includes(loog.to_s, "Uploaded #{file} to new durable")
    end
    assert_requested(:put, %r{https://example.org/durables/42}, times: 1) { |r| Zlib.gunzip(r.body) == content }
    assert_requested(:post, %r{https://example.org/durables/42/lock}, times: 1)
    assert_requested(:post, %r{https://example.org/durables/42/unlock}, times: 1)
  end

  def test_upload_with_custom_owner
    WebMock.disable_net_connect!
    content = "Binary\x00data\xFFhere".b
    stub_request(:get, 'http://example.org/durable-find?file=data.bin&pname=judge1').to_return(
      status: 200, body: '123'
    )
    stub_request(:get, 'http://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{http://example.org/durables/123/lock}).to_return(status: 302)
    stub_request(:put, 'http://example.org/durables/123').to_return(status: 200)
    stub_request(:post, %r{http://example.org/durables/123/unlock}).to_return(status: 302)
    Dir.mktmpdir do |d|
      file = File.join(d, 'data.bin')
      File.binwrite(file, content)
      Judges::Upload.new(Loog::NULL).run(
        {
          'token' => '000',
          'host' => 'example.org',
          'port' => 80,
          'ssl' => false,
          'owner' => 'custom'
        },
        ['judge1', file]
      )
    end
    assert_requested(:put, 'http://example.org/durables/123', times: 1) { |r| Zlib.gunzip(r.body) == content }
    assert_requested(:post, %r{http://example.org/durables/123/lock}, body: /owner=custom/, times: 1)
    assert_requested(:post, %r{http://example.org/durables/123/unlock}, body: /owner=custom/, times: 1)
  end

  def test_fails_on_http_error
    WebMock.disable_net_connect!
    stub_request(:get, 'http://example.org/durable-find?file=test.txt&pname=somejudge').to_return(status: 404)
    stub_request(:get, 'http://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, 'http://example.org/durable-place').to_return(status: 500)
    Dir.mktmpdir do |d|
      file = File.join(d, 'test.txt')
      File.write(file, 'content')
      assert_raises(StandardError) do
        Judges::Upload.new(Loog::NULL).run(
          {
            'token' => '000',
            'host' => 'example.org',
            'port' => 80,
            'ssl' => false,
            'owner' => 'none'
          },
          ['somejudge', file]
        )
      end
    end
  end

  def test_failed_save_leaves_marker
    placed = nil
    calls = []
    client = Object.new
    client.define_singleton_method(:durable_find) { |*| '' }
    client.define_singleton_method(:durable_place) do |_pname, path|
      placed = File.binread(path)
      42
    end
    client.define_singleton_method(:durable_lock) { |id, owner| calls << [:lock, id, owner] }
    client.define_singleton_method(:durable_save) do |id, _path|
      calls << [:save, id]
      raise(StandardError, 'save failed')
    end
    client.define_singleton_method(:durable_unlock) { |id, owner| calls << [:unlock, id, owner] }
    maker = ->(*_args, **_opts) { client }
    Dir.mktmpdir do |d|
      file = File.join(d, 'test.txt')
      File.write(file, 'content')
      BazaRb.stub(:new, maker) do
        assert_raises(StandardError) do
          Judges::Upload.new(Loog::NULL).run(
            { 'token' => '000', 'host' => 'example.org', 'port' => 80, 'ssl' => false, 'owner' => 'none' },
            ['somejudge', file]
          )
        end
      end
    end
    assert_equal(Judges::DurablePlaceholder::CONTENT, placed)
    assert_equal([[:lock, 42, 'none'], [:save, 42], [:unlock, 42, 'none']], calls)
  end

  def test_fails_with_wrong_number_of_arguments
    assert_raises(ArgumentError) do
      Judges::Upload.new(Loog::NULL).run({}, ['only_one_arg'])
    end
    assert_raises(ArgumentError) do
      Judges::Upload.new(Loog::NULL).run({}, %w[too many args])
    end
  end

  def test_fails_when_file_does_not_exist
    assert_raises(StandardError) do
      Judges::Upload.new(Loog::NULL).run(
        {
          'token' => '000',
          'host' => 'example.org',
          'port' => 80,
          'ssl' => false
        },
        ['myjudge', '/nonexistent/file.txt']
      )
    end
  end

  def test_fails_when_offline
    WebMock.disable_net_connect!
    assert_equal(
      'The upload command needs the network, while --offline is set',
      assert_raises(StandardError) do
        Judges::Upload.new(Loog::NULL).run({ 'offline' => true }, ['myjudge', 'file.txt'])
      end.message
    )
  end

  def test_original_error_on_unlock_failure
    WebMock.disable_net_connect!
    stub_request(:get, %r{https://example.org/durable-find}).to_return(status: 200, body: '42')
    stub_request(:get, 'https://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{https://example.org/durables/42/lock}).to_return(status: 302)
    stub_request(:put, %r{https://example.org/durables/42}).to_return(status: 500)
    stub_request(:post, %r{https://example.org/durables/42/unlock}).to_return(status: 503)
    loog = Loog::Buffer.new
    Dir.mktmpdir do |d|
      file = File.join(d, 'upload.txt')
      File.write(file, 'test data')
      e =
        assert_raises(StandardError) do
          Judges::Upload.new(loog).run(
            {
              'token' => '000',
              'host' => 'example.org',
              'port' => 443,
              'ssl' => true,
              'retries' => 1
            },
            ['myjudge', file]
          )
        end
      assert_includes(e.message, '500')
      refute_includes(e.message, '503')
      assert_includes(loog.to_s, 'Failed to unlock')
    end
  end

  def test_unlock_error_on_clean_success
    WebMock.disable_net_connect!
    stub_request(:get, %r{https://example.org/durable-find}).to_return(status: 200, body: '42')
    stub_request(:get, 'https://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{https://example.org/durables/42/lock}).to_return(status: 302)
    stub_request(:put, %r{https://example.org/durables/42}).to_return(status: 200)
    stub_request(:post, %r{https://example.org/durables/42/unlock}).to_return(status: 503)
    Dir.mktmpdir do |d|
      file = File.join(d, 'upload.txt')
      File.write(file, 'test data')
      assert_includes(
        assert_raises(StandardError) do
          Judges::Upload.new(Loog::NULL).run(
            {
              'token' => '000',
              'host' => 'example.org',
              'port' => 443,
              'ssl' => true,
              'retries' => 1
            },
            ['myjudge', file]
          )
        end.message,
        '503'
      )
    end
  end
end
