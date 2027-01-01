/*
 * SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
 * SPDX-License-Identifier: MIT
 */

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { runInNewContext } from 'node:vm';

const load = (columns = [1]) => {
  let options;
  const document = {
    querySelectorAll: () => columns.map((cellIndex) => ({ cellIndex })),
    getElementById: () => ({})
  };
  const $ = (selector) => typeof selector === 'function' ?
    selector() : { tablesorter: (settings) => { options = settings; } };
  runInNewContext(readFileSync(new URL('../assets/index.js', import.meta.url), 'utf8'),
    { $, document, setInterval() {} });
  return options;
};

test('integer column sorting preserves adjacent 64-bit values', () => {
  const options = load();
  assert.equal(options.headers[1].sorter, 'text');
  assert.equal(options.headers[0], undefined);
  const compare = options.textSorter[1];
  const smaller = '1735689600000000001';
  const larger = '1735689600000000002';
  assert.equal(compare(smaller, larger, true), -1);
  assert.equal(compare(larger, smaller, false), 1);
  assert.equal(compare('-' + smaller, '-' + larger, true), 1);
  assert.equal(compare(larger, larger, true), 0);
  assert.equal(compare('', larger, true), 1);
  assert.equal(compare('', larger, false), -1);
});

test('numeric sorters keep their column indexes across a text column', () => {
  const { headers, textSorter } = load([1, 3]);
  assert.equal(headers[1].sorter, 'text');
  assert.equal(headers[3].sorter, 'text');
  assert.equal(headers[2], undefined);
  assert.equal(textSorter[2], undefined);
  assert.equal(textSorter[1]('0.75', '0.5', true), 1);
  assert.equal(textSorter[3]('9007199254740993', '9.007199254740992e+15', true), 1);
  assert.equal(textSorter[3]('9007199254740992', '9.007199254740992e+15', true), 0);
});

test('empty fact placeholder sorts as an empty cell', () => {
  const options = load();
  const cell = (name, text) => ({ classList: { contains: (other) => other === name }, textContent: text });
  const empty = options.textExtraction(cell('empty', 'nothing'));
  assert.equal(empty, '');
  assert.equal(options.textExtraction(cell('', '1735689600000000001')), '1735689600000000001');
  assert.equal(options.textSorter[1](empty, '1735689600000000001', true), 1);
  assert.equal(options.textSorter[1](empty, '1735689600000000001', false), -1);
});
