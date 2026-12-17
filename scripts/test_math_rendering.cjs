const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const ts = require(process.argv[2] || 'typescript');
const root = path.resolve(__dirname, '..');
const source = fs.readFileSync(path.join(root, 'entry/src/main/ets/utils/markdown.ets'), 'utf8');
const context = { exports: {} };
vm.runInNewContext(ts.transpileModule(source, { compilerOptions: {
  module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021
} }).outputText, context);
const { parseInlineMarkdown: inline, parseLightMarkdown: blocks, formulaSelectionOffset: offset } = context.exports;
const maths = text => Array.from(inline(text).filter(s => s.math !== undefined), s => s.math);
assert.deepEqual(maths('由 $E=mc^2$ 得到 \\(x_i^n\\)。'), ['E=mc^2', 'x_i^n']);
assert.deepEqual(maths('**公式 $x^2$**'), ['x^2']);
assert(inline('**公式 $x^2$**').every(s => s.bold));
assert.deepEqual(maths('`$x^2$` 和 `\\(x\\)`'), []);
assert.deepEqual(maths('价格 $20 和 $30，转义 \\$x$'), []);
const spaced = '首项 $ a $，通项 $ a_n = a + (n-1)d $。';
assert.deepEqual(maths(spaced), ['a', 'a_n = a + (n-1)d']);
for (const spans of [inline(spaced, true), context.exports.parseMathText(spaced)]) {
  assert.equal(spans.map(s => s.text).join(''), spaced);
  assert.deepEqual(Array.from(spans.filter(s => s.math), s => s.math), ['a', 'a_n = a + (n-1)d']);
}
assert.deepEqual(maths('$ x$ 和 $y $ 以及 $ 5 - 2 $'), ['x','y','5 - 2']);
assert.deepEqual(maths('价格 $ 20 和 $ 30，税费 $ 5 + $ 10'), []);
assert.deepEqual(maths('$ 3.14 $ 和 $ a $'), ['a']);
assert.deepEqual(maths('价格 $ 20，公式 $ a $'), ['a']);
assert.deepEqual(maths('$   $、$ 3.14 $、$\nx $、$ a '), []);
assert.deepEqual(maths('费用 $ 20/月 或 $ 30/月'), []);
assert.deepEqual(maths('Budget $ 5.00/person, $ 30/group'), []);
assert.deepEqual(maths('预算 $ 20 $x$'), ['x']);
assert.deepEqual(maths('费用 $ 5/人，求 $ 2/x + 1 $'), ['2/x + 1']);
assert.deepEqual(maths('未完成 $x^{n+1'), []);
assert.equal(inline('未完成 $x^{n+1', true).map(s => s.text).join(''), '未完成 $x^{n+1');
assert.deepEqual(maths('$x_i$、$x^n$'), ['x_i', 'x^n']);
assert.equal(blocks('正文\n$$\n\\frac{1}{1+\\frac{x}{y}}\n$$\n后文')[1].type, 'math');
assert.equal(blocks('```latex\n$$x^2$$\n```')[0].type, 'code');
assert.equal(blocks('\\[x^2\\]')[0].type, 'math');
assert.equal(offset([2, 5, 3], [false, true, false], 2), 2);
assert.equal(offset([2, 5, 3], [false, true, false], 3), 7);
assert.equal(offset([2, 5, 3], [false, true, false], 5), 9);
const assets = path.join(root, 'entry/src/main/resources/rawfile/mathjax');
const html = fs.readFileSync(path.join(assets, 'index.html'), 'utf8');
assert(!/https?:\/\//.test(html.replace(/http:\/\/www.w3.org\/(?:2000\/svg|1999\/xlink)/g, '')));
for (const name of ['startup.js', 'core.js', 'input/tex-base.js', 'input/tex/extensions/ams.js',
  'input/tex/extensions/newcommand.js', 'output/svg.js', 'newcm/svg.js']) {
  assert(fs.existsSync(path.join(assets, name)), name + ' must be available offline');
}
assert.equal(fs.readdirSync(path.join(assets, 'newcm/svg/dynamic')).filter(n => n.endsWith('.js')).length, 40);
console.log('PASS math delimiters, Markdown/code/currency protection, streaming, selection offsets and offline assets');

assert(inline('思考\n$$\n\\sum_{i=1}^n x_i\n$$')[1].mathDisplay);
assert.equal(blocks('| A | B |\n| --- | --- |\n| 范数 | $|x|$ |')[0].rows[0].length, 2);

const plain = context.exports.parseMathText('**保留标记** $x^2$，`$y$` 和 \\[a+b\\]');
assert.equal(plain.map(s => s.text).join(''), '**保留标记** $x^2$，`$y$` 和 \\[a+b\\]');
assert.deepEqual(Array.from(plain.filter(s => s.math !== undefined), s => s.math), ['x^2', 'a+b']);
// Exercise shared-image planning with a short TeX command that produces a wide image.
const loaded = new Map();
const fakeImage = {uri: 'wide.svg', width: 230, height: 24, depth: 4, error: false};
function load(relative) {
  if (relative === 'services/MathRenderer') return {mathRenderer: {render: async () => fakeImage, peek: () => fakeImage}};
  if (loaded.has(relative)) return loaded.get(relative);
  const module = {exports: {}};
  loaded.set(relative, module.exports);
  const stem = path.join(root, 'entry/src/main/ets', relative);
  const file = ['.ets', '.ts', '.js'].map(extension => stem + extension).find(file => fs.existsSync(file));
  const source = fs.readFileSync(file, 'utf8');
  vm.runInNewContext(ts.transpileModule(source, {compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021
  }}).outputText, {exports: module.exports, require: name => load(path.posix.normalize(path.posix.join(path.posix.dirname(relative), name)))});
  return module.exports;
}
(async () => {
  const share = load('utils/chatShare');
  const formulas = load('services/ShareFormulas');
  const table = blocks('| 名称 | 表达式 |\n| --- | --- |\n| $ x $ | $x$ |')[0];
  const turn = {id: 1, index: 0, blocks: [table], thinking: '', question: {}, reply: {}, order: 1};
  const width = await formulas.prepareShareFormulas([turn], false, false);
  const layout = share.planChatShare([turn], false, false, false,
    text => Math.max(20, formulas.shareFormulaCellWidth(text, false)), width);
  const piece = layout.pieces.find(piece => piece.table);
  assert(piece);
  for (const column of piece.table.widths) assert(column - 2 * share.CHAT_SHARE_TABLE_CELL_PADDING >= fakeImage.width);
  const longFormula = '$' + 'x+'.repeat(230) + 'y$';
  const text = '前文'.repeat(175) + longFormula + '后文'.repeat(100);
  const parts = share.planChatShare([{...turn, blocks: [{type: 'paragraph', text, items: [], language: ''}]}],
    false, false, false, () => 20).pieces.filter(piece => piece.block).map(piece => piece.block.text);
  assert.equal(parts.join(''), text);
  assert(parts.some(part => part.includes(longFormula)), 'Image pieces must not split an inline formula');
  const bubble = fs.readFileSync(path.join(root, 'entry/src/main/ets/components/MessageBubble.ets'), 'utf8').replace(/\r\n/g, '\n');
  const method = bubble.slice(bubble.indexOf('  private chatTableWidths('), bubble.indexOf('  @Builder\n  private MarkdownTable('));
  const nativeContext = {exports: {}, parseInlineMarkdown: inline, tableColumnWidths: load('utils/markdownTable').tableColumnWidths,
    fillTableWidth: load('utils/markdownTable').fillTableWidth, mathRenderer: {render: async () => ({...fakeImage, width: 400})},
    FontWeight: {}, FontStyle: {}};
  vm.runInNewContext(ts.transpileModule('export class TestTable {\nmeasuredTableWidths = new WeakMap();\ntableFormulaRevision = 0;\n' +
    method.replace('private chatTableWidths', 'chatTableWidths') + '\n}', {compilerOptions: {
      module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2021}}).outputText, nativeContext);
  const nativeTable = new nativeContext.exports.TestTable();
  nativeTable.markdownBlock = () => table;
  nativeTable.getUIContext = () => ({px2vp: width => width, getMeasureUtils: () => ({measureText: () => 20})});
  nativeTable.chatTableWidths(0, 500, 0);
  await Promise.resolve();
  const nativeWidths = nativeTable.chatTableWidths(0, 500, nativeTable.tableFormulaRevision);
  assert(nativeWidths.every(width => width - 16 >= 400), 'Chat columns must expand after actual formula dimensions are known');
  assert(nativeTable.tableFormulaRevision > 0);
  console.log('PASS formula-aware table widths and complete formulas across image pieces');
})().catch(error => { console.error(error); process.exitCode = 1; });
