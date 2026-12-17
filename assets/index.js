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
  const integerOrder = {};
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
    const integer = BigInt;
    return Math.sign(Number(integer(left) - integer(right)));
  };
  const text = (cell) => {
    if (cell.classList.contains('empty')) {
      return '';
    }
    return cell.textContent;
  };
  for (const header of document.querySelectorAll('#facts th[data-value-type="integer"]')) {
    headers[header.cellIndex] = { sorter: 'text' };
    integerOrder[header.cellIndex] = compare;
  }
  $('#facts').tablesorter({ headers, textExtraction: text, textSorter: integerOrder });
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
