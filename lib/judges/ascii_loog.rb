# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require_relative '../judges'

# ASCII wrapper for Loog logging facility.
#
# This class wraps any Loog logger and converts Unicode symbols to ASCII
# equivalents when the --ascii option is enabled.
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class Judges::AsciiLoog
  UNICODE_TO_ASCII = {
    '👍' => '+',
    '👎' => '-',
    '❌' => '!',
    '👉' => '>',
    '✓' => '+',
    '✗' => '!',
    '►' => '>',
    '◄' => '<',
    '▼' => 'v',
    '▲' => '^',
    '→' => '->',
    '⚠️' => '!',
    '⚠' => '!'
  }.freeze

  # Initialize the ASCII wrapper.
  # @param [Loog] loog The original logging facility to wrap
  def initialize(loog)
    @loog = loog
  end

  # Convert Unicode symbols to ASCII equivalents.
  # @param [String] message The message to convert
  # @return [String] The converted message with ASCII symbols
  def to_ascii(message)
    result = message.to_s
    if result.encoding != Encoding::UTF_8
      begin
        result = result.encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
      rescue Encoding::UndefinedConversionError, Encoding::InvalidByteSequenceError
        result = result.force_encoding(Encoding::UTF_8).encode(Encoding::UTF_8, invalid: :replace, undef: :replace)
      end
    end
    UNICODE_TO_ASCII.each do |unicode, ascii|
      result = result.gsub(unicode, ascii)
    end
    result.encode(Encoding::ASCII, invalid: :replace, undef: :replace, replace: '?')
  end

  %i[info warn error debug fatal unknown].each do |level|
    define_method(level) do |message = nil, &block|
      if block
        @loog.public_send(level, message && to_ascii(message)) { to_ascii(block.call) }
      else
        @loog.public_send(level, to_ascii(message))
      end
    end
  end

  # Delegate all other methods to the original logger.
  def method_missing(method, *, &)
    @loog.public_send(method, *, &)
  end

  # Check if the original logger responds to a method.
  def respond_to_missing?(method, include_private = false)
    @loog.respond_to?(method, include_private) || super
  end
end
