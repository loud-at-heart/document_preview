// Tests for the bundled page (assets/document_preview.html) in jsdom: search across
// formats, sheet chunking, pdf.js passwords and text search. Run: npm ci && npm test
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { JSDOM, VirtualConsole } from 'jsdom';

const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const asset = (name) => join(root, 'assets', name);
const XLSX = createRequire(import.meta.url)(asset('xlsx.full.min.js'));

/** The page with its own scripts running, plus stubs for what jsdom lacks. */
async function openPage() {
  const virtualConsole = new VirtualConsole();
  virtualConsole.on('error', (...args) => {
    throw new Error(`page error: ${args.map((a) => a?.stack ?? a).join(' ')}`);
  });
  const dom = new JSDOM(readFileSync(asset('document_preview.html'), 'utf8'), {
    url: pathToFileURL(asset('document_preview.html')).href,
    runScripts: 'dangerously',
    resources: 'usable',
    pretendToBeVisual: true, // requestAnimationFrame
    virtualConsole,
    beforeParse(window) {
      window.observed = [];
      window.IntersectionObserver = class {
        constructor(callback) { this.callback = callback; }
        observe(el) { window.observed.push(el); }
        unobserve() {}
      };
      window.ResizeObserver = class { observe() {} };
      // Web APIs every WebView has and jsdom lacks; pdf.js needs them.
      for (const name of ['Response', 'ReadableStream', 'structuredClone', 'TextDecoder']) {
        window[name] ??= globalThis[name];
      }
      window.Element.prototype.scrollIntoView = function () { window.scrolledTo = this; };
    },
  });
  await new Promise((resolve) => dom.window.addEventListener('load', resolve));
  return dom.window;
}

const run = (window, code) => window.eval(code);

// ---- The matcher: same cases as FindMatchesTest.kt and search_test.dart. ----
const cases = [
  ['abc', '', {}, []],
  ['Cat and cat', 'cat', {}, [[0, 3], [8, 11]]],
  ['Cat and cat', 'cat', { caseSensitive: true }, [[8, 11]]],
  ['cats cat concat cat_x', 'cat', { wholeWord: true }, [[5, 8]]],
  ['cat (cat).', 'cat', { wholeWord: true }, [[0, 3], [5, 8]]],
  ['aaaa', 'aa', {}, [[0, 2], [2, 4]]],
  ['1+2=3 (a.b)', '(a.b', {}, [[6, 10]]],
  ['ÉCOLE école', 'école', { caseSensitive: true }, [[6, 11]]],
  ['ÉCOLE école', 'école', {}, [[0, 5], [6, 11]]],
  ['naïve', 'na', { wholeWord: true }, []],
];

test('matcher agrees with the Kotlin, Swift and Dart matchers', async () => {
  const window = await openPage();
  for (const [text, query, { caseSensitive = false, wholeWord = false }, expected] of cases) {
    const found = window.matcher(query, caseSensitive, wholeWord)(text);
    assert.deepEqual(JSON.parse(JSON.stringify(found)), expected, `${query} in ${text}`);
  }
});

// ---- Word / RTF: text in the DOM. ----
async function pageWith(html) {
  const window = await openPage();
  window.document.getElementById('container').innerHTML = html;
  return window;
}

test('finds a match split across Word runs and marks every piece', async () => {
  const window = await pageWith('<p><span>Hel</span><span>lo</span> world</p><p>say hello</p>');
  assert.equal(await run(window, 'searchDocument("hello", false, false)'), 2);
  const marks = window.document.querySelectorAll('mark.dp-hit');
  assert.deepEqual(Array.from(marks, (m) => m.textContent), ['Hel', 'lo', 'hello']);
  assert.equal(await run(window, 'showMatch(0)'), true);
  assert.deepEqual(
    Array.from(window.document.querySelectorAll('.dp-current'), (m) => m.textContent),
    ['Hel', 'lo'],
  );
  assert.equal(window.scrolledTo.textContent, 'Hel');
  await run(window, 'showMatch(1)');
  assert.deepEqual(Array.from(window.document.querySelectorAll('.dp-current'), (m) => m.textContent), ['hello']);
});

test('does not match across paragraphs', async () => {
  const window = await pageWith('<p>foo</p><p>bar</p>');
  assert.equal(await run(window, 'searchDocument("foobar", false, false)'), 0);
  assert.equal(await run(window, 'searchDocument("foo", false, false)'), 1);
});

test('several matches in one text node, case and whole word', async () => {
  const window = await pageWith('<p>Cat cat concat CAT</p>');
  assert.equal(await run(window, 'searchDocument("cat", false, false)'), 4);
  assert.equal(await run(window, 'searchDocument("cat", true, false)'), 2);
  assert.equal(await run(window, 'searchDocument("cat", false, true)'), 3);
  assert.deepEqual(
    Array.from(window.document.querySelectorAll('mark'), (m) => m.textContent),
    ['Cat', 'cat', 'CAT'],
  );
});

test('clearing restores the exact text and structure', async () => {
  const html = '<p><span>Hel</span><span>lo</span> world, hello</p><table><tr><td>hello</td></tr></table>';
  const window = await pageWith(html);
  const before = window.document.getElementById('container').innerHTML;
  await run(window, 'searchDocument("hello", false, false)');
  await run(window, 'searchDocument("o", false, false)'); // re-search clears first
  run(window, 'clearSearch()');
  assert.equal(window.document.getElementById('container').innerHTML, before);
  assert.equal(window.document.querySelectorAll('mark').length, 0);
});

test('ignores style and script text, and empty queries', async () => {
  const window = await pageWith('<style>.hello{}</style><p>text</p>');
  assert.equal(await run(window, 'searchDocument("hello", false, false)'), 0);
  assert.equal(await run(window, 'searchDocument("", false, false)'), 0);
  assert.equal(await run(window, 'showMatch(0)'), false);
});

// ---- Spreadsheets: every row is searched, drawn or not. ----
function workbookBase64(sheets) {
  const book = XLSX.utils.book_new();
  for (const [name, rows] of Object.entries(sheets)) {
    XLSX.utils.book_append_sheet(book, XLSX.utils.aoa_to_sheet(rows), name);
  }
  return Buffer.from(XLSX.write(book, { type: 'buffer', bookType: 'xlsx' })).toString('base64');
}

test('sheet search finds rows far beyond the drawn ones and draws their chunk', async () => {
  const rows = Array.from({ length: 1000 }, (_, r) => [`row ${r}`, r === 5 || r === 450 || r === 999 ? 'needle' : 'hay']);
  const window = await openPage();
  window.b64 = workbookBase64({ Data: rows });
  assert.equal(await run(window, 'renderSheet(b64, 400)'), true);
  assert.equal(window.document.querySelectorAll('.sheet tr').length, 200); // first chunk only
  assert.equal(await run(window, 'searchDocument("needle", false, false)'), 3);
  assert.equal(window.document.querySelectorAll('td mark.dp-hit').length, 1); // only row 5 is drawn

  await run(window, 'showMatch(2)'); // row 999: chunks 200-799 become blanks, 800-999 is drawn
  const mark = window.document.querySelector('td mark.dp-current');
  assert.equal(mark.textContent, 'needle');
  assert.equal(mark.closest('tr').cells[0].textContent, 'row 999');
  assert.equal(window.scrolledTo, mark);
  const blanks = Array.from(window.document.querySelectorAll('.sheet > div')).filter((d) => d.chunk);
  assert.deepEqual(blanks.map((d) => d.chunk.from), [200, 400, 600]);

  await run(window, 'showMatch(1)'); // row 450: its blank becomes a table
  assert.equal(window.document.querySelector('mark.dp-current').closest('tr').cells[0].textContent, 'row 450');
  assert.equal(window.document.querySelectorAll('.dp-current').length, 1);
  run(window, 'clearSearch()');
  assert.equal(window.document.querySelectorAll('mark').length, 0);
  assert.equal(window.document.querySelector('[id="sjs-B451"]').innerHTML, 'needle', 'cell restored');
});

test('sheet search covers every sheet in order and counts repeats in a cell', async () => {
  const window = await openPage();
  window.b64 = workbookBase64({ One: [['a', 'b b']], Two: [['b', 'c']] });
  await run(window, 'renderSheet(b64, 400)');
  assert.equal(await run(window, 'searchDocument("b", false, false)'), 3);
  assert.deepEqual(
    JSON.parse(run(window, 'JSON.stringify(hits.map((h) => [sheetStates.indexOf(h.state), h.r, h.c]))')),
    [[0, 0, 1], [0, 0, 1], [1, 0, 0]],
  );
  // Two matches in one cell: each is its own mark, and the current one stands out.
  await run(window, 'showMatch(1)');
  const cell = window.document.querySelector('[id="sjs-B1"]');
  assert.equal(cell.innerHTML, '<mark class="dp-hit">b</mark> <mark class="dp-hit dp-current">b</mark>');
  await run(window, 'showMatch(2)');
  assert.equal(window.document.querySelector('mark.dp-current').closest('.sheet').querySelector('h3').textContent, 'Two');
  assert.equal(window.document.querySelectorAll('.dp-current').length, 1);
});

test('header row matches are marked like any other cell', async () => {
  const window = await openPage();
  window.b64 = workbookBase64({ S: [['Name', 'Role'], ['Jane', 'Engineer']] });
  await run(window, 'renderSheet(b64, 400)');
  assert.equal(await run(window, 'searchDocument("e", false, false)'), 6);
  assert.deepEqual(
    Array.from(window.document.querySelectorAll('mark.dp-hit'), (m) => m.closest('td').textContent),
    ['Name', 'Role', 'Jane', 'Engineer', 'Engineer', 'Engineer'],
  );
  assert.ok(window.document.querySelector('mark.dp-hit').closest('tr').classList.contains('head'));
});

test('sheet search sees formatted values (dates, numbers)', async () => {
  const window = await openPage();
  window.b64 = workbookBase64({ S: [[1234.5, new Date(Date.UTC(2026, 11, 7))]] });
  await run(window, 'renderSheet(b64, 400)');
  assert.equal(await run(window, 'searchDocument("1234.5", false, false)'), 1);
});

test('a chunk drawn by a search is not drawn again when the end marker fires', async () => {
  const rows = Array.from({ length: 450 }, (_, r) => [r === 449 ? 'last' : r]);
  const window = await openPage();
  window.b64 = workbookBase64({ S: rows });
  await run(window, 'renderSheet(b64, 400)');
  assert.equal(await run(window, 'searchDocument("last", false, false)'), 1);
  await run(window, 'showMatch(0)'); // blank for 200-399, rows 400-449 drawn
  const rowsDrawn = () => window.document.querySelectorAll('.sheet tr').length;
  assert.equal(rowsDrawn(), 250);
  // The end marker comes into view: nothing is left to add.
  run(window, 'moreRows.callback([{ target: sheetStates[0].end, isIntersecting: true }])');
  assert.equal(rowsDrawn(), 250);
  assert.equal(window.document.querySelectorAll('.sheet table').length, 2);
});

// ---- pdf.js: passwords and text search (rendering needs a canvas: device tests). ----
const pdfBase64 = (name) => readFileSync(join(root, 'example', 'assets', name)).toString('base64');

test('pdf.js reports a missing or wrong password, then opens with the right one', async () => {
  const window = await openPage();
  window.b64 = pdfBase64('sample_protected.pdf');
  assert.deepEqual({ ...await run(window, 'pdfOpen(b64, null)') }, { password: 'required' });
  assert.deepEqual({ ...await run(window, 'pdfOpen(b64, "nope")') }, { password: 'incorrect' });
  assert.deepEqual({ ...await run(window, 'pdfOpen(b64, "secret")') }, { pageCount: 1 });
});

test('pdf.js search returns matches with rectangles inside the page', async () => {
  const window = await openPage();
  window.b64 = pdfBase64('sample.pdf');
  await run(window, 'pdfOpen(b64, null)');
  const result = await run(window, 'pdfSearch("Engineer", false, false, 0, 5)');
  assert.equal(result.pageCount, 1);
  assert.ok(result.matches.length >= 1, 'found Engineer');
  for (const { page, rects } of result.matches) {
    assert.equal(page, 0);
    assert.equal(rects.length % 4, 0);
    assert.ok(rects.length > 0);
    for (let i = 0; i < rects.length; i += 4) {
      const [l, t, r, b] = rects.slice(i, i + 4);
      assert.ok(l >= 0 && r <= 1 && l < r, `x ${l}..${r}`);
      assert.ok(t >= 0 && b <= 1 && t < b, `y ${t}..${b}`);
    }
  }
  const exact = await run(window, 'pdfSearch("engineer", true, false, 0, 5)');
  assert.equal(exact.matches.length, 0, 'match case');
});
