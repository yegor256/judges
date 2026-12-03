/*
 * SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
 * SPDX-License-Identifier: MIT
 */

import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import test from 'node:test';
import { runInNewContext } from 'node:vm';

test('integer column sorting preserves adjacent 64-bit values', () => {
  let options;
  const document = {
    querySelectorAll: () => [{ cellIndex: 1 }],
    getElementById: () => ({})
  };
  const $ = (selector) => typeof selector === 'function' ?
    selector() : { tablesorter: (settings) => { options = settings; } };
  runInNewContext(readFileSync(new URL('../assets/index.js', import.meta.url), 'utf8'),
    { $, document, setInterval() {} });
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
