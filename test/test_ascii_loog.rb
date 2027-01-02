# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'loog'
require_relative '../lib/judges/ascii_loog'
require_relative 'test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestAsciiLoog < Minitest::Test
  def test_converts_unicode_symbols
    buf = Loog::Buffer.new
    loog = Judges::AsciiLoog.new(buf)
    loog.info('👍 Success message')
    loog.warn('❌ Warning message')
    loog.error('👎 Error message')
    loog.info('👉 Running test')
    output = buf.to_s
    refute_includes(output, '👍')
    refute_includes(output, '❌')
    refute_includes(output, '👎')
    refute_includes(output, '👉')
  end

  def test_converts_all_defined_symbols
    buf = Loog::Buffer.new
    loog = Judges::AsciiLoog.new(buf)
    Judges::AsciiLoog::UNICODE_TO_ASCII.each_key do |unicode|
      loog.info("Test #{unicode} symbol")
      refute_includes(buf.to_s, unicode)
    end
  end

  def test_leaves_non_unicode_text_unchanged
    buf = Loog::Buffer.new
    message = 'Regular ASCII message with + and - symbols'
    Judges::AsciiLoog.new(buf).info(message)
    assert_includes(buf.to_s, message)
  end

  def test_handles_empty_and_nil_messages
    buf = Loog::Buffer.new
    loog = Judges::AsciiLoog.new(buf)
    loog.info('')
    loog.info(nil)
    refute_nil(buf.to_s)
  end

  def test_delegates_unknown_methods
    mock = Minitest::Mock.new
    mock.expect(:some_custom_method, 'result', ['arg'])
    assert_equal('result', Judges::AsciiLoog.new(mock).some_custom_method('arg'))
    mock.verify
  end

  def test_forwards_keywords_to_logger_extensions
    logger = Object.new
    logger.define_singleton_method(:tagged) { |tag, level:, &block| [tag, level, block.call] }
    wrapped = Judges::AsciiLoog.new(logger)
    assert_respond_to(wrapped, :tagged)
    assert_equal(['sync', :info, 'complete'], wrapped.tagged('sync', level: :info) { 'complete' })
  end

  def test_responds_to_original_logger_methods
    loog = Judges::AsciiLoog.new(Loog::Buffer.new)
    assert_respond_to(loog, :info)
    assert_respond_to(loog, :warn)
    assert_respond_to(loog, :error)
    assert_respond_to(loog, :debug)
  end

  def test_converts_lazy_messages_only_when_logged
    buf = Loog::Buffer.new
    buf.level = Logger::INFO
    loog = Judges::AsciiLoog.new(buf)
    loog.info { '✓ ready' }
    loog.warn('builder') { '⚠ warning' }
    loog.debug { flunk('A disabled debug block must not run') }
    loog.fatal('✗ failed')
    assert_includes(buf.to_s, '+ ready')
    assert_includes(buf.to_s, '! warning')
    assert_includes(buf.to_s, '! failed')
  end

  def test_converts_raw_log_lines
    output = StringIO.new
    Judges::AsciiLoog.new(Logger.new(output)) << "✓ ready\n"
    assert_equal("+ ready\n", output.string, 'A raw log line still contains the check mark')
  end

  def test_mixed_unicode_and_ascii
    buf = Loog::Buffer.new
    Judges::AsciiLoog.new(buf).info('Mixed: 👍 success and ❌ failure')
    output = buf.to_s
    refute_includes(output, '👍')
    refute_includes(output, '❌')
  end

  def test_multiple_same_symbols
    buf = Loog::Buffer.new
    Judges::AsciiLoog.new(buf).info('👍👍👍 Triple success')
    refute_includes(buf.to_s, '👍')
  end

  def test_handles_binary_encoding
    buf = Loog::Buffer.new
    Judges::AsciiLoog.new(buf).info((+'👍 Success message').force_encoding('ASCII-8BIT'))
    assert_includes(buf.to_s, '+ Success message')
    refute_includes(buf.to_s, '👍')
  end

  def test_handles_binary_with_invalid_bytes
    buf = Loog::Buffer.new
    Judges::AsciiLoog.new(buf).info((+"👍 \xFF bad byte").force_encoding('ASCII-8BIT'))
    output = buf.to_s
    assert_includes(output, '+')
    assert_includes(output, 'bad byte')
    refute_includes(output, '👍')
  end

  def test_handles_binary_with_cyrillic_and_symbols
    buf = Loog::Buffer.new
    Judges::AsciiLoog.new(buf).info((+'Привет ❌ failure').force_encoding('ASCII-8BIT'))
    output = buf.to_s
    assert_includes(output, '?????? ! failure')
    assert_predicate(output, :ascii_only?)
    refute_includes(output, '❌')
  end

  def test_handles_utf_sixteen_message
    buf = Loog::Buffer.new
    Judges::AsciiLoog.new(buf).info('OK → yes'.encode(Encoding::UTF_16LE))
    assert_includes(buf.to_s, 'OK -> yes')
  end

  def test_handles_frozen_binary_string
    buf = Loog::Buffer.new
    Judges::AsciiLoog.new(buf).info((+'👉 Frozen step').force_encoding('ASCII-8BIT').freeze)
    output = buf.to_s
    assert_includes(output, '> Frozen step')
    refute_includes(output, '👉')
  end

  def test_handles_binary_without_unicode
    buf = Loog::Buffer.new
    Judges::AsciiLoog.new(buf).info((+'plain ascii payload').force_encoding('ASCII-8BIT'))
    assert_includes(buf.to_s, 'plain ascii payload')
  end

  def test_handles_mixed_encodings
    loog = Judges::AsciiLoog.new(Loog::Buffer.new)
    messages = [
      (+'GET https://example.org:443/test -> 503 (0.00s)').force_encoding('ASCII-8BIT'),
      (+'X-Zerocracy-Failure: Service unavailable').force_encoding('BINARY'),
      (+'Unicode: ❌ in binary').force_encoding('ASCII-8BIT')
    ]
    messages.each do |msg|
      loog.error(msg)
    end
  end

  def test_converts_the_arrow
    buf = Loog::Buffer.new
    Judges::AsciiLoog.new(buf).info('TOKEN → "abc"')
    assert_includes(buf.to_s, 'TOKEN -> "abc"')
  end

  def test_converts_the_warning_sign
    buf = Loog::Buffer.new
    Judges::AsciiLoog.new(buf).info('⚠️ No facts deleted')
    assert_includes(buf.to_s, '! No facts deleted')
  end

  def test_leaves_nothing_outside_ascii
    buf = Loog::Buffer.new
    Judges::AsciiLoog.new(buf).info('café → ☃')
    assert_predicate(buf.to_s, :ascii_only?)
  end
end
