# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'factbase'
require 'ferrum'
require 'loog'
require 'tmpdir'
require 'webmock/minitest'
require_relative '../../lib/judges'
require_relative '../../lib/judges/commands/print'
require_relative '../test__helper'

# Test of the stylesheet of the HTML report, rendered by Chrome.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestIndexCss < Minitest::Test
  SHAPE = <<~JS
    function () {
      const range = document.createRange();
      const box = (start) => {
        range.setStart(this.firstChild, start);
        range.setEnd(this.firstChild, start + 1);
        return range.getBoundingClientRect();
      };
      const cell = this.closest('td');
      const edge = cell.getBoundingClientRect().left + cell.clientLeft + parseFloat(getComputedStyle(cell).paddingLeft);
      const first = box(0);
      const second = box(this.textContent.indexOf('second'));
      return { below: second.top >= first.bottom, indent: (second.left - edge) / first.width };
    }
  JS

  def test_keeps_line_breaks_and_indentation
    text = "first\n    second"
    fb = Factbase.new
    fb.insert.then do |f|
      f.what = text
      f.why = text
    end
    browse(fb) do |browser|
      %w[first last].each do |cell|
        span = browser.at_css("#facts td:#{cell}-child .S")
        assert_equal(text, span.inner_text, "the #{cell} cell joins the lines")
        shape = span.evaluate(SHAPE)
        assert(shape['below'], "the #{cell} cell renders both lines on one row")
        assert_in_delta(4, shape['indent'], 0.1, "the #{cell} cell loses the indentation")
      end
    end
  end

  def test_wraps_long_strings
    text = 'long value ' * 100
    fb = Factbase.new
    fb.insert.then do |f|
      f.what = text
      f.why = text
    end
    browse(fb) do |browser|
      %w[first last].each do |cell|
        span = browser.at_css("#facts td:#{cell}-child .S")
        assert_operator(
          span.evaluate('new Set(Array.from(this.getClientRects(), (r) => r.top)).size'), :>, 1,
          "the #{cell} cell renders the long value on one row"
        )
        assert(
          span.evaluate("this.closest('td').getBoundingClientRect().right <= window.innerWidth"),
          "the #{cell} cell is wider than the window"
        )
      end
    end
  end

  private

  def browse(fb, &)
    WebMock.disable_net_connect!(allow_localhost: true)
    stub_request(:get, %r{\Ahttps://yegor256\.github\.io/judges/assets/index\.(css|js)\z})
      .to_return { |r| { body: File.binread(File.join(__dir__, '../../assets', File.basename(r.uri.path))) } }
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, 'base.fb'), fb.export)
      html = File.join(dir, 'base.html')
      Judges::Print.new(Loog::NULL).run({ 'format' => 'html', 'columns' => 'what' }, [File.join(dir, 'base.fb'), html])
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
        if request.url == 'https://yegor256.github.io/judges/assets/index.css'
          request.respond(
            body: File.binread(File.join(__dir__, '../../assets/index.css')),
            responseHeaders: { 'Access-Control-Allow-Origin' => '*', 'Content-Type' => 'text/css' }
          )
        elsif request.url.start_with?('http')
          request.abort
        else
          request.continue
        end
      end
      browser.go_to("file:///#{html.delete_prefix('/')}")
      yield(browser)
    ensure
      browser.quit
    end
  end
end
