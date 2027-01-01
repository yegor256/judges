# frozen_string_literal: true

# SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
# SPDX-License-Identifier: MIT

require 'factbase'
require 'fileutils'
require 'json'
require 'loog'
require 'net/http'
require 'nokogiri'
require 'online'
require 'open3'
require 'os'
require 'qbash'
require 'securerandom'
require 'w3c_validators'
require 'webmock/minitest'
require 'yaml'
require_relative '../../lib/judges'
require_relative '../../lib/judges/commands/print'
require_relative '../test__helper'

# Test.
# Author:: Yegor Bugayenko (yegor256@gmail.com)
# Copyright:: Copyright (c) 2024-2026 Yegor Bugayenko
# License:: MIT
class TestPrint < Minitest::Test
  def test_reprints_input_changed_during_import
    Dir.mktmpdir do |dir|
      source = File.join(dir, 'source.fb')
      output = File.join(dir, 'facts.json')
      fb = Factbase.new
      fb.insert.what = 'first'
      File.binwrite(source, fb.export)
      fb.insert.what = 'second'
      read = File.method(:binread)
      replace = ->(path) { read.call(path).tap { File.binwrite(source, fb.export) if path == source } }
      command = Judges::Print.new(Loog::NULL)
      File.stub(:binread, replace) { command.run({ 'format' => 'json' }, [source, output]) }
      command.run({ 'format' => 'json' }, [source, output])
      assert_equal(2, JSON.parse(File.binread(output)).size, 'the output is cached under an unread input revision')
    end
  end

  def test_simple_print
    Dir.mktmpdir do |d|
      f = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert
      File.binwrite(f, fb.export)
      Judges::Print.new(Loog::NULL).run({ 'format' => 'yaml', 'auto' => true }, [f])
      y = File.join(d, 'base.yaml')
      assert_path_exists(y)
      assert_equal(1, YAML.load_file(y).size)
    end
  end

  def test_refuses_cache_sidecar_linked_to_output
    skip('Creating symbolic links requires extra privileges on Windows') if OS.windows?
    Dir.mktmpdir do |dir|
      source = File.join(dir, 'source.fb')
      File.binwrite(source, Factbase.new.export)
      command = Judges::Print.new(Loog::NULL)
      output = File.join(dir, 'report.json')
      sidecar = "#{output}.judges-options"
      File.symlink(output, sidecar)
      assert_raises(ArgumentError) { command.run({ 'format' => 'json' }, [source, output]) }
      refute_path_exists(output)
      File.unlink(sidecar)
      File.write(output, 'untouched')
      File.link(output, sidecar)
      assert_raises(ArgumentError) { command.run({ 'format' => 'json', 'force' => true }, [source, output]) }
      assert_equal('untouched', File.read(output))
    end
  end

  def test_rejects_input_as_cache_sidecar
    Dir.mktmpdir do |dir|
      output = File.join(dir, 'report.json')
      source = "#{output}.judges-options"
      fb = Factbase.new
      fb.insert.what = 'kept'
      original = fb.export
      File.binwrite(source, original)
      [false, true].each do |force|
        assert_includes(
          assert_raises(ArgumentError) do
            Judges::Print.new(Loog::NULL).run({ 'format' => 'json', 'force' => force }, [source, output])
          end.message,
          'cache sidecar'
        )
        assert_equal(original, File.binread(source))
        refute_path_exists(output)
      end
    end
  end

  def test_rejects_input_as_output
    Dir.mktmpdir do |dir|
      source = File.join(dir, 'data.fb')
      fb = Factbase.new
      fb.insert.what = 'kept'
      original = fb.export
      File.binwrite(source, original)
      [false, true].each do |force|
        assert_includes(
          assert_raises(ArgumentError) do
            Judges::Print.new(Loog::NULL).run({ 'format' => 'json', 'force' => force }, [source, source])
          end.message,
          'input factbase'
        )
        assert_equal(original, File.binread(source))
      end
    end
  end

  def test_rejects_cache_sidecar_linked_to_input
    skip('Creating symbolic links requires extra privileges on Windows') if OS.windows?
    Dir.mktmpdir do |dir|
      source = File.join(dir, 'source.fb')
      fb = Factbase.new
      fb.insert.what = 'kept'
      original = fb.export
      File.binwrite(source, original)
      %i[link symlink].each do |link|
        output = File.join(dir, "#{link}.json")
        File.public_send(link, source, "#{output}.judges-options")
        assert_raises(ArgumentError) do
          Judges::Print.new(Loog::NULL).run({ 'format' => 'json' }, [source, output])
        end
        assert_equal(original, File.binread(source))
        refute_path_exists(output)
      end
    end
  end

  def test_marks_integer_columns
    fb = Factbase.new
    big = (2**60) + 1
    fb.insert.then do |f|
      f.stamp = big
      f.mixed = 1
      f.tags = 2
      f.tags = 3
    end
    fb.insert.mixed = 'pending'
    Dir.mktmpdir do |dir|
      src = File.join(dir, 'numbers.fb')
      out = File.join(dir, 'numbers.html')
      File.binwrite(src, fb.export)
      Judges::Print.new(Loog::NULL).run(
        { 'format' => 'html', 'columns' => 'stamp,mixed,tags', 'offline' => true }, [src, out]
      )
      html = Nokogiri::HTML(File.read(out))
      assert_equal(['stamp'], html.css('th[data-value-type="integer"]').map(&:text))
      assert_equal(big.to_s, html.at_css('td:first-child span.I').text)
    end
  end

  def test_print_to_html
    html = report
    doc = File.read(html)
    xml =
      begin
        Nokogiri::XML.parse(doc) do |c|
          c.norecover
          c.strict
        end
      rescue StandardError => e
        raise(StandardError, "#{doc}\n\n#{e}")
      end
    assert_empty(xml.errors, xml)
    refute_empty(xml.xpath('/html'), xml)
    skip('No tidy') unless qbash('tidy -v', accept: nil, both: true, raw: OS.windows?)[1].zero?
    qbash("tidy -e #{html}", accept: [0, 1], raw: OS.windows?)
  end

  def test_online_html_validation
    html = report
    WebMock.enable_net_connect!
    skip('We are offline') unless online?
    begin
      v = W3CValidators::NuValidator.new.validate_file(html)
      assert_empty(v.errors, "#{File.read(html)}\n\n#{v.errors.join('; ')}")
    rescue Net::HTTPRetriableError => e
      raise unless e.response.is_a?(Net::HTTPTemporaryRedirect)
      skip('The W3C validator still redirects after a retry')
    rescue W3CValidators::ValidatorUnavailable, OpenSSL::SSL::SSLError
      skip('Cloud validator is too busy')
    end
  end

  def test_html_declares_english_language
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.what = 'test'
      File.binwrite(factbase, fb.export)
      html = File.join(d, 'base.html')
      Judges::Print.new(Loog::NULL).run({ 'format' => 'html', 'offline' => true }, [factbase, html])
      doc = Nokogiri::HTML(File.read(html))
      assert_equal('en', doc.at_css('html')['lang'])
      assert_equal(1, doc.xpath('//*[@lang]').size)
    end
  end

  def test_xml_report_declares_english_language
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.what = 'test'
      File.binwrite(factbase, fb.export)
      html = File.join(d, 'base.html')
      Judges::Print.new(Loog::NULL).run(
        { 'format' => 'html', 'offline' => true, 'title' => 'English only' }, [factbase, html]
      )
      refute_includes(File.read(html), 'xml:lang')
      assert_match(/<html lang="en">/, File.read(html))
    end
  end

  def test_empty_columns_render_default_ones
    WebMock.disable_net_connect!
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.css').to_return(body: 'nothing')
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.js').to_return(body: 'nothing')
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.then do |f|
        f.what = 'a'
        f.who = 42
      end
      File.binwrite(factbase, fb.export)
      html = File.join(d, 'x.html')
      Judges::Print.new(Loog::NULL).run({ 'format' => 'html', 'columns' => '' }, [factbase, html])
      assert_equal(%w[when what], Nokogiri::HTML(File.read(html)).css('table#facts th.sorter').map(&:text))
    end
  end

  def test_html_table_has_colgroup
    WebMock.disable_net_connect!
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.css').to_return(body: 'nothing')
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.js').to_return(body: 'nothing')
    fb = Factbase.new
    f = fb.insert
    f.what = 'test issue'
    f.when = Time.now
    f.ticket = 42
    html = File.join(__dir__, '../../temp/colgroup_test.html')
    FileUtils.rm_f(html)
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      File.binwrite(factbase, fb.export)
      Judges::Print.new(Loog::NULL).run({ 'format' => 'html', 'columns' => 'what,when,ticket' }, [factbase, html])
    end
    table = Nokogiri::HTML(File.read(html)).at_css('table#facts')
    refute_nil(table, 'Table with id="facts" should exist')
    colgroup = table.at_css('colgroup')
    refute_nil(colgroup, 'Table should have a colgroup element')
    cols = colgroup.css('col')
    assert_equal(4, cols.size, 'Should have 4 col elements (3 for columns + 1 for extra)')
    assert_equal('w50', cols.last['class'], 'Last col should have class="w50"')
    headers = table.css('thead th')
    assert_equal(['what', 'when', 'ticket', 'Other properties'], headers.map(&:text))
    assert_equal('col', headers.last['scope'])
  end

  def test_footer_reports_facts_not_bytes
    WebMock.disable_net_connect!
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.css').to_return(body: 'nothing')
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.js').to_return(body: 'nothing')
    fb = Factbase.new
    fb.insert.note = 'kept'
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      html = File.join(d, 'base.html')
      File.binwrite(factbase, fb.export)
      Judges::Print.new(Loog::NULL).run({ 'format' => 'html', 'columns' => 'note' }, [factbase, html])
      footer = Nokogiri::HTML(File.read(html)).at_css('footer').text
      refute_includes(footer, 'bytes')
      assert_match(/Factbase: 1 fact, version/, footer)
    end
  end

  def test_footer_counts_every_fact
    WebMock.disable_net_connect!
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.css').to_return(body: 'nothing')
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.js').to_return(body: 'nothing')
    fb = Factbase.new
    fb.insert.note = 'one' * 500
    fb.insert.note = 'two' * 500
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      html = File.join(d, 'base.html')
      File.binwrite(factbase, fb.export)
      Judges::Print.new(Loog::NULL).run({ 'format' => 'html', 'columns' => 'note' }, [factbase, html])
      footer = Nokogiri::HTML(File.read(html)).at_css('footer').text
      assert_match(/Factbase: 2 facts, version/, footer)
      refute_includes(footer, (File.size(factbase) - 1).to_s)
    end
  end

  def test_adds_no_space_for_skipped_properties
    fb = Factbase.new
    f = fb.insert
    f.what = 'x'
    f.when = Time.now
    f.who = 'me'
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      html = File.join(d, 'base.html')
      File.binwrite(factbase, fb.export)
      Judges::Print.new(Loog::NULL).run(
        { 'format' => 'html', 'offline' => true, 'columns' => 'when,what' }, [factbase, html]
      )
      td = Nokogiri::HTML(File.read(html)).css('table#facts tbody tr td').last
      assert_equal(' who:me', td.text, td.to_html)
    end
  end

  def test_renders_empty_cell_for_absent_property
    fb = Factbase.new
    fb.insert.when = Time.now
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      html = File.join(d, 'base.html')
      File.binwrite(factbase, fb.export)
      Judges::Print.new(Loog::NULL).run(
        { 'format' => 'html', 'offline' => true, 'columns' => 'when,what' }, [factbase, html]
      )
      td = Nokogiri::HTML(File.read(html)).css('table#facts tbody tr td')[1]
      assert_empty(td.children, td.to_html)
    end
  end

  def test_spans_empty_row_over_every_header
    fb = Factbase.new
    fb.insert
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      html = File.join(d, 'base.html')
      File.binwrite(factbase, fb.export)
      Judges::Print.new(Loog::NULL).run(
        { 'format' => 'html', 'offline' => true, 'columns' => 'when,what,' }, [factbase, html]
      )
      doc = Nokogiri::HTML(File.read(html))
      assert_equal(
        doc.css('table#facts thead th').size.to_s,
        doc.at_css('table#facts td.empty')['colspan'],
        doc.to_html
      )
    end
  end

  def test_highlights_a_column
    fb = Factbase.new
    fb.insert.what = 'boom'
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      html = File.join(d, 'base.html')
      File.binwrite(factbase, fb.export)
      Judges::Print.new(Loog::NULL).run(
        { 'format' => 'html', 'offline' => true, 'columns' => 'what', 'highlighted' => 'what' }, [factbase, html]
      )
      doc = Nokogiri::HTML(File.read(html))
      refute_nil(doc.at_css('table#facts tbody .highlighted'), doc.to_html)
    end
  end

  def test_lists_hidden_values_in_tooltip
    fb = Factbase.new
    f = fb.insert
    f.what = 'x'
    f._job = 'aa'
    f._job = 'bb'
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      html = File.join(d, 'base.html')
      File.binwrite(factbase, fb.export)
      Judges::Print.new(Loog::NULL).run(
        { 'format' => 'html', 'offline' => true, 'columns' => 'what', 'hidden' => '_job' }, [factbase, html]
      )
      span = Nokogiri::HTML(File.read(html)).at_css('table#facts span.hidden')
      assert_equal('[aa, bb]', span['title'], span.to_html)
    end
  end

  def test_refuses_an_unknown_format
    Dir.mktmpdir do |d|
      f = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.foo = 42
      File.binwrite(f, fb.export)
      o = File.join(d, 'out/deep/a.csv')
      e =
        assert_raises(ArgumentError) do
          Judges::Print.new(Loog::NULL).run({ 'format' => 'csv' }, [f, o])
        end
      assert_includes(e.message, "Unknown format 'csv'", e.message)
      refute_path_exists(File.dirname(o))
    end
  end

  def test_rejects_extra_positional_arguments
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      File.binwrite(factbase, Factbase.new.export)
      output = File.join(d, 'result.json')
      assert_includes(
        assert_raises(ArgumentError) do
          Judges::Print.new(Loog::NULL).run(
            { 'format' => 'json' }, [factbase, output, File.join(d, 'unexpected.txt')]
          )
        end.message,
        'At most two arguments accepted'
      )
      refute_path_exists(output)
    end
  end

  def test_print_all_formats
    WebMock.disable_net_connect!
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.css').to_return(body: 'nothing')
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.js').to_return(body: 'nothing')
    %w[yaml html xml json].each do |fmt|
      Dir.mktmpdir do |d|
        f = File.join(d, 'base.fb')
        fb = Factbase.new
        fb.insert
        File.binwrite(f, fb.export)
        Judges::Print.new(Loog::NULL).run({ 'format' => fmt, 'auto' => true }, [f])
        assert_path_exists(File.join(d, "base.#{fmt}"))
      end
    end
  end

  def test_print_twice
    Dir.mktmpdir do |d|
      f = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert
      File.binwrite(f, fb.export)
      Judges::Print.new(Loog::NULL).run({ 'format' => 'yaml', 'auto' => true }, [f])
      y = File.join(d, 'base.yaml')
      assert_path_exists(y)
      Judges::Print.new(Loog::NULL).run({ 'format' => 'yaml', 'auto' => true }, [f])
      assert_equal(File.mtime(y), File.mtime(y))
    end
  end

  def test_reprints_for_factbase_version
    Dir.mktmpdir do |dir|
      input = File.join(dir, 'base.fb')
      File.binwrite(input, Factbase.new.export)
      _, err, status = Open3.capture3(RbConfig.ruby, '-I', File.expand_path('../../lib', __dir__), '-e', <<~RUBY, input)
        class Factbase
          VERSION = '0.0.1'
        end
        require 'loog'
        require 'judges/commands/print'
        %w[xml html].each do |format|
          opts = { 'format' => format, 'offline' => true }
          Judges::Print.new(Loog::NULL).run(opts, [ARGV.first, ARGV.first + '.' + format])
        end
      RUBY
      assert_predicate(status, :success?, err)
      %w[xml html].each do |format|
        path = "#{input}.#{format}"
        assert_includes(File.read(path), '0.0.1')
        Judges::Print.new(Loog::NULL).run({ 'format' => format, 'offline' => true }, [input, path])
        assert_includes(File.read(path), Factbase::VERSION)
        refute_includes(File.read(path), '0.0.1')
      end
    end
  end

  def test_reprints_when_output_options_change
    Dir.mktmpdir do |d|
      f = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.what = 'alpha'
      fb.insert.what = 'beta'
      File.binwrite(f, fb.export)
      output = File.join(d, 'result')
      printer = Judges::Print.new(Loog::NULL)
      printer.run({ 'format' => 'yaml', 'query' => '(eq what "alpha")' }, [f, output])
      assert_equal(1, YAML.load_file(output).size)
      printer.run({ 'format' => 'json', 'query' => '(always)' }, [f, output])
      assert_equal(2, JSON.parse(File.read(output)).size)
    end
  end

  def test_reprints_without_a_cache_sidecar
    Dir.mktmpdir do |dir|
      source = File.join(dir, 'base.fb')
      output = File.join(dir, 'report.json')
      fb = Factbase.new
      fb.insert.what = 'alpha'
      fb.insert.what = 'beta'
      File.binwrite(source, fb.export)
      printer = Judges::Print.new(Loog::NULL)
      printer.run({ 'format' => 'json', 'query' => '(eq what "alpha")' }, [source, output])
      sidecar = "#{output}.judges-options"
      File.unlink(sidecar)
      newer = File.mtime(source) + 60
      File.utime(newer, newer, output)
      printer.run({ 'format' => 'json' }, [source, output])
      assert_equal(2, JSON.parse(File.read(output)).size)
      assert_path_exists(sidecar)
    end
  end

  def test_reprints_when_factbase_changes
    Dir.mktmpdir do |d|
      first = File.join(d, 'first.fb')
      second = File.join(d, 'second.fb')
      output = File.join(d, 'report.json')
      fb = Factbase.new
      fb.insert.what = 'first'
      other = Factbase.new
      other.insert.what = 'second'
      File.binwrite(first, fb.export)
      File.binwrite(second, other.export)
      printer = Judges::Print.new(Loog::NULL)
      printer.run({ 'format' => 'json' }, [first, output])
      future = Time.now + 5
      File.utime(future, future, output)
      printer.run({ 'format' => 'json' }, [second, output])
      assert_includes(File.read(output), 'second')
      refute_includes(File.read(output), 'first')
    end
  end

  def test_no_integrity_when_the_asset_fails
    WebMock.disable_net_connect!
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.css').to_return(status: 500)
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.js').to_return(status: 500)
    fb = Factbase.new
    fb.insert.what = 'test'
    loog = Loog::Buffer.new
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      html = File.join(d, 'base.html')
      File.binwrite(factbase, fb.export)
      Judges::Print.new(loog).run({ 'format' => 'html' }, [factbase, html])
      doc = Nokogiri::HTML(File.read(html))
      link = doc.at_css('link[href="https://yegor256.github.io/judges/assets/index.css"]')
      refute_nil(link)
      assert_nil(link['integrity'])
      script = doc.at_css('script[src="https://yegor256.github.io/judges/assets/index.js"]')
      refute_nil(script)
      assert_nil(script['integrity'])
    end
    assert_includes(loog.to_s, 'without integrity check')
  end

  def test_identifies_the_failed_asset
    WebMock.disable_net_connect!
    base = 'https://yegor256.github.io/judges/assets'
    assets = { 'index.css' => "link[href='#{base}/index.css']", 'index.js' => "script[src='#{base}/index.js']" }
    fb = Factbase.new
    fb.insert.what = 'example'
    assets.keys.permutation.each do |failed, healthy|
      stub_request(:get, "#{base}/#{failed}").to_return(status: 500)
      stub_request(:get, "#{base}/#{healthy}").to_return(status: 200, body: '/* available */')
      loog = Loog::Buffer.new
      Dir.mktmpdir do |dir|
        input = File.join(dir, 'example.fb')
        output = File.join(dir, 'example.html')
        File.binwrite(input, fb.export)
        Judges::Print.new(loog).run({ 'format' => 'html' }, [input, output])
        doc = Nokogiri::HTML(File.read(output))
        assert_nil(doc.at_css(assets.fetch(failed))['integrity'])
        assert_equal(
          "sha256-#{Base64.strict_encode64(Digest::SHA256.digest('/* available */'))}",
          doc.at_css(assets.fetch(healthy))['integrity']
        )
      end
      assert_includes(loog.to_s, "Failed to fetch #{failed.inspect}")
      refute_includes(loog.to_s, "Failed to fetch #{healthy.inspect}")
    end
  end

  def test_reuses_data_exports_for_html_options
    Dir.mktmpdir do |dir|
      input = File.join(dir, 'facts.fb')
      fb = Factbase.new
      fb.insert.what = 'release'
      File.binwrite(input, fb.export)
      %w[json xml yaml].each do |format|
        output = File.join(dir, "report.#{format}")
        loog = Loog::Buffer.new
        printer = Judges::Print.new(loog)
        printer.run({ 'format' => format }, [input, output])
        printer.run(
          { 'format' => format, 'title' => 'Next report', 'columns' => 'what', 'offline' => true }, [input, output]
        )
        assert_includes(loog.to_s, 'No need to print', format)
      end
    end
  end

  def test_reprints_when_an_html_option_changes
    WebMock.disable_net_connect!
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.css').to_return(body: 'nothing')
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.js').to_return(body: 'nothing')
    {
      'columns' => %w[what who], 'title' => %w[first second], 'hidden' => %w[_id who],
      'highlighted' => %w[stale who], 'offline' => [false, true]
    }.each do |option, values|
      Dir.mktmpdir do |d|
        factbase = File.join(d, 'base.fb')
        fb = Factbase.new
        fb.insert.then do |f|
          f.what = 'push'
          f.who = 'alice'
        end
        File.binwrite(factbase, fb.export)
        html = File.join(d, 'base.html')
        values.each do |v|
          loog = Loog::Buffer.new
          Judges::Print.new(loog).run({ 'format' => 'html', option => v }, [factbase, html])
          assert_includes(loog.to_s, 'Factbase printed', "not printed again with --#{option}=#{v}")
        end
      end
    end
  end

  def test_retries_the_asset_after_a_failure
    WebMock.disable_net_connect!
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.css')
      .to_return({ status: 500 }, { status: 200, body: 'body { color: red; }' })
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.js')
      .to_return({ status: 500 }, { status: 200, body: 'console.log(1);' })
    fb = Factbase.new
    fb.insert.what = 'test'
    loog = Loog::Buffer.new
    Dir.mktmpdir do |d|
      factbase = File.join(d, 'base.fb')
      html = File.join(d, 'base.html')
      File.binwrite(factbase, fb.export)
      Judges::Print.new(loog).run({ 'format' => 'html' }, [factbase, html])
      doc = Nokogiri::HTML(File.read(html))
      assert_equal(
        "sha256-#{Base64.strict_encode64(Digest::SHA256.digest('body { color: red; }'))}",
        doc.at_css('link[href="https://yegor256.github.io/judges/assets/index.css"]')['integrity']
      )
      assert_equal(
        "sha256-#{Base64.strict_encode64(Digest::SHA256.digest('console.log(1);'))}",
        doc.at_css('script[src="https://yegor256.github.io/judges/assets/index.js"]')['integrity']
      )
    end
    refute_includes(loog.to_s, 'without integrity check')
  end

  def test_rejects_directory_as_output
    Dir.mktmpdir do |d|
      source = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.what = 'kept'
      File.binwrite(source, fb.export)
      dir = File.join(d, 'existing')
      FileUtils.mkdir_p(dir)
      assert_includes(
        assert_raises(ArgumentError) do
          Judges::Print.new(Loog::NULL).run({ 'format' => 'yaml' }, [source, dir])
        end.message,
        'directory'
      )
    end
  end

  def test_rejects_directory_as_cache_sidecar
    Dir.mktmpdir do |d|
      source = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.what = 'kept'
      File.binwrite(source, fb.export)
      output = File.join(d, 'report.yaml')
      sidecar = "#{output}.judges-options"
      FileUtils.mkdir_p(sidecar)
      marker = File.join(sidecar, 'keep.txt')
      File.write(marker, 'untouched')
      [false, true].each do |force|
        err =
          assert_raises(ArgumentError) do
            Judges::Print.new(Loog::NULL).run({ 'format' => 'yaml', 'force' => force }, [source, output])
          end
        assert_includes(err.message, 'cache sidecar')
        assert_includes(err.message, 'directory')
        refute_path_exists(output)
        assert_path_exists(marker)
      end
    end
  end

  def test_rejects_directory_sidecar_before_importing
    Dir.mktmpdir do |d|
      output = File.join(d, 'report.yaml')
      FileUtils.mkdir_p("#{output}.judges-options")
      assert_raises(ArgumentError) do
        Judges::Print.new(Loog::NULL).run({ 'format' => 'yaml' }, [File.join(d, 'missing.fb'), output])
      end
      refute_path_exists(output)
    end
  end

  def test_rejects_linked_sidecar_directory
    skip('Creating symbolic links requires extra privileges on Windows') if OS.windows?
    Dir.mktmpdir do |d|
      source = File.join(d, 'base.fb')
      fb = Factbase.new
      fb.insert.what = 'kept'
      File.binwrite(source, fb.export)
      output = File.join(d, 'report.yaml')
      dir = File.join(d, 'sidecar_dir')
      FileUtils.mkdir_p(dir)
      File.symlink(dir, "#{output}.judges-options")
      assert_raises(ArgumentError) do
        Judges::Print.new(Loog::NULL).run({ 'format' => 'yaml' }, [source, output])
      end
      refute_path_exists(output)
    end
  end

  private

  def report
    WebMock.disable_net_connect!
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.css').to_return(body: 'nothing')
    stub_request(:get, 'https://yegor256.github.io/judges/assets/index.js').to_return(body: 'nothing')
    fb = Factbase.new
    fb.insert
    10.times do
      f = fb.insert
      f._id = 44
      f.what = SecureRandom.hex(10)
      f.when = Time.now
      f.details = 'hey, друг'
      f.ticket = 42
      f.ticket = 55
      f.stale = 'branch'
      f.tombstone = Time.new(2020, 4, 1, 0, 0, 0, '+03:00')
      f.pi = 3.1416
      f.long_property = 'test_' * 100
    end
    html = File.join(__dir__, '../../temp/base.html')
    FileUtils.rm_f(html)
    Dir.mktmpdir do |d|
      f = File.join(d, 'base.fb')
      File.binwrite(f, fb.export)
      Judges::Print.new(Loog::NULL).run({ 'format' => 'html', 'columns' => 'what,when,ticket' }, [f, html])
    end
    html
  end
end
