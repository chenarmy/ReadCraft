import fs from 'node:fs';
import path from 'node:path';
import assert from 'node:assert/strict';

const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname.replace(/^\/([A-Za-z]:)/, '$1')), '..');

/**
 * Strip TypeScript/UTS annotations from our pure utility modules so Node can execute
 * the exact production algorithms directly with zero extra npm dependencies.
 */
function splitTopLevelParams(params) {
  const out = [];
  let depth = 0;
  let cur = '';
  for (const ch of params) {
    if (ch === '<' || ch === '(' || ch === '[' || ch === '{') depth++;
    else if (ch === '>' || ch === ')' || ch === ']' || ch === '}') depth--;
    if (ch === ',' && depth === 0) {
      out.push(cur);
      cur = '';
    } else cur += ch;
  }
  if (cur.trim()) out.push(cur);
  return out;
}

/** 去掉参数里的类型标注，但保留默认值（`x: number = 5` → `x = 5`） */
function stripParamType(p) {
  const colon = p.indexOf(':');
  if (colon < 0) return p.trim();
  const name = p.slice(0, colon).trim();
  const rest = p.slice(colon + 1);
  const eq = rest.indexOf('=');
  if (eq < 0) return name;
  return name + ' ' + rest.slice(eq).trim();
}

function loadUtsModule(relPath, extraScope = {}) {
  let src = fs.readFileSync(path.join(ROOT, relPath), 'utf8');
  // Remove import statements & object-literal type declarations
  src = src.replace(/import[\s\S]*?from\s+['"][^'"]+['"]\s*/g, '');
  src = src.replace(/export\s+type\s+\w+\s*=\s*\{[\s\S]*?\}\s*/g, '');
  src = src.replace(/type\s+\w+\s*=\s*\{[\s\S]*?\}\s*/g, '');
  // Strip generic function parameters like paginateList<T>(
  src = src.replace(/function\s+(\w+)<\w+>\s*\(/g, 'function $1(');

  // Collect exported names (functions and constants)
  const exportNames = [
    ...[...src.matchAll(/export\s+function\s+(\w+)/g)].map(m => m[1]),
    ...[...src.matchAll(/export\s+const\s+(\w+)/g)].map(m => m[1])
  ];
  src = src.replace(/export\s+function\s+/g, 'function ');
  src = src.replace(/export\s+const\s+/g, 'const ');

  // Strip parameter types and return types of function declarations
  src = src.replace(/\(([^)]*)\)\s*:\s*[^{;=$'"`\n]+?\s*\{/g, (_, params) => {
    const cleaned = splitTopLevelParams(params).map(stripParamType).join(', ');
    return `(${cleaned}) {`;
  });
  // Strip typed arrow functions: (a: T): R => {  →  (a) => {
  src = src.replace(/\(([^()]*)\)\s*:\s*[^{;=$'"`\n]+?\s*=>/g, (_, params) => `(${splitTopLevelParams(params).map(stripParamType).join(', ')}) =>`);
  // Strip type casts: v as string / parsed as UTSJSONObject / arr as Array<any>
  src = src.replace(/\s+as\s+[A-Za-z_]\w*(?:<[^<>\n]*>)?/g, '');
  // Strip non-null assertions: cacheSettings!.x → cacheSettings.x ; foo()!.x → foo().x
  src = src.replace(/(\w|\))!(?=\s*[.);,\[\r\n])/g, '$1');
  // Strip generic arguments on constructors: new Map<string, Array<string>>() / new Promise<void>() → new Map() / new Promise()
  src = src.replace(/new\s+([A-Za-z_]\w*)<(?:[^<>]|<[^<>]*>)*>\(/g, 'new $1(');
  // Strip variable type annotations: const x: Type = ... / let x: Type = ...
  src = src.replace(/\b(const|let)\s+(\w+)\s*:\s*[^=\n]+?\s*=/g, '$1 $2 =');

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

// 逐字对照：传入原文时，标点、空格、换行原样抄回来（规格 4.6）
const poemLine = '床前明月光，疑是地上霜。';
const poemDiff = diffMod.computeReadingDiff(poemLine, poemLine);
const poemRuns = diffMod.buildDiffRuns(poemDiff, poemLine);
const poemRendered = poemRuns.map(r => r.text).join('');
assert.equal(poemRendered, poemLine, 'With the source text the diff renders exactly like the original');
assert.ok(poemRendered.includes('，') && poemRendered.includes('。'), 'Punctuation must be kept');
assert.deepEqual(poemRuns.filter(r => r.kind === 'plain').map(r => r.text), ['，', '。'], 'Punctuation comes back as plain runs copied from the source');
assert.ok(poemRuns.filter(r => r.kind === 'ok').length === 10, 'Every character is still an ok run');
// 多行原文：换行保留在片段里
const twoLines = '床前明月光，疑是地上霜。\n举头望明月，低头思故乡。';
const twoRuns = diffMod.buildDiffRuns(diffMod.computeReadingDiff(twoLines, twoLines), twoLines);
assert.equal(twoRuns.map(r => r.text).join(''), twoLines);
assert.ok(twoRuns.some(r => r.kind === 'plain' && r.text.includes('\n')), 'Line breaks are kept as plain runs');
// 有错时：读错 / 漏读 / 多读 的片段照样输出，标点仍然按原文归位
const wrong = '床前明月光，疑是地上霜。\n举头望明月，低头思故香。';
const wrongRuns = diffMod.buildDiffRuns(diffMod.computeReadingDiff(twoLines, wrong), twoLines);
assert.deepEqual(wrongRuns.map(r => r.text).join(''), twoLines.replace('乡', '乡→香'));
assert.ok(wrongRuns.some(r => r.kind === 'sub' && r.text === '乡→香'));
assert.ok(wrongRuns.some(r => r.kind === 'plain' && r.text === '。\n'), 'The punctuation and line break before the next sentence are copied verbatim');
// 英文：空格从原文抄回，词与词之间不再靠补空格
const enSrc = 'Deliberate reading is not merely moving your eyes.';
const enRuns = diffMod.buildDiffRuns(diffMod.computeReadingDiff(enSrc, enSrc), enSrc);
assert.equal(enRuns.map(r => r.text).join(''), enSrc);
assert.ok(enRuns.filter(r => r.kind === 'ok').every(r => r.text.indexOf(' ') < 0), 'With a source, words are not padded with spaces');
// 没有原文时保持原来的做法：英文词之间补空格、汉字之间不加
const enNoSrc = diffMod.buildDiffRuns(diffMod.computeReadingDiff(enSrc, enSrc), null).map(r => r.text).join('');
assert.equal(enNoSrc, enSrc.replace('.', '') + ' ');
const zhNoSrc = diffMod.buildDiffRuns(diffMod.computeReadingDiff(poemLine, poemLine), null).map(r => r.text).join('');
assert.equal(zhNoSrc, '床前明月光疑是地上霜');
assert.equal(diffMod.buildDiffRuns(enDiff, 'ignored').filter(r => r.kind === 'miss').length, 1);
assert.ok(diffMod.buildDiffRuns(enDiff, null).some(r => r.kind === 'miss' && r.text.trim() === 'merely'));
assert.equal(sentErrs[0].lastAudioPath, '', 'detectErrorSentences should fill lastAudioPath default');

// 弯引号修复（规格第 6 节第 1 条）
const curlySame = diffMod.computeReadingDiff("It’s Sam’s ‘little’ book.", "It's Sam's 'little' book.");
assert.equal(curlySame.accuracy, 100, 'Curly apostrophes must not be reported as misread');
assert.equal(curlySame.sub, 0);
assert.equal(curlySame.miss, 0);
const curlyReal = diffMod.computeReadingDiff('It’s a cat.', 'It’s a dog.');
assert.equal(curlyReal.sub, 1, 'Real misreads are still caught');

// 读音相近的字算读对
const tolerated = diffMod.computeReadingDiff('雹雨交加', '暴雨交加', true);
assert.equal(tolerated.accuracy, 100);
assert.equal(tolerated.homophone, 1);
assert.equal(tolerated.sub, 0);
assert.deepEqual(diffMod.detectErrorSentences('雹雨交加。', '暴雨交加。', 0, 0, true), []);
const strictDiff = diffMod.computeReadingDiff('雹雨交加', '暴雨交加', false);
assert.equal(strictDiff.accuracy, 75);
assert.equal(strictDiff.sub, 1);
const shangOk = diffMod.computeReadingDiff('浩浩汤汤', '浩浩商商', true);
assert.equal(shangOk.accuracy, 100);
assert.equal(shangOk.homophone, 2);
const realErr = diffMod.computeReadingDiff('浩浩汤汤，朝晖夕阴', '浩浩荡荡，朝晖夕阳', true);
assert.equal(realErr.sub, 3);
assert.equal(realErr.homophone, 0);
const exactPriority = diffMod.computeReadingDiff('雹暴', '暴', true);
assert.equal(exactPriority.homophone, 0, 'Exact match must win over homophone match');
assert.equal(exactPriority.ok, 1);
assert.equal(exactPriority.miss, 1);

// 朗读负荷计数
assert.deepEqual(diffMod.readingCounts('字'.repeat(320)), { cjk: 320, en: 0 });
assert.deepEqual(diffMod.readingCounts(Array(22).fill('word').join(' ')), { cjk: 0, en: 22 });
assert.deepEqual(diffMod.readingCounts('……'), { cjk: 0, en: 0 });
assert.deepEqual(diffMod.tokenNormCounts('b a b'), [
  { norm: 'b', count: 2 },
  { norm: 'a', count: 1 }
]);
console.log('   PASSED readingDiff.uts');

console.log('2) Testing pagination.uts (List Pagination + Load-based Pages + Review schedule + Reconcile)...');
const pageMod = loadUtsModule('utils/pagination.uts', {
  splitSentences: diffMod.splitSentences,
  readingCounts: diffMod.readingCounts,
  tokenNormCounts: diffMod.tokenNormCounts,
  detectLanguage: diffMod.detectLanguage
});
const dayMs = 24 * 3600 * 1000;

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

// 长页再切分 + 朗读负荷上限（CoreEngineTest.pagination_splitsLongOcrPagesAndKeepsGlobalSentenceIndex）
const pageA = Array.from({ length: 7 }, (_, i) => `第${i + 1}句内容。`).join('');
const pageB = Array.from({ length: 2 }, (_, i) => `第${i + 8}句内容。`).join('');
const longBlocks = pageMod.buildArticlePages('合并全文', [pageA, pageB], 3);
assert.equal(longBlocks.length, 4);
assert.deepEqual(longBlocks.map(b => b.sentenceStartIndex), [0, 3, 6, 7]);
assert.equal(longBlocks[0].text, '第1句内容。 第2句内容。 第3句内容。');
assert.equal(longBlocks[3].text, pageB, 'Unsplit source page keeps its raw text');

const longSentence = '字'.repeat(150) + '。';
const heavyBlocks = pageMod.buildArticlePages(Array(4).fill(longSentence).join(' '), [], 5);
assert.equal(heavyBlocks.length, 4, 'Sentences exceeding the load cap are split');
assert.equal(pageMod.readingLoadUnits(longSentence), 150);
assert.equal(pageMod.estimateReadingSeconds('字'.repeat(320)), 100);
assert.equal(pageMod.estimateReadingSeconds(Array(22).fill('word').join(' ')), 10);
assert.equal(pageMod.estimateReadingSeconds('……'), 0);

const blankBlocks = pageMod.buildArticlePages('', [], 5);
assert.equal(blankBlocks.length, 1);
assert.equal(blankBlocks[0].text, '');

// 只有单段、没有显式分段的文章（粘贴文本）仍然按句子用空格连接
assert.equal(pageMod.buildArticlePages('第一句。 第二句。', [], 5)[0].text, '第一句。 第二句。');

// Ebbinghaus schedule
const now = 10 * 24 * 3600 * 1000;
assert.equal(pageMod.isDueForReview(now - 2 * dayMs, 0, now), true);
assert.equal(pageMod.isDueForReview(now - 12 * 3600 * 1000, 0, now), false);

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

// applyPassResult：三条路径共用，同日重复通关不累加（CoreEngineTest.passResult_keepsReviewScheduleConsistentAcrossPaths）
const articleAt = (lastPassedAt, stage, status = 'PASSED') => ({
  id: 'a', title: 't', content: 'c', status,
  createdAt: 0, updatedAt: 0, lastPassedAt, reviewStage: stage
});
const passNow = 1_000_000_000_000;
const first = pageMod.applyPassResult(articleAt(0, 0, 'PRACTICING'), true, passNow);
assert.equal(first.status, 'PASSED');
assert.equal(first.lastPassedAt, passNow);
assert.equal(first.reviewStage, 0);
assert.equal(pageMod.isDueForReview(first.lastPassedAt, first.reviewStage, passNow + dayMs), true);

const sameDay = pageMod.applyPassResult(articleAt(passNow, 0), true, passNow + 3600_000);
assert.equal(sameDay.lastPassedAt, passNow, 'Same-day re-pass must not reset the review date');
assert.equal(sameDay.reviewStage, 0);

const due = pageMod.applyPassResult(articleAt(passNow, 0), true, passNow + 2 * dayMs);
assert.equal(due.lastPassedAt, passNow + 2 * dayMs);
assert.equal(due.reviewStage, 1);
assert.equal(pageMod.isDueForReview(due.lastPassedAt, due.reviewStage, passNow + 3 * dayMs), false);

const failed = pageMod.applyPassResult(articleAt(passNow, 1), false, passNow + dayMs);
assert.equal(failed.status, 'PRACTICING');
assert.equal(failed.lastPassedAt, passNow);
assert.equal(failed.reviewStage, 1);

const last = pageMod.applyPassResult(articleAt(passNow, 4), true, passNow + 31 * dayMs);
assert.equal(last.reviewStage, 5);
assert.equal(pageMod.isDueForReview(last.lastPassedAt, last.reviewStage, passNow + 400 * dayMs), false);
assert.equal(pageMod.reviewLabel(last.lastPassedAt, last.reviewStage, passNow + 400 * dayMs), '已通关 · 复习计划已完成');
assert.equal(pageMod.reviewLabel(passNow, 1, passNow + 1000), '已通关 · 3天后复测');

// reconcileArticle：分段方式变化后错句与朗读记录重新归位
const s1 = '春风又绿江南岸。';
const s2 = '明月何时照我还。';
const s3 = '欲穷千里目。';
const s4 = '更上一层楼。';
const base = {
  id: 'a', title: 't', content: [s1, s2, s3, s4].join(' '), pages: [], status: 'PRACTICING', createdAt: 0, updatedAt: 0,
  lang: 'ZH', tag: '', sourceType: '', sourceImagePath: '', archived: false, lastPassedAt: 0, reviewStage: 0,
  sessions: [
    { id: 'old', pageIndex: 1, recognizedText: s1 + s2, accuracy: 100, errorCount: 0 },
    { id: 'new', pageIndex: 1, recognizedText: s1 + s2, accuracy: 100, errorCount: 0, sentenceStartIndex: 2, sentenceCount: 2 }
  ],
  pendingErrors: [
    { sentenceIndex: 2, pageIndex: 0, text: s3, summary: '漏读' },
    { sentenceIndex: 0, pageIndex: 0, text: s1, summary: '漏读' }
  ]
};
const pages2 = pageMod.buildArticlePages(base.content, [], 2);
const fixed = pageMod.reconcileArticle(base, pages2);
assert.equal(fixed.pendingErrors[0].pageIndex, 1);
assert.equal(fixed.pendingErrors[1].pageIndex, 0);
assert.equal(fixed.sessions[0].pageIndex, 0, 'Legacy sessions are relocated by transcript text');
assert.equal(fixed.sessions[1].pageIndex, 1, 'New sessions are relocated by global sentence index');
assert.equal(pageMod.reconcileArticle(fixed, pages2), null, 'Consistent data produces no extra write');
assert.equal(base.pendingErrors[0].pageIndex, 0, 'reconcileArticle must not mutate its input');

// applyEditedContent：编辑后错句按文字重新定位，被改写的错句移除，朗读记录按转写归位
const e1 = '学而时习之。';
const e2 = '不亦说乎。';
const e3 = '有朋自远方来。';
const editBase = {
  id: 'a', title: '旧标题', content: [e1, e2, e3].join(' '), pages: [], status: 'PASSED',
  createdAt: 0, updatedAt: 0, lastPassedAt: 10, reviewStage: 1, lang: 'ZH', tag: 't', sourceType: '',
  sourceImagePath: '', archived: false,
  sessions: [
    { id: 's', pageIndex: 0, recognizedText: e1 + e2, accuracy: 100, errorCount: 0, sentenceStartIndex: 0, sentenceCount: 2 }
  ],
  pendingErrors: [
    { sentenceIndex: 1, pageIndex: 0, text: e2, summary: '误读' },
    { sentenceIndex: 2, pageIndex: 1, text: e3, summary: '漏读', resolved: true }
  ]
};
const inserted = pageMod.applyEditedContent(editBase, [`新句甲。 新句乙。 ${e1} ${e2} ${e3}`], 2, 95, '新标题', 42);
assert.ok(inserted);
assert.equal(inserted.title, '新标题');
assert.equal(inserted.content, `新句甲。 新句乙。 ${e1} ${e2} ${e3}`);
assert.deepEqual(inserted.pendingErrors.map(e => e.sentenceIndex), [3, 4]);
assert.deepEqual(inserted.pendingErrors.map(e => e.pageIndex), [1, 2]);
assert.equal(inserted.sessions[0].sentenceStartIndex, -1);
assert.equal(inserted.sessions[0].pageIndex, 1);
assert.equal(inserted.status, 'PRACTICING', 'New sentences are unread, so the article goes back to practicing');
assert.equal(inserted.lastPassedAt, 10);
assert.equal(inserted.reviewStage, 1);

const removed = pageMod.applyEditedContent(editBase, [e1, '改写后的句子。'], 5, 95, '旧标题', 42);
assert.ok(removed);
assert.equal(removed.pendingErrors.length, 0);
assert.equal(pageMod.applyEditedContent(editBase, ['  ', ''], 5, 95, '旧标题', 42), null);
console.log('   PASSED pagination.uts');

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
  jsonMod.buildDeepSeekToolUrl('https://api.deepseek.com/v1', '/tools/tts'),
  'https://api.deepseek.com/v1/tools/tts'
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

console.log('4) Testing wavChunker.uts (WAV header, pause-aware split, resampler)...');
const wavMod = loadUtsModule('utils/wavChunker.uts');
const header = new Uint8Array(wavMod.buildWavHeader(32000));
assert.equal(header.length, 44);
assert.equal(header[0], 'R'.charCodeAt(0));
assert.equal(header[8], 'W'.charCodeAt(0));
assert.equal(wavMod.readUint32LE(header, 24), 16000, 'Sample rate 16k');
assert.equal(wavMod.readUint16LE(header, 22), 1, 'Mono');
const parsedHeader = wavMod.parseWavHeader(wavMod.buildWavHeader(32000));
assert.equal(parsedHeader.sampleRate, 16000);
assert.equal(parsedHeader.channels, 1);
assert.equal(parsedHeader.bitsPerSample, 16);
assert.equal(parsedHeader.dataOffset, 44);
assert.equal(wavMod.parseWavHeader(new ArrayBuffer(10)), null);

const bps = wavMod.BYTES_PER_SECOND;
const totalSec = 125;
const pcm = new Uint8Array(totalSec * bps);
function fillLoud(fromSec, toSec) {
  let i = fromSec * bps;
  let sampleIndex = 0;
  while (i < toSec * bps) {
    const s = sampleIndex % 2 === 0 ? 8000 : -8000;
    const u = s < 0 ? s + 65536 : s;
    pcm[i] = u & 0xFF;
    pcm[i + 1] = (u >> 8) & 0xFF;
    i += 2;
    sampleIndex++;
  }
}
// 0~104s 有声，104~106s 停顿，106~125s 有声
fillLoud(0, 104);
fillLoud(106, totalSec);
const source = new Uint8Array(wavMod.buildWavHeader(pcm.length));
const srcWav = new Uint8Array(source.length + pcm.length);
srcWav.set(source, 0);
srcWav.set(pcm, source.length);
const srcBuf = srcWav.buffer;
const chunks = wavMod.splitWavByPause(srcBuf);
assert.equal(chunks.length, 2);
// 切点落在 104s 的停顿处，而不是固定的 110s
assert.equal(chunks[0].byteLength - 44, 104 * bps);
assert.equal(chunks[1].byteLength - 44, 21 * bps);
assert.equal(wavMod.wavDurationSeconds(chunks[0]), 104);
// 不超过上限的录音不会被切分
const shortWav = wavMod.buildWavHeader(bps);
const shortPcm = new Uint8Array(bps);
const shortFull = new Uint8Array(shortWav.byteLength + bps);
shortFull.set(new Uint8Array(shortWav), 0);
assert.equal(wavMod.splitWavByPause(shortFull.buffer).length, 1);

// 重采样（PcmResampler 的行为）：下采样取偶数位、上采样线性插值、不能整除时尾部保持最后一帧
const toArr = arr => Array.from(arr);
assert.deepEqual(toArr(wavMod.resamplePcm(Int16Array.from([0, 1, 2, 3, 4, 5, 6, 7, 8, 9]), 32000, 16000)), [0, 2, 4, 6, 8]);
assert.deepEqual(toArr(wavMod.resamplePcm(Int16Array.from([0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120]), 48000, 16000)), [0, 30, 60, 90, 120]);
assert.deepEqual(toArr(wavMod.resamplePcm(Int16Array.from([0, 10, 20, 30]), 8000, 16000)), [0, 5, 10, 15, 20, 25, 30, 30]);
assert.deepEqual(toArr(wavMod.resamplePcm(Int16Array.from([1, 2, 3]), 16000, 16000)), [1, 2, 3]);

// 任意 WAV → 16k 单声道：48kHz 立体声 1 秒（左 1000 / 右 3000）→ 16000 个 2000
const stereoWav = new ArrayBuffer(44 + 48000 * 2 * 2);
const stereoView = new Uint8Array(stereoWav);
stereoView.set(new Uint8Array(wavMod.buildWavHeader(48000 * 4)), 0);
wavMod.writeUint32LE(stereoView, 24, 48000);
wavMod.writeUint32LE(stereoView, 28, 48000 * 4);
wavMod.writeUint16LE(stereoView, 22, 2);
const stereoSamples = new Int16Array(stereoWav, 44, 96000);
for (let i = 0; i < 48000; i++) {
  stereoSamples[i * 2] = 1000;
  stereoSamples[i * 2 + 1] = 3000;
}
const decoded = wavMod.decodeWavTo16k(stereoWav);
assert.ok(decoded);
assert.equal(decoded.wav.byteLength, 44 + 16000 * 2);
assert.equal(decoded.durationMs, 1000);
assert.equal(decoded.truncated, false);
assert.equal(decoded.sourceRate, 48000);
assert.equal(decoded.sourceChannels, 2);
const decodedSamples = new Int16Array(decoded.wav, 44, 16000);
assert.ok(Array.from(decodedSamples).every(v => v === 2000), 'Channels are averaged');
assert.equal(wavMod.decodeWavTo16k(new ArrayBuffer(20)), null);
// 截断：只转写前 maxSeconds 秒
const truncated = wavMod.decodeWavTo16k(decoded.wav, 1);
assert.equal(truncated.truncated, false);
assert.equal(wavMod.decodeWavTo16k(wavMod.decodeWavTo16k(stereoWav).wav, 0.5).truncated, true);
console.log('   PASSED wavChunker.uts');

console.log('5) Testing recitationLibrary.uts (pack integrity, search, filters, segments, import, transcript cleanup)...');
const packSource = fs.readFileSync(path.join(ROOT, '..', 'content', 'recitation', 'recitation_pack.json'));
const packCopy = fs.readFileSync(path.join(ROOT, 'static', 'recitation', 'recitation_pack.json'));
assert.ok(packSource.equals(packCopy), 'static/recitation/recitation_pack.json must be byte-identical to content/recitation/recitation_pack.json');
const pack = JSON.parse(packCopy.toString('utf8'));
assert.equal(pack.schemaVersion, 1);
assert.equal(pack.items.length, 1297);
assert.equal(pack.items.filter(it => it.lang === 'ZH').length, 1253);
assert.equal(pack.items.filter(it => it.lang === 'EN').length, 44);
assert.deepEqual(pack.counts, { 小学: 109, 初中: 121, 高中: 83, 课外: 940, 英语: 44 });
assert.ok(pack.attribution.zh.includes('chinese-language-k12'));
assert.ok(pack.attribution.en.includes('Project Gutenberg'));
assert.ok(pack.items.every(it => typeof it.source === 'string' && it.source.length > 0), 'Every item must carry its own source note');
assert.equal(pack.items.filter(it => it.volume === '现代散文').length, 13);
assert.equal(pack.items.filter(it => it.volume === '名著选读').length, 15);
assert.equal(pack.items.filter(it => it.volume === '作文范文').length, 25);
const byId = id => pack.items.find(it => it.id === id);
assert.ok(byId('zh:modern:beijing').source.includes('维基文库'));
assert.ok(byId('zh:essay:wode-mama').source.includes('读伴原创'));
assert.ok(byId('zh:essay:wode-mama').source.includes('CC0'));
assert.ok(byId('en:moby-dick-opening').source.includes('Project Gutenberg'));

const lib = loadUtsModule('utils/recitationLibrary.uts', { mergeSegmentsContent: pageMod.mergeSegmentsContent });

// toSegments：按空行分段，长诗节均分
assert.deepEqual(lib.toSegments('A\nB\n\nC\nD'), ['A\nB', 'C\nD']);
assert.deepEqual(lib.toSegments('  A  \n B '), ['A\nB']);
const sonnet = Array.from({ length: 14 }, (_, i) => `line ${i + 1}`).join('\n');
assert.deepEqual(lib.toSegments(sonnet, 5).map(s => s.split('\n').length), [5, 5, 4]);
const six = Array.from({ length: 6 }, (_, i) => `v${i + 1}`).join('\n');
assert.deepEqual(lib.toSegments(six, 5), ['v1\nv2\nv3', 'v4\nv5\nv6']);
const eight = Array.from({ length: 8 }, (_, i) => `w${i + 1}`).join('\n');
assert.deepEqual(lib.toSegments(eight, 5).map(s => s.split('\n').length), [4, 4]);
assert.deepEqual(lib.toSegments(Array.from({ length: 10 }, (_, i) => `${i + 1}`).join('\n'), 3).map(s => s.split('\n').length), [3, 3, 2, 2]);
assert.deepEqual(lib.toSegments('a\nb\nc\nd\ne\nf\n\ng\nh', 10), ['a\nb\nc\nd\ne\nf', 'g\nh']);
assert.deepEqual(lib.toSegments('  \n\n  '), []);

// 导入：标题、标签、保留诗行换行；课标只背名句的篇目可以只导入名句
const jingye = byId('zh:jingyesi');
const jingyeArticle = lib.toArticle(jingye, 42);
assert.equal(jingyeArticle.title, '《静夜思》·李白');
assert.equal(jingyeArticle.tag, '小学·一年级下册');
assert.equal(jingyeArticle.lang, 'ZH');
assert.equal(jingyeArticle.sourceType, lib.SOURCE_BUILT_IN);
assert.equal(jingyeArticle.status, 'NEW');
assert.equal(jingyeArticle.pages.length, 1);
assert.ok(jingyeArticle.content.includes('\n'));
const jingyeBlocks = pageMod.buildArticlePages(jingyeArticle.content, jingyeArticle.pages, 5);
assert.equal(jingyeBlocks.length, 1);
assert.equal(jingyeBlocks[0].text, jingyeArticle.content, 'Single-segment poem keeps line breaks');
assert.equal(jingyeBlocks[0].sentences.length, 2);

const yueyang = byId('zh:yueyanglouji');
assert.equal(yueyang.recite, 'section');
const keyOnly = lib.toArticle(yueyang, 43, true);
assert.equal(keyOnly.title, '《岳阳楼记》名句·范仲淹');
assert.equal(keyOnly.tag, '初中·九年级上册');
assert.deepEqual(keyOnly.pages, yueyang.keyLines);
assert.ok(lib.countChars(keyOnly.content) < lib.countChars(yueyang.text));
const fullText = lib.toArticle(yueyang, 44);
assert.equal(fullText.title, '《岳阳楼记》·范仲淹');
assert.equal(fullText.pages.length, 5);

const sonnetItem = byId('en:sonnet-18');
const enArticle = lib.toArticle(sonnetItem, 45);
assert.equal(enArticle.lang, 'EN');
assert.equal(enArticle.tag, '英语·基础');
assert.ok(enArticle.title.startsWith('Sonnet 18: '));
assert.ok(enArticle.title.endsWith('· William Shakespeare'));
assert.equal(enArticle.pages.length, 3);
const enBlocks = pageMod.buildArticlePages(enArticle.content, enArticle.pages, 5);
assert.equal(enBlocks.length, 3);
assert.equal(enArticle.pages[0], enBlocks[0].text);

// 搜索：标题、作者、开头，忽略标点与大小写
const items = pack.items;
const byAuthor = lib.search(items, '李白');
assert.ok(byAuthor.length > 0);
assert.ok(byAuthor.every(it => it.author.includes('李白') || it.title.includes('李白')));
assert.ok(byAuthor.some(it => it.id === 'zh:jingyesi'));
assert.ok(lib.search(items, '床前明月光').some(it => it.id === 'zh:jingyesi'));
assert.ok(lib.search(items, "SUMMER'S DAY").some(it => it.id === 'en:sonnet-18'));
assert.deepEqual(lib.search(items, '李 白').map(it => it.id), lib.search(items, '李白').map(it => it.id));
assert.equal(lib.search(items, '   ').length, items.length);
assert.equal(lib.search(items, '不存在的篇目xyz').length, 0);

// 筛选：学段、年级、册次、我的文库标签
assert.deepEqual(lib.subFilters(items, '小学'), ['一年级', '二年级', '三年级', '四年级', '五年级', '六年级']);
assert.deepEqual(lib.subFilters(items, '英语'), ['基础', '进阶']);
assert.deepEqual(lib.subFilters(items, '高中'), ['必修上册', '必修下册', '选择性必修上册', '选择性必修中册', '选择性必修下册', '选修（2026起默写）']);
assert.deepEqual(lib.subFilters(items, '课外'), ['现代散文', '名著选读', '作文范文', '诗经楚辞', '汉魏六朝', '唐诗', '宋词', '元曲', '明清诗文']);
const senior = lib.filter(items, '高中');
const seniorRanks = senior.map(it => lib.volumeRank(it.volume));
assert.deepEqual(seniorRanks, [...seniorRanks].sort((a, b) => a - b));
const primary = lib.filter(items, '小学');
for (let i = 0; i < primary.length - 1; i++) {
  const a = primary[i];
  const b = primary[i + 1];
  assert.ok(a.level < b.level || (a.level === b.level && lib.volumeRank(a.volume) <= lib.volumeRank(b.volume)));
}
assert.deepEqual(
  ['七年级下册', '七年级上册课外诵读', '七年级下册课外诵读', '七年级上册'].sort((a, b) => lib.volumeRank(a) - lib.volumeRank(b)),
  ['七年级上册', '七年级上册课外诵读', '七年级下册', '七年级下册课外诵读']
);
// 全部学段时保持数据包顺序
assert.deepEqual(lib.filter(items, ''), items);
const grade3 = lib.filter(items, '小学', '三年级');
assert.ok(grade3.length > 0);
assert.ok(grade3.every(it => it.stage === '小学' && it.level === 3));
const advanced = lib.filter(items, '英语', '进阶');
assert.equal(advanced.length, 16);
assert.ok(advanced.every(it => it.volume === '进阶' && it.level === 2));
assert.equal(lib.filter(items, '课外').length, 940);
assert.equal(lib.filter(items, '课外', '现代散文').length, 13);
assert.equal(lib.filter(items, '课外', '名著选读').length, 15);
assert.equal(lib.filter(items, '课外', '作文范文').length, 25);
assert.equal(lib.filter(items, '').length, 1297);
// 课内外延篇目导入后的标题与标签
const beijingArticle = lib.toArticle(byId('zh:modern:beijing'), 46);
assert.equal(beijingArticle.title, '《背影》·朱自清');
assert.equal(beijingArticle.tag, '课外拓展');
const essayArticle = lib.toArticle(byId('zh:essay:wode-mama'), 47);
assert.equal(essayArticle.title, '《我的妈妈》·读伴原创');
assert.equal(essayArticle.tag, '课外拓展');

const personal = [
  { id: '1', title: 'Unit 1 Hello', lang: 'EN', tag: 'Our World 3上', text: 'Hello!\n\nHi!', sourceType: '音频转写', createdAt: 0, updatedAt: 0 },
  { id: '2', title: 'Lesson 3', lang: 'ZH', tag: '', text: '课文', sourceType: '手动录入', createdAt: 0, updatedAt: 0 }
].map(it => lib.toRecitationItem(it));
assert.deepEqual(lib.subFilters(personal, lib.STAGE_PERSONAL), ['Our World 3上', '我的文库']);
assert.equal(lib.filter(personal, lib.STAGE_PERSONAL, 'Our World 3上').length, 1);
assert.equal(lib.filter(personal, lib.STAGE_PERSONAL, '我的文库').length, 1);
assert.equal(personal[0].stage, '我的文库');

// 我的文库条目转换
const libItem = lib.toLibraryItem(' Unit 1 Hello ', 'EN', ' Our World 3上 ', '  Hello! \n\n\n\n Hi!  \n', lib.SOURCE_AUDIO, 7);
assert.equal(libItem.title, 'Unit 1 Hello');
assert.equal(libItem.tag, 'Our World 3上');
assert.equal(libItem.text, 'Hello!\n\nHi!');
assert.equal(libItem.id, 'lib_7');
const entry = lib.toRecitationItem(libItem);
assert.equal(entry.id, 'lib:lib_7');
const entryArticle = lib.toArticle(entry, 9, false, lib.SOURCE_PERSONAL);
assert.equal(entryArticle.title, 'Unit 1 Hello');
assert.equal(entryArticle.tag, 'Our World 3上');
assert.equal(entryArticle.sourceType, lib.SOURCE_PERSONAL);
assert.deepEqual(entryArticle.pages, ['Hello!', 'Hi!']);

// 转写清理：只去掉汉字之间的空格
assert.equal(lib.cleanTranscript('  床前明月光 疑是地上霜。 \n\n\n\n Hello world 你好 世界 \n'), '床前明月光疑是地上霜。\n\nHello world 你好世界');
assert.equal(lib.cleanTranscript("Let's go.  Let's go."), "Let's go.  Let's go.");
assert.equal(lib.cleanTranscript(' \n\n '), '');
assert.equal(lib.cleanTranscript('I love 阅读 and 阅读'), 'I love 阅读 and 阅读');

// 编辑后保存的单段文章也会存成显式分段，诗行换行得以保留
const editedPoem = pageMod.applyEditedContent(
  jingyeArticle, ['床前明月光，疑是地上霜。\n举头望明月，低头思故乡。'], 5, 95, '静夜思', 2
);
assert.ok(editedPoem);
assert.equal(editedPoem.pages.length, 1);
assert.equal(editedPoem.title, '静夜思');
assert.ok(pageMod.buildArticlePages(editedPoem.content, editedPoem.pages, 5)[0].text.includes('\n'));
console.log('   PASSED recitationLibrary.uts');

console.log('6) Testing homeAgenda.uts (today tasks, summary, verdict, error helpers)...');
const agenda = loadUtsModule('utils/homeAgenda.uts', {
  buildArticlePages: pageMod.buildArticlePages,
  computeSegmentProgressList: pageMod.computeSegmentProgressList,
  isDueForReview: pageMod.isDueForReview,
  isReviewGraduated: pageMod.isReviewGraduated,
  estimateReadingSeconds: pageMod.estimateReadingSeconds
});
const defaultSettings = {
  passThreshold: 95, sentencesPerPage: 5, listPageSize: 10, routeAsr: 'deepseek', routeOcr: 'deepseek',
  routeVision: 'deepseek', routeText: 'deepseek', ttsMode: 'deepseek', ttsVoice: 'stella', homophoneTolerance: true,
  updateProxyUrl: '', onboardingDone: false, readingFontSize: 20,
  deepseek: {}, zhipu: {}, custom: {}
};
const mkArticle = (id, status = 'PRACTICING', lastPassedAt = 0, stage = 0, updatedAt = 0, archived = false, errors = 0) => ({
  id,
  title: `《${id}》`,
  content: '床前明月光，疑是地上霜。\n\n举头望明月，低头思故乡。',
  pages: ['床前明月光，疑是地上霜。', '举头望明月，低头思故乡。'],
  status, archived, createdAt: 0, updatedAt, lastPassedAt, reviewStage: stage,
  sessions: [],
  pendingErrors: Array.from({ length: errors }, (_, it) => ({
    sentenceIndex: it, pageIndex: 0, text: '床前明月光，疑是地上霜。', summary: '漏读「明月」', resolved: false
  }))
});

const agendaNow = agenda.startOfDay(1_800_000_000_000) + 12 * 3600 * 1000;
const dueTask = mkArticle('due', 'PASSED', agendaNow - 2 * dayMs, 0, 1);
const doneToday = mkArticle('today', 'PASSED', agendaNow - 3600 * 1000, 0, 5);
const practicing = mkArticle('new', 'PRACTICING', 0, 0, 9);
const resting = mkArticle('rest', 'PASSED', agendaNow - 10 * dayMs, 3, 3);
const archived = mkArticle('arch', 'PRACTICING', 0, 0, 100, true);
const tasks = agenda.todayTasks([practicing, archived, resting, doneToday, dueTask], defaultSettings, agendaNow);
assert.deepEqual(tasks.map(t => t.article.id), ['due', 'new', 'today']);
assert.deepEqual(tasks.map(t => t.doneToday), [false, false, true]);
assert.equal(tasks[0].reviewDue, true);
assert.equal(tasks[1].reviewDue, false);
assert.ok(tasks.every(t => t.minutes >= 1));
assert.equal(agenda.todayTasks([doneToday], defaultSettings, agendaNow)[0].doneToday, true);
assert.equal(agenda.todayTasks([resting, archived], defaultSettings, agendaNow).length, 0);
assert.equal(agenda.todayCardTitle(tasks), '继续背《due》');
assert.equal(agenda.todayCardTitle([]), '今天没有要背的');
assert.equal(agenda.todayCardTitle([doneToday].map(a => agenda.todayTasks([a], defaultSettings, agendaNow)[0])), '今天的任务都完成啦');

assert.equal(agenda.taskSubtitle(mkArticle('e', 'PRACTICING', 0, 0, 0, false, 2), defaultSettings, 1), '还有 2 句没读准，大约 1 分钟');
assert.equal(agenda.taskSubtitle(mkArticle('s'), defaultSettings, 1), '还差 2 段，大约 1 分钟');
// 到期复习的任务不说「还差几段」
assert.equal(agenda.taskSubtitle(mkArticle('s'), defaultSettings, 1, true), '今天复习一遍，大约 1 分钟');
assert.equal(agenda.taskSubtitle(mkArticle('s'), defaultSettings, 1, false), '还差 2 段，大约 1 分钟');
assert.equal(agenda.displayTitle(mkArticle('静夜思')), '继续背《静夜思》');
const bare = mkArticle('静夜思');
bare.title = 'Sonnet 18';
assert.equal(agenda.displayTitle(bare), '继续背「Sonnet 18」');

// 是不是诗：不止一行且每行不超过 40 字（V14ExperienceTest.isVerse_centresShortLinesButNotProse）
assert.equal(agenda.isVerse('床前明月光，疑是地上霜。\n举头望明月，低头思故乡。'), true);
assert.equal(agenda.isVerse("Shall I compare thee to a summer's day?\nThou art more lovely and more temperate:"), true);
// 只有一行的不算诗；有一行很长的散文靠左
assert.equal(agenda.isVerse('只有一句。'), false);
assert.equal(agenda.isVerse('短句。\n' + '很长'.repeat(30) + '。'), false);
assert.equal(agenda.isVerse('床前明月光，疑是地上霜。\r\n举头望明月，低头思故乡。'), true, 'CRLF line endings count as separate lines');
assert.equal(agenda.isVerse('   \n\n'), false, 'Blank lines do not make a poem');

// 遮盖：按钮文案和显示状态严格对应（V14ExperienceTest.maskAction_cyclesThroughThreeStates）
const maskLine = '举头望明月，低头思故乡。';
const BLANK = agenda.BLANK_CHAR;
assert.equal(BLANK, '▁');
assert.equal(agenda.maskedSentence(maskLine, 0), maskLine);
// 全遮：和原句等长的填空线；过短的句子也至少留 6 格，过长的最多 24 格
assert.equal(agenda.maskedSentence(maskLine, 1), BLANK.repeat(maskLine.length));
assert.equal(agenda.maskedSentence('鹅。', 1), BLANK.repeat(6));
assert.equal(agenda.maskedSentence('长'.repeat(60), 1), BLANK.repeat(24));
// 首字提示：前两个字 + 填空线（至少 4 格）
assert.equal(agenda.maskedSentence(maskLine, 2), '举头 ' + BLANK.repeat(maskLine.length - 2));
assert.equal(agenda.maskedSentence('鹅。', 2), '鹅。 ' + BLANK.repeat(4));
assert.equal(agenda.maskedSentence(maskLine, 4), agenda.maskedSentence(maskLine, 1));
assert.equal(agenda.maskedSentence(maskLine, 5), agenda.maskedSentence(maskLine, 2));
assert.equal(agenda.maskedSentence(maskLine, 3), maskLine);
assert.equal(agenda.maskedSentence(maskLine, 1).includes('█'), false, 'Masked text must not use solid blocks');

// 今日任务卡：进度条已完成的排在前面、最多 3 条；副标题随任务状态变化
const agendaNow2 = agenda.startOfDay(1_800_000_000_000) + 12 * 3600 * 1000;
const dueTask2 = mkArticle('due', 'PASSED', agendaNow2 - 2 * dayMs, 0, 1);
const doneA = mkArticle('doneA', 'PASSED', agendaNow2 - 3600 * 1000, 0, 5);
const doneB = mkArticle('doneB', 'PASSED', agendaNow2 - 3600 * 1000, 0, 6);
const undoneA = mkArticle('undoneA', 'PRACTICING', 0, 0, 9);
const undoneB = mkArticle('undoneB', 'PRACTICING', 0, 0, 8);
const mixedTasks = agenda.todayTasks([undoneA, undoneB, doneA, doneB, dueTask2], defaultSettings, agendaNow2);
// 任务列表本身的顺序不变：到期复习在前；其余按 updatedAt 从新到旧（doneB 比 doneA 新）
assert.deepEqual(mixedTasks.map(t => t.article.id), ['due', 'undoneA', 'undoneB', 'doneB', 'doneA'], 'Task order itself is unchanged');
// 进度条只调整画的位置：已完成的排在前面，最多 3 条，同组内保持任务列表的顺序
assert.deepEqual(agenda.progressBarTasks(mixedTasks).map(t => t.article.id), ['doneB', 'doneA', 'due'], 'Bars: finished first, at most 3');
assert.deepEqual(agenda.progressBarTasks(mixedTasks.slice(0, 2)).map(t => t.article.id), ['due', 'undoneA']);
assert.equal(agenda.todayCardSubtitle([dueTask2, undoneA].map(a => agenda.todayTasks([a], defaultSettings, agendaNow2)[0]), defaultSettings), '今天复习一遍，大约 1 分钟');
assert.equal(agenda.todayCardTitle(mixedTasks), '继续背《due》');
assert.equal(agenda.todayCardSubtitle(mixedTasks, defaultSettings), '今天复习一遍，大约 1 分钟');
const allDoneTasks = agenda.todayTasks([doneA, doneB], defaultSettings, agendaNow2);
assert.equal(agenda.todayCardTitle(allDoneTasks), '今天的任务都完成啦');
assert.equal(agenda.todayCardSubtitle(allDoneTasks, defaultSettings), '明天再来复习一遍，会记得更牢');
assert.equal(agenda.focusTask(allDoneTasks), null);
assert.equal(agenda.todayCardSubtitle([], defaultSettings), '从背诵库挑一篇，或者让爸爸妈妈加一篇');

const summaryNow = 1_800_000_000_000;
assert.equal(agenda.summarize(mkArticle('a', 'PRACTICING', 0, 0, 0, true), defaultSettings, summaryNow).state, 'archived');
const dueSummary = agenda.summarize(mkArticle('b', 'PASSED', summaryNow - 2 * dayMs), defaultSettings, summaryNow);
assert.equal(dueSummary.state, 'review');
assert.equal(dueSummary.primary, '今日复习');
const passedSummary = agenda.summarize(mkArticle('c', 'PASSED', summaryNow - 3600 * 1000, 1), defaultSettings, summaryNow);
assert.equal(passedSummary.state, 'passed');
assert.equal(passedSummary.caption, '3 天后再复习');
assert.equal(agenda.summarize(mkArticle('c', 'PASSED', summaryNow - 3600 * 1000, 5), defaultSettings, summaryNow).caption, '复习计划已完成');
const practicingSummary = agenda.summarize(mkArticle('d', 'PRACTICING', 0, 0, 0, false, 2), defaultSettings, summaryNow);
assert.equal(practicingSummary.state, 'practice');
assert.equal(practicingSummary.primary, '已过 0/2 段');
assert.equal(practicingSummary.caption, '待练 2 句');
assert.equal(practicingSummary.totalSegs, 2);

assert.equal(agenda.verdict(96, 95, 0, 1).passed, true);
assert.equal(agenda.verdict(96, 95, 0, 1).title, '过关啦！');
assert.equal(agenda.verdict(96, 95, 0, 1).subtitle, '读得很准');
assert.equal(agenda.verdict(96, 95, 0, 3).subtitle, '第 3 次就背下来了');
const missing = agenda.verdict(96, 95, 2, 1);
assert.equal(missing.passed, false);
assert.equal(missing.title, '还差 2 句');
assert.equal(agenda.verdict(80, 95, 0, 1).title, '再读一次会更好');

assert.equal(agenda.errorKind('漏读「merely」'), '漏读');
assert.equal(agenda.errorKind('误读「汤 → 荡」 · 误读「阴 → 阳」'), '读错');
assert.equal(agenda.errorKind('多读「the」'), '多读');
assert.equal(agenda.errorKind('验证通过（含 2 处同音转写自动放行）'), '读得不准');
assert.equal(agenda.errorCount('漏读「merely」'), 1);
assert.equal(agenda.errorCount('误读「汤 → 荡」 · 误读「阴 → 阳」'), 2);
assert.equal(agenda.errorCount('漏读「a」 等5处'), 5);
assert.equal(agenda.errorCount('家长确认读对了'), 1);
assert.deepEqual(agenda.expectedTokens('漏读「merely」'), ['merely']);
assert.deepEqual(agenda.expectedTokens('误读「汤 → 荡」 · 误读「阴 → 阳」'), ['汤', '阴']);
assert.equal(agenda.maskActionLabel(0), '遮住原文');
assert.equal(agenda.maskActionLabel(1), '看首字');
assert.equal(agenda.maskActionLabel(2), '看原文');
assert.equal(agenda.maskActionLabel(3), '遮住原文');
console.log('   PASSED homeAgenda.uts');

console.log('7) Testing storage.uts (v1.4 settings defaults, old-backup compatibility, library items)...');
/** UTSJSONObject 的最小替身：让 storage.uts 里的解析逻辑能在 Node 里跑 */
class FakeJSONObject {
  constructor(obj) {
    for (const key of Object.keys(obj)) {
      const v = obj[key];
      if (Array.isArray(v)) {
        this[key] = v.map(x => (x !== null && typeof x === 'object' && !Array.isArray(x)) ? new FakeJSONObject(x) : x);
      } else {
        this[key] = v !== null && typeof v === 'object' ? new FakeJSONObject(v) : v;
      }
    }
  }
  getString(k, d) { const v = this[k]; return typeof v === 'string' ? v : (d === undefined ? null : d); }
  getNumber(k, d) { const v = this[k]; return typeof v === 'number' ? v : (d === undefined ? null : d); }
  getBoolean(k, d) { const v = this[k]; return typeof v === 'boolean' ? v : (d === undefined ? null : d); }
  getJSON(k, d) { const v = this[k]; return v instanceof FakeJSONObject ? v : (d === undefined ? null : d); }
  getArray(k, d) { const v = this[k]; return Array.isArray(v) ? v : (d === undefined ? null : d); }
  get(k) { return this[k] === undefined ? null : this[k]; }
}
const deepJsonParse = text => {
  const v = JSON.parse(text);
  if (Array.isArray(v)) return v.map(x => (x !== null && typeof x === 'object' && !Array.isArray(x)) ? new FakeJSONObject(x) : x);
  return v !== null && typeof v === 'object' ? new FakeJSONObject(v) : v;
};
const memStore = new Map();
const uniStub = {
  getStorageSync: k => (memStore.has(k) ? memStore.get(k) : ''),
  setStorageSync: (k, v) => memStore.set(k, v),
  setStorage: o => { memStore.set(o.key, o.data); o.success && o.success({}); }
};
const storageMod = loadUtsModule('services/storage.uts', {
  uni: uniStub,
  UTSJSONObject: FakeJSONObject,
  JSON: { parse: deepJsonParse, stringify: (v, a, b) => JSON.stringify(v, a, b) }
});
const fresh = storageMod.createDefaultSettings();
assert.equal(fresh.onboardingDone, false, 'Fresh install has not finished onboarding');
assert.equal(fresh.readingFontSize, 20);
assert.equal(fresh.homophoneTolerance, true);
assert.equal(fresh.ttsVoice, 'stella');

const fromEmpty = storageMod.parseSettingsJson(new FakeJSONObject({}));
assert.equal(fromEmpty.onboardingDone, false);
assert.equal(fromEmpty.readingFontSize, 20);
assert.equal(fromEmpty.passThreshold, 95);
assert.equal(fromEmpty.deepseek.textModel, 'deepseek-chat');
// v1.3.7 的备份没有新字段：按默认值补上，其余设置原样保留
const oldBackup = storageMod.parseSettingsJson(new FakeJSONObject({ sentencesPerPage: 6, passThreshold: 90, zhipu: { apiKey: 'z', textModel: 'glm-x', visionModel: 'glm-v' } }));
assert.equal(oldBackup.sentencesPerPage, 6);
assert.equal(oldBackup.passThreshold, 90);
assert.equal(oldBackup.onboardingDone, false);
assert.equal(oldBackup.readingFontSize, 20);
assert.equal(oldBackup.zhipu.apiKey, 'z');
assert.equal(oldBackup.zhipu.textModel, 'glm-x');
assert.equal(oldBackup.zhipu.visionModel, 'glm-v');
// 超出范围的字号会被收回 16–32
assert.equal(storageMod.parseSettingsJson(new FakeJSONObject({ readingFontSize: 99 })).readingFontSize, 32);

storageMod.ensureInitialized();
assert.equal(storageMod.loadArticles().length, 0, 'Fresh install starts without sample articles');
assert.equal(storageMod.loadHomeworks().length, 0);
assert.equal(storageMod.loadLibraryItems().length, 0);
assert.equal(storageMod.isOnboardingNeeded(), true, 'Onboarding shows on a fresh install');
storageMod.markOnboardingDone();
assert.equal(storageMod.isOnboardingNeeded(), false);
assert.equal(storageMod.loadSettings().onboardingDone, true);

// 三端互通的备份：缺字段按默认值补齐
const foreignBackup = JSON.stringify({
  version: '1.0.0',
  articles: [{
    id: 'art_1', title: '《静夜思》', content: '床前明月光', createdAt: 1, updatedAt: 2,
    sessions: [{ id: 's1', articleId: 'art_1', createdAt: 1, createdAtLabel: 'x', mode: '背诵', recognizedText: '床前', accuracy: 90, errorCount: 1 }],
    pendingErrors: [{ sentenceIndex: 0, text: '床前明月光', summary: '漏读「明月」' }]
  }],
  homeworks: [],
  libraryItems: [{ id: 'lib_1', title: 'Unit 1', text: 'Hello', createdAt: 1, updatedAt: 1 }],
  settings: { sentencesPerPage: 4, onboardingDone: true, readingFontSize: 26, deepseek: { apiKey: 'k', textModel: 'deepseek-chat', visionModel: 'deepseek-flash' } }
});
assert.equal(storageMod.importAllLocalDataJson(foreignBackup), true);
const importedArticles = storageMod.loadArticles();
assert.equal(importedArticles.length, 1);
assert.equal(importedArticles[0].pages.length, 0);
assert.equal(importedArticles[0].archived, false);
assert.equal(importedArticles[0].status, 'NEW');
assert.equal(importedArticles[0].sessions[0].sentenceStartIndex, -1, 'Legacy sessions carry no sentence index');
assert.equal(importedArticles[0].pendingErrors[0].lastAudioPath, '');
assert.equal(storageMod.loadLibraryItems()[0].title, 'Unit 1');
assert.equal(storageMod.loadSettings().readingFontSize, 26);
assert.equal(storageMod.loadSettings().sentencesPerPage, 4);
assert.equal(storageMod.loadSettings().onboardingDone, true);
assert.equal(storageMod.loadSettings().zhipu.textModel, 'glm-4.7', 'Missing profiles fall back to defaults');
const exported = JSON.parse(storageMod.exportAllLocalDataJson());
assert.equal(exported.version, '1.0.0');
assert.equal(exported.articles.length, 1);
assert.equal(exported.libraryItems.length, 1);
assert.equal(exported.settings.readingFontSize, 26);
storageMod.upsertLibraryItem({ id: 'lib_2', title: 'B', lang: 'ZH', tag: '', text: 'b', sourceType: '', createdAt: 1, updatedAt: 1 });
assert.equal(storageMod.loadLibraryItems().length, 2);
storageMod.deleteLibraryItemById('lib_2');
assert.equal(storageMod.loadLibraryItems().length, 1);
assert.equal(storageMod.importAllLocalDataJson('not json'), false);
console.log('   PASSED storage.uts');

console.log('8) Validating uni-app x manifest.json, pages.json, TabBar PNGs & ArcoIcon SVGs...');
const manifest = JSON.parse(fs.readFileSync(path.join(ROOT, 'manifest.json'), 'utf8'));
assert.ok(manifest['uni-app-x'] !== undefined, 'manifest.json must declare uni-app-x');
assert.equal(manifest.versionName, '1.4.0', 'manifest versionName must be 1.4.0');
assert.equal(String(manifest.versionCode), '140', 'manifest versionCode must be 140');
const perms = manifest['app-android'].distribute.permissions.join('\n');
assert.ok(perms.includes('CAMERA') && perms.includes('RECORD_AUDIO'), 'Missing camera/record permissions');
const pkg = JSON.parse(fs.readFileSync(path.join(ROOT, 'package.json'), 'utf8'));
assert.equal(pkg.version, '1.4.0', 'package.json version must be 1.4.0');

const pagesJson = JSON.parse(fs.readFileSync(path.join(ROOT, 'pages.json'), 'utf8'));
for (const p of pagesJson.pages) {
  const uvuePath = path.join(ROOT, `${p.path}.uvue`);
  assert.ok(fs.existsSync(uvuePath), `Missing page file: ${p.path}.uvue`);
}
for (const tab of pagesJson.tabBar.list) {
  assert.ok(fs.existsSync(path.join(ROOT, tab.iconPath)), `Missing tab icon: ${tab.iconPath}`);
  assert.ok(fs.existsSync(path.join(ROOT, tab.selectedIconPath)), `Missing selected tab icon: ${tab.selectedIconPath}`);
}
assert.deepEqual(pagesJson.tabBar.list.map(t => t.text), ['今日', '作业检查', '复习本'], 'Bottom tabs are exactly the three child-facing tabs');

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

// 界面文案里不能出现技术词（规格第 5 节）
const bannedCopy = [
  'POST /v1', 'PCM', 'text_recognition', 'rich_layout', '销项', '复读验证', '待复读', '引擎通道', '重算 Diff',
  'OCR', 'ASR', 'deepseek-flash', 'deepseek-chat', 'Coding Plan', '模型设置', '录文'
];
for (const file of uvueFiles) {
  const txt = fs.readFileSync(file, 'utf8');
  const template = txt.match(/<template>([\s\S]*?)<\/template>/);
  const script = txt.match(/<script[^>]*>([\s\S]*?)<\/script>/);
  for (const banned of bannedCopy) {
    if (template) assert.ok(!template[1].includes(banned), `User-visible copy "${banned}" found in template of ${path.relative(ROOT, file)}`);
    // 脚本里的中文字符串是弹窗 / 提示文案，同样不能有技术词
    if (script) {
      for (const m of script[1].matchAll(/['"`]([^'"`\n]*[\u4e00-\u9fff][^'"`\n]*)['"`]/g)) {
        assert.ok(!m[1].includes(banned), `User-visible copy "${banned}" found in string "${m[1]}" of ${path.relative(ROOT, file)}`);
      }
    }
  }
}
console.log(`   PASSED manifest, pages (${pagesJson.pages.length}), TabBar PNGs (${pagesJson.tabBar.list.length * 2}), and ${uvueFiles.length} .uvue files!`);
console.log('\nALL READCRAFT UNI-APP X TESTS PASSED!');
