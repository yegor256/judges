/*
 * SPDX-FileCopyrightText: Copyright (c) 2024-2026 Yegor Bugayenko
 * SPDX-License-Identifier: MIT
 */

$.tablesorter.addParser({
  format: (text) => text,
  id: 'iso8601',
  is: (text) => /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?Z$/.test(text),
  type: 'text'
});

$(() => {
  const numberOrder = {};
  const integer = BigInt;
  const numeric = (value) => {
    if (/^-?\d+$/u.test(value)) {
      return integer(value);
    }
    return Number(value);
  };
  const headers = {};
  const compare = (left, right, ascending) => {
    if (left === right) {
      return 0;
    }
    if (left === '' || right === '') {
      if ((left === '') === ascending) {
        return 1;
      }
      return -1;
    }
    const first = numeric(left);
    const second = numeric(right);
    return Number(first > second) - Number(first < second);
  };
  const text = (cell) => {
    if (cell.classList.contains('empty')) {
      return '';
    }
    return cell.textContent;
  };
  for (const header of document.querySelectorAll('#facts th:is([data-value-type="integer"], [data-value-type="numeric"])')) {
    headers[header.cellIndex] = { sorter: 'text' };
    numberOrder[header.cellIndex] = compare;
  }
  $('#facts').tablesorter({ headers, textExtraction: text, textSorter: numberOrder });
});

updateTime = () => {
  const now = new Date();
  const iso = now.toISOString();
  const div = document.getElementById('current-time');
  div.textContent = `Current time: ${iso}`;
}
$(() => {
  updateTime();
  setInterval(updateTime, 1000);
});
