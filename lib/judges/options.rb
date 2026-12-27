# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'others'
require_relative '../judges'

# Options for Ruby scripts in the judges.
#
# This class manages configuration options that can be passed to judge scripts.
# Options are key-value pairs that can be provided in various formats and are
# normalized into a hash with symbol keys. Values are automatically converted
# to appropriate types (integers for numeric strings, etc.).
#
# The class also provides dynamic method access to options using the 'others' gem,
# allowing options to be accessed as method calls.
#
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class Judges::Options
  # Initialize a new Options instance.
  #
  # @param [Array<String>, String, Hash, nil] pairs List of key-value pairs.
  #   Can be provided as:
  #   - Array of strings: ["token=af73cd3", "max_speed=1"]
  #   - Comma-separated string: "token=af73cd3,max_speed=1" (escape commas as \\,)
  #   - Hash: { token: "af73cd3", max_speed: 1 }
  #   - nil: Creates empty options
  # @example Initialize with array
  #   options = Judges::Options.new(["token=abc123", "debug=true"])
  # @example Initialize with string
  #   options = Judges::Options.new("token=abc123,debug")
  # @example Initialize with hash
  #   options = Judges::Options.new({ token: "abc123", debug: true })
  def initialize(pairs = nil)
    @pairs = pairs.dup
  end

  # Check if options are empty.
  #
  # @return [Boolean] true if no options are set, false otherwise
  # @example Check if options are empty
  #   options = Judges::Options.new
  #   options.empty? # => true
  #   options = Judges::Options.new(["key=value"])
  #   options.empty? # => false
  def empty?
    to_h.empty?
  end

  # Fetch an option by name.
  #
  # @param [Symbol, String] name The option name, case-insensitive
  # @return [Object] The option value
  # @raise [KeyError] If the option is absent
  # @example Fetch an option
  #   options = Judges::Options.new(['token=abc123'])
  #   options[:token] # => "abc123"
  def [](name)
    lookup(name)
  end

  # Merge with another Options object.
  #
  # Creates a new Options instance containing values from both this instance
  # and the other. Values from the other Options object override values
  # with the same key in this instance.
  #
  # @param [Judges::Options] other The other options to merge
  # @return [Judges::Options] A new Options object with merged values
  # @example Merge two Options objects
  #   opts1 = Judges::Options.new(["token=abc", "debug=true"])
  #   opts2 = Judges::Options.new(["token=xyz", "verbose=true"])
  #   merged = opts1 + opts2
  #   # merged now has token=xyz, debug=true, verbose=true
  def +(other)
    h = to_h
    other.to_h.each do |k, v|
      h[k] = v
    end
    Judges::Options.new(h)
  end

  # Convert options to a string representation.
  #
  # Creates a human-readable string representation of all options,
  # suitable for logging. Sensitive values (longer than 8 characters)
  # are partially masked with asterisks for security.
  #
  # @return [String] Formatted string with each option on a new line
  # @example Convert to string
  #   options = Judges::Options.new(["token=supersecrettoken", "debug=true"])
  #   puts options.to_s
  #   # Output:
  #   # debug → "true"
  #   # token → "supe****oken"
  def to_s
    to_h.map do |k, v|
      v =
        if v.is_a?(String)
          "\"#{mask(v)}\""
        elsif v.to_s.length > 8
          "#{mask(v.to_s)} (#{v.class.name})"
        else
          "#{v} (#{v.class.name})"
        end
      "#{k} → #{v}"
    end.sort.join("\n")
  end

  # Convert options to hash.
  #
  # Converts the raw pairs into a normalized hash with the following transformations:
  # - Keys are converted to uppercase symbols
  # - Values without equals sign get 'true' as value
  # - Numeric strings are converted to integers
  # - Leading/trailing whitespace is stripped
  # - Empty or nil keys are rejected
  #
  # @return [Hash] The options as a hash with symbol keys
  # @example Convert to hash
  #   options = Judges::Options.new("token=abc123,max_speed=100,debug")
  #   options.to_h # => { TOKEN: "abc123", MAX_SPEED: 100, DEBUG: "true" }
  #   Judges::Options.new("message=hello\\,world").to_h # => { MESSAGE: "hello,world" }
  def to_h
    @to_h ||= normalize_to_h
    @to_h.transform_values(&:dup)
  end

  private

  def lookup(name)
    k = symbol(name)
    raise(KeyError, "Option '#{name}' is absent") unless to_h.key?(k)
    to_h[k]
  end

  def symbol(name)
    name.to_s.strip.upcase.to_sym
  end

  def mask(value)
    return '*' * value.length if value.length <= 8
    "#{value[0..3]}#{'*' * (value.length - 8)}#{value[-4..]}"
  end

  def normalize_to_h
    pp = parse_pairs
    pp
      .reject { |k, _| k.nil? }
      .compact
      .reject { |k, _| k.to_s.strip.empty? }
      .to_h
      .transform_values { |v| v.nil? ? 'true' : v }
      .transform_values { |v| v.is_a?(String) ? v.strip : v }
      .transform_values { |v| v.is_a?(String) && v.match?(/\A-?(?:0|[1-9][0-9]*)\z/) ? v.to_i : v }
      .transform_keys { |k| k.to_s.strip.upcase.to_sym }
  end

  def parse_pairs
    pp = @pairs || []
    pp = split_pairs(pp) if pp.is_a?(String)
    if pp.is_a?(Array)
      pp = pp
        .compact
        .map(&:strip)
        .reject(&:empty?)
        .map { |s| s.split('=', 2) }
        .map { |a| a.size == 1 ? [a[0], 'true'] : a }
        .map { |a| [a[0].strip.upcase, a[1]] }
        .reject { |a| a[0].empty? }
        .to_h
    end
    pp
  end

  # Split a comma-separated option string, preserving escaped commas.
  # @param [String] string Options in the comma-separated form
  # @return [Array<String>] Individual option pairs
  def split_pairs(string) # rubocop:disable Elegant/GoodMethodName
    pairs = []
    current = +''
    escaped = false
    string.each_char do |char|
      if escaped
        current << (['\\', ','].include?(char) ? char : "\\#{char}")
        escaped = false
      elsif char == '\\'
        escaped = true
      elsif char == ','
        pairs << current
        current = +''
      else
        current << char
      end
    end
    current << '\\' if escaped
    pairs << current
    pairs
  end

  others do |*args|
    lookup(args[0])
  end

  public

  # Check whether an option or a real method is available.
  #
  # Replaces the gem's always-true version, so the standard implementation
  # (which consults respond_to_missing?) applies.
  #
  # @param [Symbol, String] name The name to check
  # @param [Boolean] include_private Whether private methods count as available
  # @return [Boolean] true if the option exists or the method is real
  # @example Check an option
  #   options = Judges::Options.new(['token=abc123'])
  #   options.respond_to?(:token) # => true
  #   options.respond_to?(:bogus) # => false
  def respond_to?(name, include_private = false) # rubocop:disable Elegant/GoodMethodName, Style/OptionalBooleanParameter
    super
  end

  private

  def respond_to_missing?(name, include_private = false)
    to_h.key?(symbol(name)) || super
  end
end
