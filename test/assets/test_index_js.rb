# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'factbase'
require 'ferrum'
require 'loog'
require 'online'
require 'tmpdir'
require 'webmock/minitest'
require_relative '../../lib/judges'
require_relative '../../lib/judges/commands/print'
require_relative '../test__helper'

# Test of the script of the HTML report, run by Chrome.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestIndexJs < Minitest::Test
  def test_sorts_integers_next_to_an_empty_fact
    WebMock.enable_net_connect!
    skip('We are offline') unless online?
    fb = Factbase.new
    fb.insert
    [2, 3, 1].each { |i| fb.insert.stamp = 1_735_689_600_000_000_000 + i }
    cells = "Array.from(document.querySelectorAll('#facts tbody td:first-child'), (td) => td.textContent.trim())"
    browse(fb) do |browser|
      header = browser.at_css('#facts th.sorter')
      [
        %w[1735689600000000001 1735689600000000002 1735689600000000003 nothing],
        %w[1735689600000000003 1735689600000000002 1735689600000000001 nothing]
      ].each do |order|
        header.click
        browser.wait_until(timeout: 5) { browser.evaluate(cells) == order }
        assert_empty(browser.console.select { |m| m.source == :exception }.map(&:text))
        assert_equal(order, browser.evaluate(cells))
      end
    end
  end

  def test_sorts_large_integers_with_floats
    WebMock.enable_net_connect!
    skip('We are offline') unless online?
    fb = Factbase.new
    base = 1_735_689_600_000_000_000
    values = [base + 2, base + 3, base + 1, 0.5, -1.25, 2.0e21]
    values.each { |value| fb.insert.stamp = value }
    cells = "Array.from(document.querySelectorAll('#facts tbody td:first-child'), (td) => td.textContent.trim())"
    browse(fb) do |browser|
      header = browser.at_css('#facts th.sorter')
      sorted = values.sort.map(&:to_s)
      [sorted, sorted.reverse].each do |order|
        header.click
        browser.wait_until(timeout: 5) { browser.evaluate(cells) == order }
        assert_empty(browser.console.select { |m| m.source == :exception }.map(&:text))
        assert_equal(order, browser.evaluate(cells))
      end
    end
  end

  private

  def browse(fb, &)
    stub_request(:get, %r{\Ahttps://yegor256\.github\.io/judges/assets/index\.(css|js)\z})
      .to_return { |r| { body: File.binread(File.join(__dir__, '../../assets', File.basename(r.uri.path))) } }
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, 'base.fb'), fb.export)
      html = File.join(dir, 'base.html')
      Judges::Print.new(Loog::NULL).run({ 'format' => 'html', 'columns' => 'stamp' }, [File.join(dir, 'base.fb'), html])
      show(html, &)
    end
  end

  def show(html)
    browser =
      begin
        Ferrum::Browser.new(browser_options: { 'no-sandbox' => nil }, process_timeout: 30, timeout: 30)
      rescue Ferrum::BinaryNotFoundError
        skip('Chrome is not installed')
      end
    begin
      browser.network.intercept
      browser.on(:request) do |request|
        if request.url == 'https://yegor256.github.io/judges/assets/index.js'
          request.respond(
            body: File.binread(File.join(__dir__, '../../assets/index.js')),
            responseHeaders: { 'Access-Control-Allow-Origin' => '*', 'Content-Type' => 'text/javascript' }
          )
        elsif %w[Document Script].include?(request.resource_type)
          request.continue
        else
          request.abort
        end
      end
      browser.go_to!("file:///#{html.delete_prefix('/')}")
      yield(browser)
    ensure
      browser.quit
    end
  end
end
