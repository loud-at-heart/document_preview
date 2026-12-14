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

test('a merged cell crossing a chunk boundary is drawn whole', async () => {
  const rows = Array.from({ length: 450 }, (_, r) => [r === 300 ? 'mid' : `a${r}`, r === 449 ? 'last' : `b${r}`]);
  const sheet = XLSX.utils.aoa_to_sheet(rows);
  sheet['!merges'] = [
    { s: { r: 194, c: 0 }, e: { r: 204, c: 0 } }, // crosses the first chunk's end (199)
    { s: { r: 390, c: 1 }, e: { r: 410, c: 1 } }, // crosses the next one's (404)
  ];
  const book = XLSX.utils.book_new();
  XLSX.utils.book_append_sheet(book, sheet, 'S');
  const window = await openPage();
  window.b64 = Buffer.from(XLSX.write(book, { type: 'buffer', bookType: 'xlsx' })).toString('base64');
  await run(window, 'renderSheet(b64, 400)');
  await run(window, 'sheetsReady');
  const first = window.document.querySelector('.sheet table');
  assert.deepEqual({ ...first.chunk, state: undefined }, { from: 0, to: 204, state: undefined });
  assert.equal(first.rows.length, 205);
  assert.equal(first.querySelector('[id="sjs-A195"]').rowSpan, 11, 'merge drawn whole');

  // Reaching row 449 lays a blank over the next chunk, which runs to the second merge's end.
  assert.equal(await run(window, 'searchDocument("last", false, false)'), 1);
  await run(window, 'showMatch(0)');
  const blank = Array.from(window.document.querySelectorAll('.sheet > div')).find((d) => d.chunk);
  assert.deepEqual([blank.chunk.from, blank.chunk.to], [205, 410]);
  const tables = window.document.querySelectorAll('.sheet table');
  assert.deepEqual([tables[1].chunk.from, tables[1].chunk.to], [411, 449]);

  // Row 300 draws that chunk, with the merge whole.
  assert.equal(await run(window, 'searchDocument("mid", false, false)'), 1);
  await run(window, 'showMatch(0)');
  const middle = window.document.querySelector('mark.dp-current').closest('table');
  assert.equal(middle.rows.length, 206);
  assert.equal(middle.querySelector('[id="sjs-B391"]').rowSpan, 21);
});

// ---- Spreadsheet styles (.xlsx): SheetJS CE writes no styles, so the fixture's
// styles.xml and sheet XML are written here, into a zip SheetJS made. ----
const STYLES = `<?xml version="1.0" encoding="UTF-8"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
<numFmts count="1"><numFmt numFmtId="164" formatCode="#,##0;[Red]\\(#,##0\\)"/></numFmts>
<fonts count="3"><font><sz val="11"/><name val="Calibri"/></font>
<font><b/><i/><u/><sz val="22"/><color rgb="FFFF0000"/></font>
<font><b val="0"/><sz val="11"/><color theme="4" tint="0.5"/></font></fonts>
<fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill>
<fill><patternFill patternType="solid"><fgColor rgb="FFFFFF00"/></patternFill></fill></fills>
<borders count="2"><border><left/><right/><top/><bottom/></border>
<border><left style="thin"><color rgb="FF0000FF"/></left><right/><top style="dashed"/><bottom style="medium"><color indexed="10"/></bottom></border></borders>
<cellXfs count="8"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/>
<xf numFmtId="0" fontId="1" fillId="0" borderId="0"/>
<xf numFmtId="0" fontId="2" fillId="2" borderId="1"/>
<xf numFmtId="0" fontId="0" fillId="0" borderId="0"><alignment horizontal="center" vertical="center" wrapText="1"/></xf>
<xf numFmtId="4" fontId="0" fillId="0" borderId="0"/>
<xf numFmtId="10" fontId="0" fillId="0" borderId="0"/>
<xf numFmtId="14" fontId="0" fillId="0" borderId="0"/>
<xf numFmtId="164" fontId="0" fillId="0" borderId="0"/></cellXfs></styleSheet>`;

/** An .xlsx with one sheet, S: rows of [value, style index] cells, plus <cols> and ht. */
function styledWorkbookBase64(rows, { cols = '', heights = {} } = {}) {
  const book = XLSX.utils.book_new();
  XLSX.utils.book_append_sheet(book, XLSX.utils.aoa_to_sheet([[1]]), 'S');
  const zip = XLSX.CFB.read(XLSX.write(book, { type: 'buffer', bookType: 'xlsx' }), { type: 'buffer' });
  const cell = (r, c, [value, s]) => {
    const ref = XLSX.utils.encode_cell({ r, c });
    const style = s ? ` s="${s}"` : '';
    if (value === null) return `<c r="${ref}"${style}/>`;
    if (typeof value === 'number') return `<c r="${ref}"${style}><v>${value}</v></c>`;
    return `<c r="${ref}"${style} t="inlineStr"><is><t>${value}</t></is></c>`;
  };
  const data = rows.map((row, r) => {
    const ht = heights[r] ? ` ht="${heights[r]}" customHeight="1"` : '';
    return `<row r="${r + 1}"${ht}>${row.map((v, c) => cell(r, c, v)).join('')}</row>`;
  }).join('');
  const ref = XLSX.utils.encode_range({ s: { r: 0, c: 0 }, e: { r: rows.length - 1, c: Math.max(...rows.map((r) => r.length)) - 1 } });
  XLSX.CFB.find(zip, '/xl/worksheets/sheet1.xml').content = Buffer.from(
    '<?xml version="1.0" encoding="UTF-8"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">' +
    `<dimension ref="${ref}"/>${cols && `<cols>${cols}</cols>`}<sheetData>${data}</sheetData></worksheet>`);
  XLSX.CFB.find(zip, '/xl/styles.xml').content = Buffer.from(STYLES);
  return Buffer.from(XLSX.CFB.write(zip, { fileType: 'zip', type: 'buffer' })).toString('base64');
}

/** The declarations of the page's rule for selector. */
function cssRule(window, selector) {
  for (const sheet of window.document.styleSheets) {
    for (const rule of sheet.cssRules) if (rule.selectorText === selector) return rule.style;
  }
  assert.fail(`no rule ${selector}`);
}

test('xlsx cell styles: fonts, fills, borders, alignment, number formats, sizes', async () => {
  const window = await openPage();
  window.b64 = styledWorkbookBase64([
    [['Title', 1], ['Boxed', 2], [null, 2]],
    [[1234.5, 4], [0.256, 5], [46363, 6], [-1500, 7], [2500, 7]],
    [['a long text that wraps', 3], [42, 0], ['plain', 0]],
  ], { cols: '<col min="1" max="1" width="30" customWidth="1"/>', heights: { 0: 30 } });
  assert.equal(await run(window, 'renderSheet(b64, 400)'), true);
  const td = (ref) => window.document.querySelector(`[id="sjs-${ref}"]`);

  // Font: bold, italic, underline, 22pt on an 11pt workbook, red.
  assert.equal(td('A1').className, 'x1');
  const title = cssRule(window, '.sheet td.x1');
  assert.equal(title.fontWeight, 'bold');
  assert.equal(title.fontStyle, 'italic');
  assert.equal(title.textDecoration, 'underline');
  assert.equal(title.fontSize, '2em');
  assert.equal(title.color, 'rgb(255, 0, 0)');
  assert.equal(title.verticalAlign, 'bottom', "Excel's default");
  assert.ok(!window.document.querySelector('tr.head'), 'no plain-sheet header look');

  // Fill (on an empty cell too), theme colour with tint, borders by side.
  assert.equal(td('C1').className, 'x2');
  const boxed = cssRule(window, '.sheet td.x2');
  assert.equal(boxed.background, 'rgb(255, 255, 0)');
  assert.equal(boxed.boxShadow, 'none', 'fills hide gridlines');
  assert.equal(boxed.color, 'rgb(167, 192, 222)', 'accent 1 (4F81BD) tinted 50% towards white');
  assert.notEqual(boxed.fontWeight, 'bold', '<b val="0"/>');
  assert.equal(boxed.borderLeft, '1px solid rgb(0, 0, 255)');
  assert.equal(boxed.borderTop, '1px dashed rgb(0, 0, 0)');
  assert.equal(boxed.borderBottom, '2px solid rgb(255, 0, 0)', 'indexed colour 10');
  assert.equal(boxed.borderRight, '');

  // Alignment and wrap.
  const wrapped = cssRule(window, '.sheet td.x3');
  assert.equal(wrapped.textAlign, 'center');
  assert.equal(wrapped.verticalAlign, 'middle');
  assert.equal(wrapped.whiteSpace, 'pre-wrap');

  // Number formats as Excel shows them; numbers right-aligned, red negatives.
  assert.deepEqual(['A2', 'B2', 'C2', 'D2', 'E2'].map((r) => td(r).textContent),
    ['1,234.50', '25.60%', '12/7/26', '(1,500)', '2,500']);
  assert.ok(td('B3').classList.contains('num'));
  assert.ok(!td('C3').classList.contains('num'));
  assert.equal(td('D2').style.color, 'rgb(255, 0, 0)');
  assert.equal(td('E2').style.color, '');

  // Column width and row height from the sheet; text cut only where the next cell has text.
  assert.equal(window.document.querySelector('.sheet col').width, '180'); // 30 digits of 6px
  assert.equal(td('A1').closest('tr').style.height, '40px'); // 30pt
  assert.equal(td('A1').style.overflow, 'hidden');
  assert.equal(td('C3').style.overflow, '');

  // Search sees the displayed text.
  assert.equal(await run(window, 'searchDocument("1,234.50", false, false)'), 1);
  assert.equal(await run(window, 'searchDocument("25.60%", false, false)'), 1);
});

test('xlsx styles reach rows drawn after the full parse and by a search', async () => {
  const rows = Array.from({ length: 450 }, (_, r) => [[r === 449 ? 'last' : `row ${r}`, r % 2 ? 2 : 1]]);
  const window = await openPage();
  window.b64 = styledWorkbookBase64(rows);
  await run(window, 'renderSheet(b64, 400)');
  const td = (ref) => window.document.querySelector(`[id="sjs-${ref}"]`);
  assert.equal(td('A200').className, 'x2');
  await run(window, 'sheetsReady');
  run(window, 'moreRows.callback([{ target: sheetStates[0].end, isIntersecting: true }])');
  assert.equal(td('A201').className, 'x1');
  assert.equal(td('A400').className, 'x2');
  assert.equal(await run(window, 'searchDocument("last", false, false)'), 1);
  await run(window, 'showMatch(0)');
  assert.equal(window.document.querySelector('mark.dp-current').closest('td').className, 'x2'); // row 449
});

test('a workbook with only the default style keeps the plain look', async () => {
  const window = await openPage();
  window.b64 = workbookBase64({ S: [['Name'], [1]] });
  await run(window, 'renderSheet(b64, 400)');
  assert.ok(window.document.querySelector('tr.head'));
  assert.equal(window.document.querySelector('[id="sjs-A2"]').className, '');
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

// A one-page PDF (200 x 400 pt) with `text` drawn by `matrix` (a b c d e f), for search tests.
function pdfWithText(text, matrix) {
  const content = `BT /F1 20 Tf ${matrix} Tm (${text}) Tj ET`;
  const objects = [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 400] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>',
    `<< /Length ${content.length} >>\nstream\n${content}\nendstream`,
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  let pdf = '%PDF-1.4\n';
  const offsets = objects.map((body, i) => {
    const at = pdf.length;
    pdf += `${i + 1} 0 obj\n${body}\nendobj\n`;
    return at;
  });
  const xref = pdf.length;
  pdf += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n`;
  pdf += offsets.map((o) => `${String(o).padStart(10, '0')} 00000 n \n`).join('');
  pdf += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF`;
  return Buffer.from(pdf, 'latin1').toString('base64');
}

test('pdf.js search boxes rotated text: tall for vertical, wide for horizontal', async () => {
  const box = async (matrix) => {
    const window = await openPage();
    window.b64 = pdfWithText('Rotated', matrix);
    await run(window, 'pdfOpen(b64, null)');
    const { matches } = await run(window, 'pdfSearch("Rotated", false, false, 0, 1)');
    assert.equal(matches.length, 1);
    const [l, t, r, b] = matches[0].rects;
    for (const v of [l, t, r, b]) assert.ok(v >= 0 && v <= 1, `inside the page: ${v}`);
    return { l, t, r, b, w: (r - l) * 200, h: (b - t) * 400 }; // in points
  };
  const flat = await box('1 0 0 1 40 200');
  assert.ok(flat.w > 2 * flat.h, `horizontal is wide: ${flat.w} x ${flat.h}`);
  // 90 degrees: the word runs up the page from (100, 100).
  const up = await box('0 1 -1 0 100 100');
  assert.ok(up.h > 2 * up.w, `vertical is tall: ${up.w} x ${up.h}`);
  assert.ok(Math.abs(up.b * 400 - 300) < 3, `starts at the baseline origin (y 100 from the bottom): ${up.b * 400}`);
  // Glyphs rise leftwards from the baseline at x 100 (20 pt font), descent a little right.
  assert.ok(Math.abs(up.l * 200 - 80) < 1 && Math.abs(up.r * 200 - 105) < 1, `x ${up.l * 200}..${up.r * 200}`);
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

// ---- Pages: reported to Flutter as they pass the middle of the screen. ----
/** A page whose elements sit at `tops` (document px) in a `height`-px screen. */
function withLayout(window, selector, tops, height, scrollHeight) {
  const root = { scrollTop: 0, clientHeight: height, scrollHeight };
  Object.defineProperty(window.document, 'scrollingElement', { value: root });
  window.document.querySelectorAll(selector).forEach((el, i) => {
    const next = tops[i + 1] ?? scrollHeight;
    el.getBoundingClientRect = () => ({ top: tops[i] - root.scrollTop, height: next - tops[i] - 12 });
  });
  window.reports = [];
  window.flutter_inappwebview = { callHandler: (name, ...args) => window.reports.push([name, ...args]) };
  return (scrollTop) => {
    root.scrollTop = scrollTop;
    window.dispatchEvent(new window.Event('scroll'));
  };
}

test('DOCX pages: the page under the middle, reported once per change, the last at the end', async () => {
  const window = await pageWith('<section class="docx">1</section><section class="docx">2</section><section class="docx">3</section>');
  const scroll = withLayout(window, 'section.docx', [12, 1012, 2012], 600, 3000);
  scroll(500); // nothing is reported before Flutter asks, once rendered
  assert.deepEqual(window.reports, []);
  scroll(0);
  run(window, 'reportPage()');
  scroll(100); // middle at 400: still page 1
  scroll(800); // middle at 1100
  scroll(2000); // middle at 2300
  scroll(1500);
  scroll(2400); // the end
  assert.deepEqual(window.reports, [['page', 1, 3], ['page', 2, 3], ['page', 3, 3], ['page', 2, 3], ['page', 3, 3]]);
});

test('goToPage puts a tall page at the top and a short one in the middle', async () => {
  const window = await pageWith('<section class="docx">1</section><section class="docx">2</section>');
  withLayout(window, 'section.docx', [12, 1012], 600, 2000);
  const options = [];
  window.Element.prototype.scrollIntoView = function (o) { options.push([this.textContent, o.block, o.behavior]); };
  await run(window, 'goToPage(2, true)');
  await run(window, 'goToPage(9, true)'); // out of range: ignored
  const sheets = await pageWith('<div class="sheet">A</div><div class="sheet">B</div>');
  withLayout(sheets, '.sheet', [12, 112], 600, 300);
  sheets.Element.prototype.scrollIntoView = function (o) { options.push([this.textContent, o.block, o.behavior]); };
  await run(sheets, 'goToPage(1, false)');
  assert.deepEqual(options, [['2', 'start', 'smooth'], ['A', 'center', 'auto']]);
});

test('sheets are pages: one per sheet', async () => {
  const window = await openPage();
  window.b64 = workbookBase64({ One: [['a']], Two: [['b']], Three: [['c']] });
  await run(window, 'renderSheet(b64, 400)');
  withLayout(window, '.sheet', [12, 512, 1012], 600, 1600);
  run(window, 'reportPage()');
  assert.deepEqual(window.reports, [['page', 1, 3]]);
});

test('slides that all fit on screen: the first is current, not the last', async () => {
  const window = await pageWith('<div id="pptx"><div data-slide-index="0"></div><div data-slide-index="1"></div></div>');
  withLayout(window, '#pptx [data-slide-index]', [12, 232], 800, 450);
  assert.deepEqual(Array.from(run(window, 'currentPage()')), [1, 2]);
});
