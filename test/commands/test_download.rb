# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'loog'
require 'webmock/minitest'
require_relative '../../lib/judges'
require_relative '../../lib/judges/commands/download'
require_relative '../test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestDownload < Minitest::Test
  def test_download_simple_durable
    WebMock.disable_net_connect!
    content = 'Hello, World!'
    stub_request(:get, 'https://example.org/durable-find?file=downloaded.txt&pname=myjudge').to_return(
      status: 200, body: '42'
    )
    stub_request(:get, 'https://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{https://example.org/durables/42/lock}).to_return(status: 302)
    stub_request(:get, 'https://example.org/durables/42').to_return(status: 200, body: content, headers: {})
    stub_request(:post, %r{https://example.org/durables/42/unlock}).to_return(status: 302)
    Dir.mktmpdir do |d|
      file = File.join(d, 'out', 'reports', 'downloaded.txt')
      refute_path_exists(File.dirname(file))
      Judges::Download.new(Loog::NULL).run(
        {
          'token' => '000',
          'host' => 'example.org',
          'port' => 443,
          'ssl' => true,
          'owner' => 'default'
        },
        ['myjudge', file]
      )
      assert_equal(content, File.read(file))
    end
    assert_requested(:post, %r{https://example.org/durables/42/lock}, times: 1)
    assert_requested(:post, %r{https://example.org/durables/42/unlock}, times: 1)
  end

  def test_download_with_custom_owner
    WebMock.disable_net_connect!
    content = 'Custom content'
    stub_request(:get, %r{http://example.org/durable-find}).to_return(status: 200, body: '123')
    stub_request(:get, 'http://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{http://example.org/durables/123/lock}).to_return(status: 302)
    stub_request(:get, 'http://example.org/durables/123').to_return(status: 200, body: content, headers: {})
    stub_request(:post, %r{http://example.org/durables/123/unlock}).to_return(status: 302)
    Dir.mktmpdir do |d|
      file = File.join(d, 'data.bin')
      File.write(file, 'old local content')
      Judges::Download.new(Loog::NULL).run(
        {
          'token' => '000',
          'host' => 'example.org',
          'port' => 80,
          'ssl' => false,
          'owner' => 'custom'
        },
        ['judge1', file]
      )
      assert_equal(content, File.read(file))
    end
  end

  def test_keeps_a_linked_backup
    Dir.mktmpdir do |dir|
      file = File.join(dir, 'data.fb')
      backup = File.join(dir, 'backup.fb')
      File.write(file, 'previous')
      File.link(file, backup)
      client = Object.new
      client.define_singleton_method(:durable_find) { |*| 7 }
      client.define_singleton_method(:durable_lock) { |*| true }
      client.define_singleton_method(:durable_unlock) { |*| true }
      client.define_singleton_method(:durable_load) { |_, path| File.write(path, 'new') }
      rename = File.method(:rename)
      mount = "#{File.expand_path(dir)}/"
      move =
        lambda do |from, to|
          raise(Errno::EXDEV) unless File.expand_path(from).start_with?(mount)
          rename.call(from, to)
        end
      File.stub(:rename, move) do
        BazaRb.stub(:new, client) { Judges::Download.new(Loog::NULL).run({}, ['job', file]) }
      end
      assert_equal('new', File.read(file))
      assert_equal('previous', File.read(backup))
      assert_equal(%w[backup.fb data.fb], Dir.children(dir).sort)
    end
  end

  def test_keeps_local_file_on_failure
    WebMock.disable_net_connect!
    stub_request(:get, 'http://example.org/durable-find?file=data.fb&pname=myjob').to_return(body: '7')
    stub_request(:get, 'http://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{http://example.org/durables/7/lock}).to_return(status: 302)
    stub_request(:get, 'http://example.org/durables/7').to_return(status: 500)
    stub_request(:post, %r{http://example.org/durables/7/unlock}).to_return(status: 302)
    Dir.mktmpdir do |d|
      file = File.join(d, 'data.fb')
      File.write(file, 'good local copy')
      assert_raises(StandardError) do
        Judges::Download.new(Loog::NULL).run(
          { 'token' => '000', 'host' => 'example.org', 'port' => 80, 'ssl' => false, 'retries' => 1 },
          ['myjob', file]
        )
      end
      assert_equal('good local copy', File.read(file))
      assert_equal(['data.fb'], Dir.children(d))
    end
  end

  def test_fails_on_http_error
    WebMock.disable_net_connect!
    stub_request(:get, 'http://example.org/durable-find?file=test.txt&pname=somejudge').to_return(
      status: 200, body: '99'
    )
    stub_request(:get, 'http://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{http://example.org/durables/99/lock}).to_return(status: 302)
    stub_request(:get, 'http://example.org/durables/99').to_return(
      status: 404, headers: { 'Content-Type' => 'text/plain' }
    )
    stub_request(:post, %r{http://example.org/durables/99/unlock}).to_return(status: 302)
    Dir.mktmpdir do |d|
      file = File.join(d, 'test.txt')
      assert_raises(BazaRb::ServerFailure) do
        Judges::Download.new(Loog::NULL).run(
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
    assert_requested(:post, %r{http://example.org/durables/99/unlock}, times: 1)
  end

  def test_refuses_incomplete_durable
    WebMock.disable_net_connect!
    stub_request(:get, 'http://example.org/durable-find?file=incomplete.txt&pname=broken').to_return(
      status: 200, body: '42'
    )
    stub_request(:get, 'http://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{http://example.org/durables/42/lock}).to_return(status: 302)
    stub_request(:get, 'http://example.org/durables/42').to_return(
      status: 200, body: "\x00JUDGES_DURABLE_UPLOAD_INCOMPLETE\x00".b, headers: {}
    )
    stub_request(:post, %r{http://example.org/durables/42/unlock}).to_return(status: 302)
    Dir.mktmpdir do |d|
      file = File.join(d, 'incomplete.txt')
      File.write(file, 'keep existing local file')
      assert_raises(StandardError) do
        Judges::Download.new(Loog::NULL).run(
          {
            'token' => '000',
            'host' => 'example.org',
            'port' => 80,
            'ssl' => false
          },
          ['broken', file]
        )
      end.tap { |error| assert_match(/incomplete upload/, error.message) }
      assert_equal('keep existing local file', File.read(file))
    end
  end

  def test_downloads_files_resembling_the_marker
    WebMock.disable_net_connect!
    marker = "\x00JUDGES_DURABLE_UPLOAD_INCOMPLETE\x00".b
    files = [marker.chop + "\x01".b, marker + "\xFF".b]
    stub_request(:get, 'http://example.org/durable-find?file=report.bin&pname=archive')
      .to_return(status: 200, body: '73')
    stub_request(:get, 'http://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{http://example.org/durables/73/lock}).to_return(status: 302)
    stub_request(:get, 'http://example.org/durables/73')
      .to_return(*files.map { |bytes| { status: 200, body: bytes, headers: {} } })
    stub_request(:post, %r{http://example.org/durables/73/unlock}).to_return(status: 302)
    Dir.mktmpdir do |dir|
      path = File.join(dir, 'report.bin')
      files.each do |bytes|
        Judges::Download.new(Loog::NULL).run(
          { 'token' => '000', 'host' => 'example.org', 'port' => 80, 'ssl' => false },
          ['archive', path]
        )
        assert_equal(bytes, File.binread(path))
      end
    end
    assert_requested(:post, %r{http://example.org/durables/73/lock}, times: files.size)
    assert_requested(:get, 'http://example.org/durables/73', times: files.size)
    assert_requested(:post, %r{http://example.org/durables/73/unlock}, times: files.size)
  end

  def test_fails_with_wrong_number_of_arguments
    assert_raises(ArgumentError) do
      Judges::Download.new(Loog::NULL).run({}, ['only_one_arg'])
    end
    assert_raises(ArgumentError) do
      Judges::Download.new(Loog::NULL).run({}, %w[too many args])
    end
  end

  def test_handles_empty_durable_id_as_not_found
    calls = []
    baza = Object.new
    baza.define_singleton_method(:durable_find) { |*| '' }
    %i[durable_lock durable_load durable_unlock].each do |m|
      baza.define_singleton_method(m) { |*a| calls << [m, *a] }
    end
    Dir.mktmpdir do |d|
      file = File.join(d, 'empty.txt')
      BazaRb.stub(:new, baza) do
        Judges::Download.new(Loog::NULL).run(
          { 'token' => '000', 'host' => 'example.org', 'port' => 80, 'ssl' => false },
          ['empty', file]
        )
      end
      assert_empty(calls, 'a durable with an empty ID is locked and loaded')
    end
  end

  def test_handles_not_found_durable
    WebMock.disable_net_connect!
    stub_request(:get, 'http://example.org/durable-find?file=missing.txt&pname=notfound').to_return(status: 404)
    Dir.mktmpdir do |d|
      file = File.join(d, 'missing.txt')
      download = Judges::Download.new(Loog::NULL)
      opts = { 'token' => '000', 'host' => 'example.org', 'port' => 80, 'ssl' => false }
      download.run(opts, ['notfound', file])
      refute_path_exists(file)
      original = 'local copy'
      File.binwrite(file, original)
      download.run(opts, ['notfound', file])
      assert_path_exists(file)
      assert_equal(original, File.binread(file))
    end
  end

  def test_fails_when_offline
    WebMock.disable_net_connect!
    assert_equal(
      'The download command needs the network, while --offline is set',
      assert_raises(StandardError) do
        Judges::Download.new(Loog::NULL).run({ 'offline' => true }, ['myjudge', 'file.txt'])
      end.message
    )
  end

  def test_original_error_on_unlock_failure
    WebMock.disable_net_connect!
    stub_request(:get, %r{http://example.org/durable-find}).to_return(status: 200, body: '99')
    stub_request(:get, 'http://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{http://example.org/durables/99/lock}).to_return(status: 302)
    stub_request(:get, %r{http://example.org/durables/99}).to_return(status: 404)
    stub_request(:post, %r{http://example.org/durables/99/unlock}).to_return(status: 503)
    loog = Loog::Buffer.new
    Dir.mktmpdir do |d|
      file = File.join(d, 'test.txt')
      e =
        assert_raises(StandardError) do
          Judges::Download.new(loog).run(
            {
              'token' => '000',
              'host' => 'example.org',
              'port' => 80,
              'ssl' => false,
              'owner' => 'none',
              'retries' => 1
            },
            ['somejudge', file]
          )
        end
      assert_includes(e.message, '404')
      refute_includes(e.message, '503')
      assert_includes(loog.to_s, 'Failed to unlock')
    end
  end

  def test_unlock_error_on_clean_success
    WebMock.disable_net_connect!
    stub_request(:get, %r{http://example.org/durable-find}).to_return(status: 200, body: '99')
    stub_request(:get, 'http://example.org/csrf').to_return(body: 'test-csrf-token')
    stub_request(:post, %r{http://example.org/durables/99/lock}).to_return(status: 302)
    stub_request(:get, %r{http://example.org/durables/99}).to_return(status: 200, body: 'content', headers: {})
    stub_request(:post, %r{http://example.org/durables/99/unlock}).to_return(status: 503)
    Dir.mktmpdir do |d|
      file = File.join(d, 'test.txt')
      assert_includes(
        assert_raises(StandardError) do
          Judges::Download.new(Loog::NULL).run(
            {
              'token' => '000',
              'host' => 'example.org',
              'port' => 80,
              'ssl' => false,
              'owner' => 'none',
              'retries' => 1
            },
            ['somejudge', file]
          )
        end.message,
        '503'
      )
    end
  end
end
