import fs from 'node:fs';
import path from 'node:path';
import assert from 'node:assert/strict';

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')), '..');

/**
 * Strip TypeScript/UTS annotations from our pure utility modules so Node can execute
 * the exact production algorithms directly with zero extra npm dependencies.
 */
function loadUtsModule(relPath, extraScope = {}) {
  let src = fs.readFileSync(path.join(ROOT, relPath), 'utf8');
  // Remove import statements & type declarations
  src = src.replace(/import[\s\S]*?from\s+['"][^'"]+['"]\s*/g, '');
  src = src.replace(/export\s+type\s+\w+\s*=\s*\{[\s\S]*?\}\s*/g, '');
  src = src.replace(/type\s+\w+\s*=\s*\{[\s\S]*?\}\s*/g, '');
  // Strip generic function parameters like paginateList<T>(
  src = src.replace(/function\s+(\w+)<\w+>\s*\(/g, 'function $1(');
  // Strip parameter types and return types
  src = src.replace(/\(([^)]*)\)\s*:\s*[A-Za-z0-9_<>\[\]| ]+\s*\{/g, (_, params) => {
    const cleaned = params
      .split(',')
      .map(p => p.trim())
      .filter(Boolean)
      .map(p => p.split(':')[0].trim())
      .join(', ');
    return `(${cleaned}) {`;
  });
  // Strip variable type annotations: const x: Type = ... / let x: Type = ...
  src = src.replace(/(const|let)\s+(\w+)\s*:\s*[A-Za-z0-9_<>\[\]| ]+\s*=/g, '$1 $2 =');

  // Collect exported function names
  const exportNames = [...src.matchAll(/export\s+function\s+(\w+)/g)].map(m => m[1]);
  src = src.replace(/export\s+function\s+/g, 'function ');

  const argNames = Object.keys(extraScope);
  const argVals = Object.values(extraScope);
  const fn = new Function(...argNames, `${src}\nreturn { ${exportNames.join(', ')} };`);
  return fn(...argVals);
}

console.log('1) Testing readingDiff.uts (Bilingual LCS + Sentence Error Detection)...');
const diffMod = loadUtsModule('utils/readingDiff.uts');

// English test
const enDiff = diffMod.computeReadingDiff(
  'Deliberate reading is not merely moving your eyes.',
  'Deliberate reading is not moving your eyes.'
);
assert.equal(enDiff.miss, 1, 'Should detect 1 missing word (merely)');
assert.equal(enDiff.ok, 7, 'Should match 7 words');
assert.equal(enDiff.sub, 0);

// Chinese multi-char substitution test
const zhDiff = diffMod.computeReadingDiff('浩浩汤汤，朝晖夕阴', '浩浩荡荡，朝晖夕阳');
assert.equal(zhDiff.ok, 5);
assert.equal(zhDiff.sub, 3);
assert.equal(zhDiff.miss, 0);
assert.equal(zhDiff.extra, 0);

// Mixed Chinese + English test
const mixedDiff = diffMod.computeReadingDiff(
  '深度阅读的核心是 Active Recall（主动回忆）。',
  '深度阅读的核心是 active recall 主动回忆。'
);
assert.equal(mixedDiff.accuracy, 100, 'Case-insensitive English + Chinese should be 100%');
assert.equal(diffMod.detectLanguage('深度阅读 Active Recall 主动回忆'), 'MIXED');
assert.equal(diffMod.detectLanguage('予观夫巴陵胜状'), 'ZH');
assert.equal(diffMod.detectLanguage('Deliberate reading builds memory.'), 'EN');

// Sentence error detection with page/sentence offset
const sentErrs = diffMod.detectErrorSentences(
  '予观夫巴陵胜状，在洞庭一湖。衔远山，吞长江，浩浩汤汤。',
  '予观夫巴陵胜状，在洞庭一湖。衔远山，吞长江，浩浩荡荡。',
  2,
  10
);
assert.equal(sentErrs.length, 1);
assert.equal(sentErrs[0].pageIndex, 2);
assert.equal(sentErrs[0].sentenceIndex, 11);
const errSummary = diffMod.summarizeDiffErrors(enDiff, 5);
assert.ok(errSummary.includes('merely'), 'summarizeDiffErrors should mention missing word');
console.log('   PASSED readingDiff.uts');

console.log('2) Testing pagination.uts (List Pagination + Multi-Page Articles + Ebbinghaus)...');
const pageMod = loadUtsModule('utils/pagination.uts', { splitSentences: diffMod.splitSentences });

const sample25 = Array.from({ length: 25 }, (_, i) => `item_${i + 1}`);
const p1 = pageMod.paginateList(sample25, 1, 10, true);
assert.equal(p1.list.length, 10);
assert.equal(p1.total, 25);
assert.equal(p1.totalPages, 3);
assert.equal(p1.hasMore, true);

const p2 = pageMod.paginateList(sample25, 2, 10, true);
assert.equal(p2.list.length, 20);
assert.equal(p2.hasMore, true);

const p3 = pageMod.paginateList(sample25, 3, 10, true);
assert.equal(p3.list.length, 25);
assert.equal(p3.hasMore, false);

// Non-cumulative slice mode
const slice2 = pageMod.paginateList(sample25, 2, 10, false);
assert.equal(slice2.list.length, 10);
assert.equal(slice2.list[0], 'item_11');

// Multi-page article splitting (explicit OCR pages)
const explicitPages = pageMod.buildArticlePages('ignored', ['第一页第一句。第一页第二句。', '第二页第一句。'], 5);
assert.equal(explicitPages.length, 2);
assert.equal(explicitPages[0].sentenceStartIndex, 0);
assert.equal(explicitPages[1].sentenceStartIndex, 2);

// Multi-page article splitting (auto chunk by sentence count)
const autoPages = pageMod.buildArticlePages('S1. S2. S3. S4. S5. S6. S7.', [], 3);
assert.equal(autoPages.length, 3);
assert.equal(autoPages[0].sentences.length, 3);
assert.equal(autoPages[1].sentences.length, 3);
assert.equal(autoPages[2].sentences.length, 1);
assert.equal(autoPages[2].sentenceStartIndex, 6);

// Ebbinghaus schedule
const now = 10 * 24 * 3600 * 1000;
assert.equal(pageMod.isDueForEbbinghausReview(now - 2 * 24 * 3600 * 1000, 0, now), true);
assert.equal(pageMod.isDueForEbbinghausReview(now - 12 * 3600 * 1000, 0, now), false);

// Segment merge, blank-line split, reorder & per-segment mastery progress
const merged = pageMod.mergeSegmentsContent(['  第一段。  ', '', '第二段。']);
assert.equal(merged, '第一段。\n\n第二段。');

const splitSegs = pageMod.splitTextIntoSegmentsByBlankLine('段落A第一句。\n段落A第二句。\n\n段落B第一句。\n\n段落C。');
assert.equal(splitSegs.length, 3);
assert.equal(splitSegs[1], '段落B第一句。');

const reordered = pageMod.reorderSegments(['S1', 'S2', 'S3'], 2, -1);
assert.deepEqual(reordered, ['S1', 'S3', 'S2']);

const segProg = pageMod.computeSegmentProgressList(
  3,
  [
    { pageIndex: 0, accuracy: 98 },
    { pageIndex: 1, accuracy: 82 }
  ],
  [
    { pageIndex: 1, resolved: false }
  ],
  95
);
assert.equal(segProg.length, 3);
assert.equal(segProg[0].passed, true);
assert.equal(segProg[1].passed, false);
assert.equal(segProg[1].pendingErrorCount, 1);
assert.equal(segProg[2].attemptCount, 0);
assert.equal(segProg[2].passed, false);
console.log('   PASSED pagination.uts (including segment merge/reorder/progress)');

console.log('3) Testing jsonHelper.uts (DeepSeek / Zhipu Coding Plan URLs + JSON Extract)...');
const jsonMod = loadUtsModule('utils/jsonHelper.uts');
assert.equal(
  jsonMod.buildChatCompletionsUrl('https://open.bigmodel.cn/api/coding/paas/v4/'),
  'https://open.bigmodel.cn/api/coding/paas/v4/chat/completions'
);
assert.equal(
  jsonMod.buildChatCompletionsUrl('https://api.deepseek.com'),
  'https://api.deepseek.com/v1/chat/completions'
);
assert.equal(
  jsonMod.buildDeepSeekToolUrl('https://api.deepseek.com/', '/tools/ocr'),
  'https://api.deepseek.com/v1/tools/ocr'
);
assert.equal(
  jsonMod.buildDeepSeekToolUrl('https://api.deepseek.com/v1', '/tools/asr'),
  'https://api.deepseek.com/v1/tools/asr'
);
assert.equal(
  jsonMod.extractJsonText('```json\n{"ok":true}\n```'),
  '{"ok":true}'
);
assert.equal(
  jsonMod.extractJsonText('好的，结果如下：\n```json\n{"ok":true}\n```\n请查收'),
  '{"ok":true}'
);
const repairedLatex = jsonMod.repairJsonText('{"explanation":"计算 \\frac{1}{2} \\times 4 = 2",}');
const parsedLatex = JSON.parse(repairedLatex);
assert.ok(parsedLatex.explanation.includes('frac'), 'Should repair LaTeX backslash JSON without crashing');
const fallbackText = jsonMod.formatReadableHomeworkFallback('{"summary":"共2题对1题","explanation":"分子相乘再约分"}');
assert.ok(!fallbackText.includes('{') && fallbackText.includes('分子相乘再约分'), 'Fallback must never leak raw JSON');
assert.equal(jsonMod.isNewerVersion('v1.3.0', '1.2.0'), true);
assert.equal(jsonMod.isNewerVersion('1.10.0', '1.2.9'), true);
assert.equal(jsonMod.isNewerVersion('1.2.0', '1.2.0'), false);
assert.equal(
  jsonMod.applyUpdateProxyPrefix('https://github.com/chenarmy/ReadCraft/releases/latest/download/version.json', 'https://ghfast.top'),
  'https://ghfast.top/https://github.com/chenarmy/ReadCraft/releases/latest/download/version.json'
);
console.log('   PASSED jsonHelper.uts');

console.log('3.5) Testing cropMath.uts (Free-Region Crop Clamping & Export Layout)...');
const cropMod = loadUtsModule('utils/cropMath.uts');
const clamped = cropMod.normalizeCropRect({ left: -0.2, top: 0.95, right: 0.01, bottom: 1.3 });
assert.equal(clamped.left, 0);
assert.ok(clamped.right - clamped.left >= 0.12);
assert.ok(clamped.bottom - clamped.top >= 0.12);
assert.equal(clamped.bottom, 1);

const layout = cropMod.computeCropViewportLayout(2000, 3000, { left: 0.1, top: 0.2, right: 0.9, bottom: 0.6 }, 960);
assert.equal(layout.boxWidth, 960);
assert.equal(layout.boxHeight, 720);
assert.equal(layout.offsetX, -120);
assert.equal(layout.offsetY, -360);
console.log('   PASSED cropMath.uts');

console.log('4) Validating uni-app x manifest.json, pages.json, TabBar PNGs & ArcoIcon SVGs...');
const manifest = JSON.parse(fs.readFileSync(path.join(ROOT, 'manifest.json'), 'utf8'));
assert.ok(manifest['uni-app-x'] !== undefined, 'manifest.json must declare uni-app-x');
const perms = manifest['app-android'].distribute.permissions.join('\n');
assert.ok(perms.includes('CAMERA') && perms.includes('RECORD_AUDIO'), 'Missing camera/record permissions');

const pagesJson = JSON.parse(fs.readFileSync(path.join(ROOT, 'pages.json'), 'utf8'));
for (const p of pagesJson.pages) {
  const uvuePath = path.join(ROOT, `${p.path}.uvue`);
  assert.ok(fs.existsSync(uvuePath), `Missing page file: ${p.path}.uvue`);
}
for (const tab of pagesJson.tabBar.list) {
  assert.ok(fs.existsSync(path.join(ROOT, tab.iconPath)), `Missing tab icon: ${tab.iconPath}`);
  assert.ok(fs.existsSync(path.join(ROOT, tab.selectedIconPath)), `Missing selected tab icon: ${tab.selectedIconPath}`);
}

// Validate every <ArcoIcon> usage and uvue CSS rules across all .uvue files
function walk(dir, list = []) {
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    if (entry.name === 'node_modules' || entry.name === '.git' || entry.name === 'unpackage') continue;
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) walk(full, list);
    else if (entry.name.endsWith('.uvue')) list.push(full);
  }
  return list;
}

const uvueFiles = walk(ROOT);
assert.ok(uvueFiles.length >= 9, 'Expected at least 9 .uvue files');
for (const file of uvueFiles) {
  const txt = fs.readFileSync(file, 'utf8');
  // Check static ArcoIcon name & tone attributes
  for (const m of txt.matchAll(/<ArcoIcon\s+name="([^"]+)"\s+tone="([^"]+)"/g)) {
    const svgPath = path.join(ROOT, `static/icons/${m[1]}-${m[2]}.svg`);
    assert.ok(fs.existsSync(svgPath), `Missing ArcoIcon asset ${m[1]}-${m[2]}.svg referenced in ${path.relative(ROOT, file)}`);
  }
  // Check no tag selectors inside <style>
  const styleMatch = txt.match(/<style>([\s\S]*?)<\/style>/);
  if (styleMatch) {
    assert.ok(!/^\s*(view|text|image|button)\s*\{/m.test(styleMatch[1]), `Tag selector found in ${path.relative(ROOT, file)}`);
  }
}
console.log(`   PASSED manifest, pages (${pagesJson.pages.length}), TabBar PNGs (8), and ${uvueFiles.length} .uvue files!`);
console.log('\nALL READCRAFT UNI-APP X TESTS PASSED!');
