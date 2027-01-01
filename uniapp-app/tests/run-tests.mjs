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
  for (let i = 0; i < params.length; i++) {
    const ch = params[i];
    // 箭头函数类型里的 => 不是尖括号：`mutator: (t: T) => T, next: string` 不能把后面的参数吞掉
    if (ch === '=' && params[i + 1] === '>') { cur += '=>'; i++; continue; }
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

/**
 * 同 stripParamType，但认得参数类型里的尖括号和箭头函数：
 * `mutator: (task: PdfImportTask) => PdfImportTask` → `mutator`（`=>` 的等号不是默认值）。
 */
function stripParamTypeDeep(p) {
  let depth = 0;
  let colon = -1;
  let eq = -1;
  for (let i = 0; i < p.length; i++) {
    const ch = p[i];
    if (ch === '(' || ch === '[' || ch === '{' || ch === '<') depth++;
    else if (ch === ')' || ch === ']' || ch === '}' || ch === '>') depth--;
    else if (ch === '=' && p[i + 1] === '>') { i++; continue; }
    else if (ch === ':' && depth === 0 && colon < 0) colon = i;
    else if (ch === '=' && depth === 0 && eq < 0) eq = i;
  }
  if (colon < 0) return p.trim();
  const name = p.slice(0, colon).trim();
  if (eq < 0) return name;
  return name + ' ' + p.slice(eq).trim();
}

/**
 * 去掉函数声明里的参数类型和返回类型，参数里可以再套括号 / 箭头函数：
 * `function f(id: string, mutator: (t: Task) => Task): void {` → `function f(id, mutator) {`
 */
function stripFunctionDeclarations(src) {
  const re = /\bfunction\s+[A-Za-z_$][\w$]*\s*(?:<[^<>]*>)?\s*\(/g;
  let out = '';
  let last = 0;
  let m;
  while ((m = re.exec(src)) !== null) {
    const open = m.index + m[0].length - 1;
    let depth = 0;
    let close = -1;
    for (let i = open; i < src.length; i++) {
      const ch = src[i];
      if (ch === '(') depth++;
      else if (ch === ')') {
        depth--;
        if (depth === 0) {
          close = i;
          break;
        }
      }
    }
    if (close < 0) continue;
    const cleaned = splitTopLevelParams(src.slice(open + 1, close)).map(stripParamTypeDeep).join(', ');
    let bodyStart = close + 1;
    if (/^\s*:/.test(src.slice(bodyStart))) {
      const brace = src.indexOf('{', bodyStart);
      if (brace >= 0) bodyStart = brace;
    }
    out += src.slice(last, open + 1) + cleaned + ')';
    last = bodyStart;
    re.lastIndex = bodyStart;
  }
  return out + src.slice(last);
}

function loadUtsModule(relPath, extraScope = {}) {
  let src = fs.readFileSync(path.join(ROOT, relPath), 'utf8');
  // Remove import statements & object-literal type declarations
  src = src.replace(/import[\s\S]*?from\s+['"][^'"]+['"]\s*/g, '');
  src = src.replace(/export\s+type\s+\w+\s*=\s*\{[\s\S]*?\}\s*/g, '');
  src = src.replace(/type\s+\w+\s*=\s*\{[\s\S]*?\}\s*/g, '');
  // Drop single-line type aliases that are not object literals, e.g. `type ProgressCallback = (percent: number) => void`
  src = src.replace(/^(?:export\s+)?type\s+\w+\s*=(?![^\n]*\{)[^\n]*$/gm, '');
  // Strip generic function parameters like paginateList<T>(
  src = src.replace(/function\s+(\w+)<\w+>\s*\(/g, 'function $1(');

  // Collect exported names (functions and constants)
  const exportNames = [
    ...[...src.matchAll(/export\s+function\s+(\w+)/g)].map(m => m[1]),
    ...[...src.matchAll(/export\s+const\s+(\w+)/g)].map(m => m[1])
  ];
  src = src.replace(/export\s+function\s+/g, 'function ');
  src = src.replace(/export\s+const\s+/g, 'const ');
  // 先处理参数里带括号的函数声明，再用通用规则扫一遍其余的函数和箭头函数
  src = stripFunctionDeclarations(src);

  // Strip parameter types and return types of function declarations
  src = src.replace(/\(([^)]*)\)\s*:\s*[^{;=$'"`\n]+?\s*\{/g, (_, params) => {
    const cleaned = splitTopLevelParams(params).map(stripParamType).join(', ');
    return `(${cleaned}) {`;
  });
  // Strip typed arrow functions: (a: T): R => {  →  (a) => {
  src = src.replace(/\(([^()]*)\)\s*:\s*[^{;=$'"`\n]+?\s*=>/g, (_, params) => `(${splitTopLevelParams(params).map(stripParamType).join(', ')}) =>`);
  // Typed arrow functions without a return type: (a: T, b: U) => {  →  (a, b) => {
  src = src.replace(/\(([^()]*)\)\s*=>/g, (whole, params) => params.includes(':') ? `(${splitTopLevelParams(params).map(stripParamTypeDeep).join(', ')}) =>` : whole);
  // Strip type casts: v as string / parsed as UTSJSONObject / arr as Array<any>
  src = src.replace(/\s+as\s+[A-Za-z_]\w*(?:<[^<>\n]*>)?/g, '');
  // Strip non-null assertions: cacheSettings!.x → cacheSettings.x ; foo()!.x → foo().x ; onProgress!(x) → onProgress(x)
  src = src.replace(/(\w|\))!(?=\s*[.);,(\[\r\n])/g, '$1');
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

console.log('6.5) Testing articleFilter.uts (filter sheet: search, tags, lang, sources, switches, sort, summary — same assertions as Android / iOS)...');
// 「我的篇目」的筛选是纯逻辑（规格 v1.8 第 4 节 / 4.4），三端按同一组断言覆盖。
// 标题、标签、来源都是现编的占位内容，不放任何教材目录或教材文件。
const articleFilter = loadUtsModule('utils/articleFilter.uts');
const AF = articleFilter;

// 夹具（与 Android ArticleFilterTest / iOS ArticleFilterTests 相同）
const sess = (createdAt) => ({ id: `s${createdAt}`, articleId: 'a', createdAt, createdAtLabel: '', mode: '看原文朗读', recognizedText: '床前明月光', accuracy: 95, errorCount: 0 });
const pend = (resolved) => ({ sentenceIndex: 0, pageIndex: 0, text: '床前明月光', summary: '漏读', resolved });
const mkFix = (id, title, tag, lang, sourceType, createdAt, extra = {}) => ({
  id, title, tag, lang, sourceType, sourceImagePath: '', content: '床前明月光', pages: [], status: 'PRACTICING', archived: false,
  createdAt, updatedAt: createdAt, lastPassedAt: 0, reviewStage: 0, sessions: [], pendingErrors: [], ...extra
});
const a1 = mkFix('a1', '《静夜思》·李白', '语文·一年级上册', 'ZH', '背诵库', 101);
const a2 = mkFix('a2', '《咏鹅》·骆宾王', '语文·一年级上册', 'ZH', 'PDF 识别', 102, { sessions: [sess(500)], pendingErrors: [pend(false)] });
const a3 = mkFix('a3', 'Sonnet 18', '英语·基础', 'EN', 'DeepSeek OCR', 103, { sessions: [sess(900)] });
const a4 = mkFix('a4', '江南', '', 'ZH', '', 104, { pendingErrors: [pend(true)] });
const fixture = [a1, a2, a3, a4];
const idsOf = (list) => list.map((a) => a.id);
/** 带若干条件的默认选项 */
const opts = (extra = {}) => ({ ...AF.defaultFilterOptions(), ...extra });
/** 把数组当集合比较（tags / sources 不看顺序） */
const sorted = (list) => [...list].sort();
const tagOrder = AF.tagCounts(fixture).map((c) => c.tag);
const sourceOrder = AF.sourceCounts(fixture).map((c) => c.value);

// 1. tagOf：'' 和 '   ' → 未分类；' 语文·一年级上册 ' → 语文·一年级上册
assert.equal(AF.tagOf(a4), '未分类');
assert.equal(AF.tagOf({ ...a4, tag: '   ' }), '未分类', 'Only spaces count as no tag');
assert.equal(AF.tagOf({ ...a1, tag: ' 语文·一年级上册 ' }), '语文·一年级上册', 'Spaces at both ends are trimmed');
assert.equal(AF.tagOf(a1), '语文·一年级上册', 'A tag is returned as written');

// 2. sourceLabel：'DeepSeek OCR' → 拍照识别；'' → 其它；'PDF 识别' → PDF 识别
assert.equal(AF.sourceLabel('DeepSeek OCR'), '拍照识别');
assert.equal(AF.sourceLabel(''), '其它');
assert.equal(AF.sourceLabel('PDF 识别'), 'PDF 识别');
assert.equal(AF.sourceLabel('   '), '其它', 'A blank source counts as 其它');
assert.equal(AF.sourceLabel('背诵库'), '背诵库', 'Other sources are shown as written');

// 3. langLabel：ZH → 中文，EN → 英文，MIXED → 中英混合，'XX' → 中文
assert.equal(AF.langLabel('ZH'), '中文');
assert.equal(AF.langLabel('EN'), '英文');
assert.equal(AF.langLabel('MIXED'), '中英混合');
assert.equal(AF.langLabel('XX'), '中文', 'Unknown languages count as Chinese');

// 4. matchesSearch：'  静夜 ' 命中 a1；'sonnet' 和 'SONNET' 命中 a3；'咏鹅' 不命中 a1；空串对 a1 为 true
assert.equal(AF.matchesSearch(a1, '  静夜 '), true, 'Spaces at both ends are ignored');
assert.equal(AF.matchesSearch(a3, 'sonnet'), true);
assert.equal(AF.matchesSearch(a3, 'SONNET'), true, 'Search ignores case');
assert.equal(AF.matchesSearch(a1, '咏鹅'), false, 'Another article is not matched');
assert.equal(AF.matchesSearch(a1, ''), true, 'An empty query matches everything');
assert.equal(AF.matchesSearch(a1, '   '), true, 'A blank query matches everything');

// 5. tagCounts(夹具) → [('语文·一年级上册', 2), ('未分类', 1), ('英语·基础', 1)]：先篇数降序，再名称升序
assert.deepEqual(AF.tagCounts(fixture), [
  { tag: '语文·一年级上册', count: 2 },
  { tag: '未分类', count: 1 },
  { tag: '英语·基础', count: 1 }
]);
assert.deepEqual(AF.tagCounts([]), []);
assert.equal(fixture.length, 4, 'tagCounts must not mutate its input');

// 6. sourceCounts(夹具) → [('', '其它', 1), ('DeepSeek OCR', '拍照识别', 1), ('PDF 识别', 'PDF 识别', 1), ('背诵库', '背诵库', 1)]
assert.deepEqual(AF.sourceCounts(fixture), [
  { value: '', label: '其它', count: 1 },
  { value: 'DeepSeek OCR', label: '拍照识别', count: 1 },
  { value: 'PDF 识别', label: 'PDF 识别', count: 1 },
  { value: '背诵库', label: '背诵库', count: 1 }
]);
// 篇数多的在前；篇数相同按原值升序
assert.deepEqual(AF.sourceCounts([a1, { ...a2, sourceType: '背诵库' }, a3, a4]).map((c) => `${c.value}:${c.count}`), ['背诵库:2', ':1', 'DeepSeek OCR:1']);

// 7. langCounts(夹具) → [('ZH', '中文', 3), ('EN', '英文', 1)]
assert.deepEqual(AF.langCounts(fixture), [
  { value: 'ZH', label: '中文', count: 3 },
  { value: 'EN', label: '英文', count: 1 }
]);

// 8. lastPracticedAt：a2 → 500；a1 → 0
assert.equal(AF.lastPracticedAt(a2), 500);
assert.equal(AF.lastPracticedAt(a1), 0);
assert.equal(AF.lastPracticedAt({ ...a1, sessions: [sess(20), sess(300), sess(100)] }), 300, 'The latest session wins');

// 9. applyArticleFilter：排序 + 条件「并且」
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts())), ['a4', 'a3', 'a2', 'a1'], 'DEFAULT: newest createdAt first');
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ sort: 'TITLE' }))), ['a3', 'a2', 'a1', 'a4'], 'TITLE: ascending by title string');
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ sort: 'RECENT_PRACTICED' }))), ['a3', 'a2', 'a4', 'a1'], 'RECENT_PRACTICED: practiced first by recency, unpracticed last by createdAt');
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ tags: ['语文·一年级上册'] }))), ['a2', 'a1']);
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ lang: 'EN' }))), ['a3']);
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ sources: ['DeepSeek OCR'] }))), ['a3']);
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ sources: [''] }))), ['a4'], 'A blank source is selected by its raw value');
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ onlyWithErrors: true }))), ['a2'], 'Only unresolved errors count');
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ onlyPracticed: true }))), ['a3', 'a2']);
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ tags: ['语文·一年级上册'], onlyPracticed: true }))), ['a2'], 'Conditions are combined with AND');
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ query: '静夜' }))), ['a1']);
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ query: 'SONNET', sources: ['背诵库'] }))), [], 'Search AND sources');
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ tags: ['未分类'] }))), ['a4'], 'Untagged articles form the 未分类 group');
assert.deepEqual(AF.applyArticleFilter([], opts()), []);
// 排序稳定：同一标题、同一时间的两篇保持原来的先后
const dupA = mkFix('d1', '同题', 't', 'ZH', '', 10);
const dupB = mkFix('d2', '同题', 't', 'ZH', '', 10);
assert.deepEqual(idsOf(AF.applyArticleFilter([dupA, dupB, dupB], opts({ sort: 'TITLE' }))), ['d1', 'd2', 'd2'], 'Sort is stable');
assert.deepEqual(idsOf(AF.applyArticleFilter([dupA, dupB], opts())), ['d1', 'd2'], 'Equal createdAt keeps the original order');
assert.equal(fixture.length, 4, 'applyArticleFilter must not mutate its input');

// 9b. 倒序（规格 4.5；Android apply_reverseFlipsTheWholeOrder）：排好序以后把结果整个倒过来
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ reverse: true }))), ['a1', 'a2', 'a3', 'a4'], 'DEFAULT + reverse: the oldest first');
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ sort: 'TITLE', reverse: true }))), ['a4', 'a1', 'a2', 'a3'], 'TITLE + reverse: titles from the end');
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ sort: 'RECENT_PRACTICED', reverse: true }))), ['a1', 'a4', 'a2', 'a3'], 'RECENT_PRACTICED + reverse: the whole order is flipped');
// 倒序只是把排好的结果反过来：和条件「并且」照常组合，篇数不变
assert.deepEqual(idsOf(AF.applyArticleFilter(fixture, opts({ onlyPracticed: true, reverse: true }))), ['a2', 'a3']);
assert.deepEqual(idsOf(AF.applyArticleFilter([dupA, dupB], opts({ reverse: true }))), ['d2', 'd1'], 'Two equal rows are flipped like any other');
assert.deepEqual(AF.applyArticleFilter([], opts({ reverse: true })), []);
assert.equal(fixture.length, 4, 'reverse must not mutate its input');

// 10. activeFilterCount：默认 → 0；query = 'x' → 1；tags 两个 → 1；lang = 'EN' → 1；sources 一个 → 1；onlyWithErrors → 1；onlyPracticed → 1；sort = 'TITLE' → 1；全部设上 → 8
assert.equal(AF.activeFilterCount(opts()), 0);
assert.equal(AF.activeFilterCount(opts({ query: 'x' })), 1);
assert.equal(AF.activeFilterCount(opts({ query: '   ' })), 0, 'A blank query is no condition');
assert.equal(AF.activeFilterCount(opts({ tags: ['A', 'B'] })), 1, 'Several tags still count once');
assert.equal(AF.activeFilterCount(opts({ lang: 'EN' })), 1);
assert.equal(AF.activeFilterCount(opts({ sources: ['背诵库'] })), 1);
assert.equal(AF.activeFilterCount(opts({ onlyWithErrors: true })), 1);
assert.equal(AF.activeFilterCount(opts({ onlyPracticed: true })), 1);
assert.equal(AF.activeFilterCount(opts({ sort: 'TITLE' })), 1);
// 倒序（规格 4.5）单独算一个条件；8 个条件全设上 → 8
assert.equal(AF.activeFilterCount(opts({ reverse: true })), 1, 'reverse counts as one condition of its own');
assert.equal(AF.activeFilterCount(opts({ sort: 'DEFAULT', reverse: true })), 1, 'reverse with the default sort is still just 1');
assert.equal(AF.activeFilterCount(opts({ query: 'x', tags: ['A'], lang: 'EN', sources: ['背诵库'], onlyWithErrors: true, onlyPracticed: true, sort: 'TITLE' })), 7, 'The seven conditions before v1.12 still add up to 7');
assert.equal(AF.activeFilterCount(opts({ query: 'x', tags: ['A'], lang: 'EN', sources: ['背诵库'], onlyWithErrors: true, onlyPracticed: true, sort: 'TITLE', reverse: true })), 8);
assert.deepEqual(AF.ARTICLE_SORT_LABELS.map((s) => `${s.value}=${s.label}`), ['DEFAULT=默认', 'RECENT_PRACTICED=最近练过', 'TITLE=标题'], 'Sort labels in sheet order');

// 11. describeFilterOptions（tagOrder / sourceOrder 分别是 tagCounts / sourceCounts 的顺序）
assert.equal(AF.describeFilterOptions(opts(), tagOrder, sourceOrder), '');
assert.equal(AF.describeFilterOptions(opts({ query: ' 风 ' }), tagOrder, sourceOrder), '「风」', 'The query is trimmed and quoted');
assert.equal(AF.describeFilterOptions(opts({ tags: ['未分类', '语文·一年级上册'] }), tagOrder, sourceOrder), '语文·一年级上册、未分类', 'Tags are listed in tagOrder, not in selection order');
const five = ['A', 'B', 'C', 'D', 'E'];
assert.equal(AF.describeFilterOptions(opts({ tags: five }), five, sourceOrder), 'A、B、C 等 5 个');
assert.equal(AF.describeFilterOptions(opts({ tags: ['A', 'B', 'C'] }), five, sourceOrder), 'A、B、C');
assert.equal(AF.describeFilterOptions(opts({ tags: ['A', 'B', 'C', 'D'] }), five, sourceOrder), 'A、B、C 等 4 个');
assert.equal(AF.describeFilterOptions(opts({ lang: 'EN' }), tagOrder, sourceOrder), '英文');
assert.equal(AF.describeFilterOptions(opts({ sources: ['DeepSeek OCR', '背诵库'] }), tagOrder, sourceOrder), '拍照识别、背诵库', 'Sources are listed by label in sourceOrder');
assert.equal(AF.describeFilterOptions(opts({ onlyWithErrors: true }), tagOrder, sourceOrder), '还有错句');
assert.equal(AF.describeFilterOptions(opts({ onlyPracticed: true }), tagOrder, sourceOrder), '练过的');
assert.equal(AF.describeFilterOptions(opts({ sort: 'RECENT_PRACTICED' }), tagOrder, sourceOrder), '按最近练过');
assert.equal(AF.describeFilterOptions(opts({ sort: 'TITLE' }), tagOrder, sourceOrder), '按标题');
assert.equal(
  AF.describeFilterOptions(opts({ query: '风', tags: ['语文·一年级上册'], onlyWithErrors: true, sort: 'TITLE' }), tagOrder, sourceOrder),
  '「风」 · 语文·一年级上册 · 还有错句 · 按标题'
);
// 全部条件都写上时，顺序是：搜索 · 教材 · 语言 · 来源 · 还有错句 · 练过的 · 排序
assert.equal(
  AF.describeFilterOptions(opts({ query: '风', tags: ['语文·一年级上册'], lang: 'ZH', sources: ['PDF 识别'], onlyWithErrors: true, onlyPracticed: true, sort: 'RECENT_PRACTICED' }), tagOrder, sourceOrder),
  '「风」 · 语文·一年级上册 · 中文 · PDF 识别 · 还有错句 · 练过的 · 按最近练过'
);
// tags 里不在 tagOrder 里的名字不写进摘要
assert.equal(AF.describeFilterOptions(opts({ tags: ['语文·一年级上册', '不见了'] }), tagOrder, sourceOrder), '语文·一年级上册');
// 倒序（规格 4.5；Android describe_summaryTextOfActiveConditions）：跟在排序后面；默认排序时只写「倒序」
assert.equal(AF.describeFilterOptions(opts({ reverse: true }), tagOrder, sourceOrder), '倒序', 'reverse alone');
assert.equal(AF.describeFilterOptions(opts({ sort: 'TITLE', reverse: true }), tagOrder, sourceOrder), '按标题 · 倒序', 'reverse comes right after the sort');
assert.equal(AF.describeFilterOptions(opts({ sort: 'RECENT_PRACTICED', reverse: true }), tagOrder, sourceOrder), '按最近练过 · 倒序');
// 8 个条件都写上时，顺序是：搜索 · 教材 · 语言 · 来源 · 还有错句 · 练过的 · 排序 · 倒序
assert.equal(
  AF.describeFilterOptions(opts({ query: '风', tags: ['语文·一年级上册'], lang: 'ZH', sources: ['PDF 识别'], onlyWithErrors: true, onlyPracticed: true, sort: 'RECENT_PRACTICED', reverse: true }), tagOrder, sourceOrder),
  '「风」 · 语文·一年级上册 · 中文 · PDF 识别 · 还有错句 · 练过的 · 按最近练过 · 倒序'
);

// 12. sanitizedFilterOptions：tags / sources / lang 里有文库里已不存在的值会被丢掉；lang 变成 '' 时要变回 ''（全部）
const cleaned = AF.sanitizedFilterOptions(opts({ tags: ['语文·一年级上册', '不见了'], sources: ['背诵库', '没了'], lang: 'MIXED' }), AF.tagCounts(fixture), AF.sourceCounts(fixture), AF.langCounts(fixture));
assert.deepEqual(sorted(cleaned.tags), ['语文·一年级上册']);
assert.deepEqual(sorted(cleaned.sources), ['背诵库']);
assert.equal(cleaned.lang, '', 'A language that is no longer in the library falls back to 全部');
assert.equal(cleaned.query, '');
assert.equal(cleaned.onlyWithErrors, false);
assert.equal(cleaned.sort, 'DEFAULT', 'Everything else is kept as it was');
const kept = AF.sanitizedFilterOptions(opts({ query: '风', tags: ['未分类'], sources: ['DeepSeek OCR'], lang: 'EN', onlyPracticed: true, sort: 'TITLE' }), AF.tagCounts(fixture), AF.sourceCounts(fixture), AF.langCounts(fixture));
assert.deepEqual(kept, { query: '风', tags: ['未分类'], lang: 'EN', sources: ['DeepSeek OCR'], onlyWithErrors: false, onlyPracticed: true, sort: 'TITLE', reverse: false }, 'Values that still exist are kept');
// 倒序开关跟着条件一起保留（v1.12 加的字段）
assert.equal(AF.sanitizedFilterOptions(opts({ reverse: true }), AF.tagCounts(fixture), AF.sourceCounts(fixture), AF.langCounts(fixture)).reverse, true, 'reverse survives sanitizing');
assert.equal(AF.sanitizedFilterOptions(opts({ lang: 'ZH' }), AF.tagCounts(fixture), AF.sourceCounts(fixture), AF.langCounts(fixture)).lang, 'ZH');
// 空的来源也能被选中：'' 在 sourceCounts 里
assert.deepEqual(AF.sanitizedFilterOptions(opts({ sources: [''] }), AF.tagCounts(fixture), AF.sourceCounts(fixture), AF.langCounts(fixture)).sources, ['']);

// sameFilterOptions：草稿和正式条件有没有差别
assert.equal(AF.sameFilterOptions(opts(), opts()), true);
assert.equal(AF.sameFilterOptions(opts({ tags: ['A', 'B'] }), opts({ tags: ['B', 'A'] })), true, 'tags / sources are compared as sets');
assert.equal(AF.sameFilterOptions(opts({ sources: ['A'] }), opts({ sources: ['A', 'A'] })), false);
assert.equal(AF.sameFilterOptions(opts({ query: 'a' }), opts({ query: 'a ' })), false, 'The query is compared as typed');
assert.equal(AF.sameFilterOptions(opts({ sort: 'TITLE' }), opts()), false);
assert.equal(AF.sameFilterOptions(opts({ onlyPracticed: true }), opts({ onlyWithErrors: true })), false);
assert.equal(AF.sameFilterOptions(opts({ reverse: true }), opts()), false, 'reverse is part of the comparison');
assert.equal(AF.sameFilterOptions(opts({ reverse: true }), opts({ reverse: true })), true);
assert.equal(AF.sameFilterOptions(opts({ sort: 'TITLE', reverse: true }), opts({ sort: 'TITLE' })), false);
assert.notEqual(AF.defaultFilterOptions(), AF.defaultFilterOptions(), 'defaultFilterOptions returns a fresh object every time');
AF.defaultFilterOptions().tags.push('x');
assert.deepEqual(AF.defaultFilterOptions().tags, [], 'The tags array of a fresh default is not shared');
assert.deepEqual(AF.defaultFilterOptions(), { query: '', tags: [], lang: '', sources: [], onlyWithErrors: false, onlyPracticed: false, sort: 'DEFAULT', reverse: false }, 'The default is everything off, default sort, no reverse');

// 13. matchesState：'practice' 属于 'all' 和 'practice'；'archived' 不属于 'all'，属于 'archived'；'review' 不属于 'passed'
assert.equal(AF.matchesState('practice', 'all'), true);
assert.equal(AF.matchesState('practice', 'practice'), true);
assert.equal(AF.matchesState('archived', 'all'), false);
assert.equal(AF.matchesState('archived', 'archived'), true);
assert.equal(AF.matchesState('review', 'passed'), false);
assert.equal(AF.matchesState('review', 'review'), true);
assert.equal(AF.matchesState('passed', 'passed'), true);
assert.equal(AF.matchesState('passed', 'all'), true);

// 状态标签上的数字 = 其它条件范围内各状态的篇数（页面用 applyArticleFilter + matchesState 算，所见即所得）
const STATE_KEYS = ['all', 'practice', 'review', 'passed', 'archived'];
const stateFix = [
  { ...a1, status: 'PRACTICING' },
  { ...a2, status: 'PASSED', lastPassedAt: summaryNow - 2 * dayMs },
  { ...a3, status: 'PRACTICING' },
  { ...a4, archived: true }
];
const countStates = (scoped) => STATE_KEYS.map((k) => scoped.filter((a) => AF.matchesState(agenda.summarize(a, defaultSettings, summaryNow).state, k)).length);
assert.deepEqual(countStates(AF.applyArticleFilter(stateFix, opts())), [3, 2, 1, 0, 1], 'Whole library: 全部 leaves out the archived one');
assert.deepEqual(countStates(AF.applyArticleFilter(stateFix, opts({ tags: ['语文·一年级上册'] }))), [2, 1, 1, 0, 0], 'Tag 语文·一年级上册: only that textbook is counted');
assert.deepEqual(countStates(AF.applyArticleFilter(stateFix, opts({ lang: 'EN' }))), [1, 1, 0, 0, 0]);
assert.deepEqual(countStates(AF.applyArticleFilter(stateFix, opts({ onlyWithErrors: true }))), [1, 0, 1, 0, 0]);
assert.deepEqual(countStates(AF.applyArticleFilter(stateFix, opts({ query: '不存在的篇目' }))), [0, 0, 0, 0, 0], 'No search hit: every count is 0');
console.log('   PASSED articleFilter.uts');

console.log('6.6) Testing homeListMemory.uts (remembered filter conditions and scroll position — same assertions as Android ArticleFilterTest.homeListMemory_* / homeListState_*)...');
/** UTSJSONObject 的最小替身：让 storage.uts / homeListMemory.uts 里的 JSON 解析逻辑能在 Node 里跑 */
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
const utsJsonParse = text => {
  const v = JSON.parse(text);
  if (Array.isArray(v)) return v.map(x => (x !== null && typeof x === 'object' && !Array.isArray(x)) ? new FakeJSONObject(x) : x);
  return v !== null && typeof v === 'object' ? new FakeJSONObject(v) : v;
};
const utsJson = { parse: utsJsonParse, stringify: (v, a, b) => JSON.stringify(v, a, b) };

// 「我的篇目」记住的条件和位置（规格 4.6）：纯逻辑，与 Android / iOS 端的 HomeListMemory 同名同义
const homeMem = loadUtsModule('utils/homeListMemory.uts', {
  defaultFilterOptions: AF.defaultFilterOptions,
  ARTICLE_SORT_LABELS: AF.ARTICLE_SORT_LABELS,
  UTSJSONObject: FakeJSONObject,
  JSON: utsJson
});
const HM = homeMem;

// validFilter：状态标签不在表里的（含空串）当成「全部」
assert.equal(HM.validFilter('review', STATE_KEYS), 'review');
assert.equal(HM.validFilter('bogus', STATE_KEYS), 'all');
assert.equal(HM.validFilter('', STATE_KEYS), 'all');
assert.equal(HM.validFilter('all', STATE_KEYS), 'all');
assert.equal(HM.validFilter(' Archived ', STATE_KEYS), 'all', 'Not trimmed or case-folded: an exact match only');

const memIds = ['a4', 'a3', 'a2', 'a1'];
// 默认值：什么都没记（和规格 4.6 里的 JSON 一模一样）
const defaultState = HM.defaultHomeListState();
assert.deepEqual(defaultState, {
  options: { query: '', tags: [], lang: '', sources: [], onlyWithErrors: false, onlyPracticed: false, sort: 'DEFAULT', reverse: false },
  filter: 'all', anchorId: '', anchorIndex: 0, anchorOffset: 0
});
assert.equal(JSON.stringify(defaultState), '{"options":{"query":"","tags":[],"lang":"","sources":[],"onlyWithErrors":false,"onlyPracticed":false,"sort":"DEFAULT","reverse":false},"filter":"all","anchorId":"","anchorIndex":0,"anchorOffset":0}', 'Same JSON as the spec / the other two platforms');
assert.notEqual(HM.defaultHomeListState(), HM.defaultHomeListState(), 'defaultHomeListState returns a fresh object every time');
HM.defaultHomeListState().options.tags.push('x');
assert.deepEqual(HM.defaultHomeListState().options.tags, [], 'The options of a fresh default are not shared');

// restoreIndex：没有记位置 → 回到最上面
assert.equal(HM.restoreIndex(HM.defaultHomeListState(), memIds), null);
assert.equal(HM.hasPosition(HM.defaultHomeListState()), false);
// 那一篇还在：回到它（id 优先于序号）
const atA2 = { ...HM.defaultHomeListState(), anchorId: 'a2', anchorIndex: 2, anchorOffset: 30 };
assert.equal(HM.hasPosition(atA2), true);
assert.equal(HM.restoreIndex({ ...HM.defaultHomeListState(), anchorId: 'a2', anchorIndex: 9 }, memIds), 2, 'The id wins over the index');
// 不在了：按原来的序号回去，不超过列表长度（夹到 0...length - 1）
assert.equal(HM.restoreIndex({ ...HM.defaultHomeListState(), anchorId: 'gone', anchorIndex: 2 }, memIds), 2);
assert.equal(HM.restoreIndex({ ...HM.defaultHomeListState(), anchorId: 'gone', anchorIndex: 99 }, memIds), 3);
assert.equal(HM.restoreIndex({ ...HM.defaultHomeListState(), anchorId: 'gone', anchorIndex: 0 }, memIds), 0);
assert.equal(HM.hasPosition({ ...HM.defaultHomeListState(), anchorId: 'gone', anchorIndex: 0 }), true, 'Any non-blank id counts as a position, even one that is gone');
assert.equal(HM.hasPosition({ ...HM.defaultHomeListState(), anchorId: '', anchorIndex: 0 }), false, 'Neither an id nor an index: no position');
assert.equal(HM.hasPosition({ ...HM.defaultHomeListState(), anchorId: '', anchorIndex: 1 }), true, 'An index alone counts as a position');
assert.equal(HM.restoreIndex({ ...HM.defaultHomeListState(), anchorId: ' ', anchorIndex: 0 }, memIds), null, 'A blank id counts as no id');
assert.equal(HM.restoreIndex({ ...HM.defaultHomeListState(), anchorIndex: 5 }, ['a1', 'a2']), 1, 'An index past the end is clamped to the last row');
// 现在一篇都没有：回到最上面
assert.equal(HM.restoreIndex(atA2, []), null);

// pageNeeded：要回到这个序号，列表得加载到第几页
assert.equal(HM.pageNeeded(null, 10), 1);
assert.equal(HM.pageNeeded(0, 10), 1);
assert.equal(HM.pageNeeded(9, 10), 1);
assert.equal(HM.pageNeeded(10, 10), 2);
assert.equal(HM.pageNeeded(23, 10), 3);
assert.equal(HM.pageNeeded(23, 0), 24);
assert.equal(HM.pageNeeded(-1, 10), 1, 'A negative index counts as no position');

// parseHomeListState：读不出来 → 默认值
assert.deepEqual(HM.parseHomeListState('not json'), defaultState);
assert.deepEqual(HM.parseHomeListState(''), defaultState);
assert.deepEqual(HM.parseHomeListState('   '), defaultState);
assert.deepEqual(HM.parseHomeListState(null), defaultState);
assert.deepEqual(HM.parseHomeListState('[]'), defaultState, 'Not an object → defaults');
assert.deepEqual(HM.parseHomeListState('42'), defaultState);
// 缺字段 → 默认值（旧版本存的）
assert.deepEqual(HM.parseHomeListState('{"filter":"review"}'), { ...defaultState, filter: 'review' }, 'Only the filter was stored: everything else is default');
assert.deepEqual(HM.parseHomeListState('{"anchorId":"a2","anchorIndex":2}'), { ...defaultState, anchorId: 'a2', anchorIndex: 2 });
assert.deepEqual(HM.parseHomeListState('{"options":{"query":"风","sort":"TITLE"},"filter":"practice"}'), {
  ...defaultState,
  options: { query: '风', tags: [], lang: '', sources: [], onlyWithErrors: false, onlyPracticed: false, sort: 'TITLE', reverse: false },
  filter: 'practice'
}, 'Options from before v1.12 (no reverse) decode with reverse = false');
assert.deepEqual(HM.parseHomeListState('{"options":"junk"}').options, defaultState.options, 'Options that are not an object → default options');
// 写坏了的值：排序认不出当默认；序号、像素取整且不小于 0；多选里只留字符串
assert.equal(HM.parseHomeListState('{"options":{"sort":"BOGUS"}}').options.sort, 'DEFAULT');
assert.equal(HM.parseHomeListState('{"options":{"sort":"RECENT_PRACTICED"}}').options.sort, 'RECENT_PRACTICED');
assert.deepEqual(HM.parseHomeListState('{"options":{"reverse":true,"onlyPracticed":true,"tags":["A",3,"  "," B "],"sources":["背诵库"],"lang":"EN"},"anchorId":"a2","anchorIndex":2.7,"anchorOffset":-5}'), {
  options: { query: '', tags: ['A', 'B'], lang: 'EN', sources: ['背诵库'], onlyWithErrors: false, onlyPracticed: true, sort: 'DEFAULT', reverse: true },
  filter: 'all', anchorId: 'a2', anchorIndex: 2, anchorOffset: 0
});
// 全部条件的 JSON 来回一致；默认值的那一份也能来回
const fullState = {
  options: opts({ query: '风', tags: ['语文·一年级上册', '未分类'], lang: 'ZH', sources: ['背诵库'], onlyWithErrors: true, onlyPracticed: false, sort: 'TITLE', reverse: true }),
  filter: 'practice', anchorId: 'a2', anchorIndex: 2, anchorOffset: 30
};
assert.deepEqual(HM.parseHomeListState(JSON.stringify(fullState)), fullState, 'Round trip with every condition set');
assert.deepEqual(HM.parseHomeListState(JSON.stringify(defaultState)), defaultState, 'Round trip of the defaults');
console.log('   PASSED homeListMemory.uts');

console.log('7) Testing storage.uts (v1.4 settings defaults, old-backup compatibility, library items)...');
const memStore = new Map();
const uniStub = {
  getStorageSync: k => (memStore.has(k) ? memStore.get(k) : ''),
  setStorageSync: (k, v) => memStore.set(k, v),
  setStorage: o => { memStore.set(o.key, o.data); o.success && o.success({}); }
};
const storageMod = loadUtsModule('services/storage.uts', {
  uni: uniStub,
  UTSJSONObject: FakeJSONObject,
  JSON: utsJson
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
assert.equal(storageMod.loadPdfImportTasks().length, 0);
assert.equal(storageMod.loadRemoteCatalogs().length, 0, 'Fresh install has no remote catalogs');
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
assert.deepEqual(exported.remoteCatalogs, [], 'Backups always carry the remoteCatalogs field');
storageMod.upsertLibraryItem({ id: 'lib_2', title: 'B', lang: 'ZH', tag: '', text: 'b', sourceType: '', createdAt: 1, updatedAt: 1 });
assert.equal(storageMod.loadLibraryItems().length, 2);
storageMod.deleteLibraryItemById('lib_2');
assert.equal(storageMod.loadLibraryItems().length, 1);

// PDF 识别任务：全新安装为空；增删改按 id；备份里带上，旧备份没有这一项时为空
// （Android 端 PdfImportEngineTest.snapshot_withoutPdfImportsFieldDecodesAsEmpty）
assert.equal(storageMod.loadPdfImportTasks().length, 0, 'Fresh install has no PDF import tasks');
const pdfTask = {
  id: 'pdf_1', fileName: '语文一年级上册.pdf', filePath: '/data/pdf_imports/pdf_1.pdf', tag: '语文·一年级上册',
  status: 'splitting', progressCurrent: 2, progressTotal: 5, stageLabel: '正在拆分课文 2/5', error: '', pageCount: 42,
  pages: ['第一页的示例文字', '第二页的示例文字'],
  lessons: [{ id: 'lesson_2_1', title: '示例篇目', author: '', text: '示例正文', startPage: 2, endPage: 3, selected: true, importedArticleId: '' }],
  createdAt: 1, updatedAt: 2
};
storageMod.upsertPdfImportTask(pdfTask);
storageMod.upsertPdfImportTask({ ...pdfTask, id: 'pdf_2', fileName: '第二份.pdf', status: 'done', lessons: [] });
assert.deepEqual(storageMod.loadPdfImportTasks().map(t => t.id), ['pdf_2', 'pdf_1'], 'New tasks go first, like on Android');
assert.equal(storageMod.getPdfImportTaskById('pdf_1').status, 'splitting');
assert.equal(storageMod.getPdfImportTaskById('nope'), null);
storageMod.upsertPdfImportTask({ ...pdfTask, status: 'ready', stageLabel: '找到 1 篇课文' });
const pdfReloaded = storageMod.getPdfImportTaskById('pdf_1');
assert.equal(pdfReloaded.status, 'ready', 'upsert replaces the task with the same id in place');
assert.equal(pdfReloaded.pages.length, 2);
assert.equal(pdfReloaded.lessons[0].title, '示例篇目');
assert.equal(pdfReloaded.lessons[0].selected, true);
assert.deepEqual(storageMod.loadPdfImportTasks().map(t => t.id), ['pdf_2', 'pdf_1']);
const exportedWithPdf = JSON.parse(storageMod.exportAllLocalDataJson());
assert.equal(exportedWithPdf.pdfImports.length, 2, 'Backups carry the PDF import tasks');
assert.equal(exportedWithPdf.pdfImports[1].lessons[0].id, 'lesson_2_1');
assert.equal(exportedWithPdf.pdfImports[0].status, 'done');
storageMod.deletePdfImportTask('pdf_2');
assert.equal(storageMod.loadPdfImportTasks().length, 1);
storageMod.deletePdfImportTask('not-there');
assert.equal(storageMod.loadPdfImportTasks().length, 1, 'Deleting an unknown task changes nothing');
// 恢复带 pdfImports 的备份：缺的字段补默认值，没有 id 的条目和不是对象的行丢掉
assert.equal(storageMod.importAllLocalDataJson(JSON.stringify({
  version: '1.0.0',
  pdfImports: [{ id: 'pdf_9', fileName: '别的设备.pdf', createdAt: 5 }, { noId: true }, 'junk']
})), true);
const restoredPdf = storageMod.loadPdfImportTasks();
assert.equal(restoredPdf.length, 1);
assert.equal(restoredPdf[0].id, 'pdf_9');
assert.equal(restoredPdf[0].status, 'pending');
assert.equal(restoredPdf[0].tag, 'PDF导入');
assert.equal(restoredPdf[0].filePath, '');
assert.equal(restoredPdf[0].updatedAt, 0);
assert.deepEqual(restoredPdf[0].pages, []);
assert.deepEqual(restoredPdf[0].lessons, []);
// v1.6.1 及更早的备份没有下载地址和「下载并识别」标记：按空串 / false 处理
// （Android 端 PdfImportTask 的 sourceUrl = ""、startAfterDownload = false）
assert.equal(restoredPdf[0].sourceUrl, '', 'Old backups without sourceUrl decode as an empty string');
assert.equal(restoredPdf[0].startAfterDownload, false, 'Old backups without startAfterDownload decode as false');
// v1.7：从网络目录下载的任务带着下载地址和标记一起存、一起备份、一起恢复；新状态 downloading / downloaded / download_failed 原样保存
const storedDownload = storageMod.parsePdfImportTaskJson(new FakeJSONObject({
  id: 'pdf_dl', fileName: '示例.pdf', filePath: '/data/pdf_imports/pdf_dl.pdf', sourceUrl: 'https://e.com/a.pdf', startAfterDownload: true,
  status: 'downloading', progressCurrent: 45, progressTotal: 100, stageLabel: '正在下载…', createdAt: 1, updatedAt: 2
}));
assert.equal(storedDownload.sourceUrl, 'https://e.com/a.pdf');
assert.equal(storedDownload.startAfterDownload, true);
assert.equal(storedDownload.status, 'downloading');
assert.equal(storedDownload.progressTotal, 100);
storageMod.upsertPdfImportTask(storedDownload);
assert.equal(storageMod.getPdfImportTaskById('pdf_dl').sourceUrl, 'https://e.com/a.pdf');
assert.equal(storageMod.getPdfImportTaskById('pdf_dl').startAfterDownload, true);
const exportedDownload = JSON.parse(storageMod.exportAllLocalDataJson());
const exportedDownloadTask = exportedDownload.pdfImports.find(t => t.id === 'pdf_dl');
assert.equal(exportedDownloadTask.sourceUrl, 'https://e.com/a.pdf', 'Backups carry the download address');
assert.equal(exportedDownloadTask.startAfterDownload, true, 'Backups carry the download-and-recognize flag');
assert.equal(exportedDownloadTask.status, 'downloading');
// 换一台设备恢复：标记还在，文件不在了（路径是原来那台设备的）
assert.equal(storageMod.importAllLocalDataJson(JSON.stringify({
  version: '1.0.0',
  pdfImports: [{ id: 'pdf_r', fileName: '别的设备.pdf', filePath: '/other/pdf_imports/pdf_r.pdf', sourceUrl: 'https://e.com/r.pdf', startAfterDownload: true, status: 'downloaded', createdAt: 5 }]
})), true);
const restoredDownload = storageMod.loadPdfImportTasks();
assert.equal(restoredDownload.length, 1);
assert.equal(restoredDownload[0].status, 'downloaded');
assert.equal(restoredDownload[0].sourceUrl, 'https://e.com/r.pdf');
assert.equal(restoredDownload[0].startAfterDownload, true);
// 旧备份没有 pdfImports 字段：恢复后任务为空
assert.equal(storageMod.importAllLocalDataJson(JSON.stringify({
  version: '1.0.0', articles: [], homeworks: [], libraryItems: [], settings: {}
})), true);
assert.equal(storageMod.loadPdfImportTasks().length, 0, 'Old backups without pdfImports decode as an empty list');

// 网络目录：老数据没有这一项时为空；增删改按 id；备份里带上，旧备份没有这一项时为空
// （Android 端 LocalStoreRepository.upsertRemoteCatalog / deleteRemoteCatalog）
const catalogOne = { id: 'catalog_1', title: '示例目录', url: 'https://github.com/o/r/tree/main', createdAt: 1 };
const catalogTwo = { id: 'catalog_2', title: '', url: 'https://example.com/index.json', createdAt: 2 };
assert.equal(storageMod.loadRemoteCatalogs().length, 0, 'Old data without the remoteCatalogs field decodes as an empty list');
storageMod.upsertRemoteCatalog(catalogOne);
storageMod.upsertRemoteCatalog(catalogTwo);
assert.deepEqual(storageMod.loadRemoteCatalogs().map(c => c.id), ['catalog_2', 'catalog_1'], 'New catalogs go first, like on Android');
storageMod.upsertRemoteCatalog({ ...catalogOne, title: '改过名字的目录' });
const catalogReloaded = storageMod.loadRemoteCatalogs();
assert.deepEqual(catalogReloaded.map(c => c.id), ['catalog_2', 'catalog_1'], 'upsert replaces the catalog with the same id in place');
assert.equal(catalogReloaded[1].title, '改过名字的目录');
assert.equal(catalogReloaded[1].url, 'https://github.com/o/r/tree/main');
assert.equal(catalogReloaded[1].createdAt, 1);
const exportedWithCatalogs = JSON.parse(storageMod.exportAllLocalDataJson());
assert.deepEqual(exportedWithCatalogs.remoteCatalogs.map(c => c.id), ['catalog_2', 'catalog_1'], 'Backups carry the remote catalogs');
assert.deepEqual(Object.keys(exportedWithCatalogs.remoteCatalogs[0]).sort(), ['createdAt', 'id', 'title', 'url'], 'Same four fields as the Android RemoteCatalogSource');
assert.equal(exportedWithCatalogs.pdfImports.length, 0, 'Restoring an old backup above cleared the PDF import tasks');
storageMod.deleteRemoteCatalog('catalog_2');
storageMod.deleteRemoteCatalog('not-there');
assert.deepEqual(storageMod.loadRemoteCatalogs().map(c => c.id), ['catalog_1'], 'Deleting an unknown catalog changes nothing');
// 恢复带 remoteCatalogs 的备份：缺的字段补默认值，没有 id 的条目和不是对象的行丢掉
assert.equal(storageMod.importAllLocalDataJson(JSON.stringify({
  version: '1.0.0',
  remoteCatalogs: [
    { id: 'catalog_9', url: 'https://api.github.com/repos/o/r/contents?ref=main', createdAt: 5 },
    { noId: true },
    'junk'
  ]
})), true);
const restoredCatalogs = storageMod.loadRemoteCatalogs();
assert.equal(restoredCatalogs.length, 1);
assert.equal(restoredCatalogs[0].id, 'catalog_9');
assert.equal(restoredCatalogs[0].title, '');
assert.equal(restoredCatalogs[0].url, 'https://api.github.com/repos/o/r/contents?ref=main');
assert.equal(restoredCatalogs[0].createdAt, 5);
// 旧备份没有 remoteCatalogs 字段：恢复后目录为空
assert.equal(storageMod.importAllLocalDataJson(JSON.stringify({
  version: '1.0.0', articles: [], homeworks: [], libraryItems: [], settings: {}, pdfImports: []
})), true);
assert.equal(storageMod.loadRemoteCatalogs().length, 0, 'Old backups without remoteCatalogs decode as an empty list');
assert.equal(storageMod.importAllLocalDataJson('not json'), false);
assert.equal(storageMod.loadRemoteCatalogs().length, 0, 'A failed import leaves the catalogs untouched');
console.log('   PASSED storage.uts');

console.log('7.1) Testing services/homeListMemory.uts (the remembered conditions and position live in local storage under readcraft_home_list_state)...');
const homeService = loadUtsModule('services/homeListMemory.uts', {
  parseHomeListState: HM.parseHomeListState,
  defaultHomeListState: HM.defaultHomeListState,
  uni: uniStub,
  JSON: utsJson
});
assert.deepEqual(homeService.loadHomeListState(), defaultState, 'Nothing stored yet → defaults');
homeService.saveHomeListState(fullState);
assert.equal(memStore.get('readcraft_home_list_state'), JSON.stringify(fullState), 'Stored under readcraft_home_list_state as plain JSON');
assert.deepEqual(JSON.parse(memStore.get('readcraft_home_list_state')), {
  options: { query: '风', tags: ['语文·一年级上册', '未分类'], lang: 'ZH', sources: ['背诵库'], onlyWithErrors: true, onlyPracticed: false, sort: 'TITLE', reverse: true },
  filter: 'practice', anchorId: 'a2', anchorIndex: 2, anchorOffset: 30
}, 'Same shape as the JSON in spec 4.6 (options carry reverse)');
assert.deepEqual(homeService.loadHomeListState(), fullState, 'Round trip through uni.getStorageSync / setStorageSync');
// 读不出来、格式不对就当没有
memStore.set('readcraft_home_list_state', 'not json');
assert.deepEqual(homeService.loadHomeListState(), defaultState, 'Corrupted storage → defaults');
memStore.set('readcraft_home_list_state', '');
assert.deepEqual(homeService.loadHomeListState(), defaultState, 'An empty string → defaults');
memStore.delete('readcraft_home_list_state');
assert.deepEqual(homeService.loadHomeListState(), defaultState, 'Missing key → defaults');
// 这一份不进备份：导出的 JSON 里没有它
memStore.set('readcraft_home_list_state', JSON.stringify(fullState));
assert.equal(JSON.parse(storageMod.exportAllLocalDataJson()).hasOwnProperty('homeListState'), false, 'Backups do not carry the home list state');
console.log('   PASSED services/homeListMemory.uts');

console.log('7.5) Testing pdfImportEngine.uts (file tag, chunks, prompt, lesson parsing, merge, to article)...');
// 提示词、分块、解析规则与 Android 端 PdfImportEngineTest 的断言一一对应；
// 测试里的标题和正文都是现编的占位内容，不放任何教材课文。
const pdfEngine = loadUtsModule('utils/pdfImportEngine.uts', {
  extractJsonText: jsonMod.extractJsonText,
  repairJsonText: jsonMod.repairJsonText,
  detectLanguage: diffMod.detectLanguage,
  splitTextIntoSegmentsByBlankLine: pageMod.splitTextIntoSegmentsByBlankLine,
  countChars: lib.countChars,
  UTSJSONObject: FakeJSONObject,
  JSON: utsJson
});

// tagFromFileName_extractsSubjectAndGrade
assert.equal(pdfEngine.tagFromFileName('义务教育教科书·语文一年级上册.pdf'), '语文·一年级上册');
assert.equal(pdfEngine.tagFromFileName('义务教育教科书·语文三年级下册.pdf'), '语文·三年级下册');
assert.equal(pdfEngine.tagFromFileName('义务教育教科书·数学一年级上册.pdf'), '数学·一年级上册');
assert.equal(pdfEngine.tagFromFileName('英语.pdf'), '英语');
assert.equal(pdfEngine.tagFromFileName('我的课文合集.pdf'), 'PDF导入');
assert.equal(pdfEngine.tagFromFileName('部编版语文二年级上册.pdf'), '语文·二年级上册');
// 只有年级没有学科、只有学科没有年级、认不出来
assert.equal(pdfEngine.tagFromFileName('三年级练习册.pdf'), '教材·三年级');
assert.equal(pdfEngine.tagFromFileName(' 五年级数学.pdf '), '数学·五年级');
assert.equal(pdfEngine.tagFromFileName('高中语文必修上册.PDF'), '语文');
assert.equal(pdfEngine.tagFromFileName('统编版语文七年级下册.pdf.1'), '语文·七年级下册');
assert.equal(pdfEngine.tagFromFileName('我的篇目.docx'), 'PDF导入');
assert.equal(pdfEngine.tagFromFileName(''), 'PDF导入');
assert.equal(pdfEngine.isPdfFileName('a.pdf'), true);
assert.equal(pdfEngine.isPdfFileName('教材.PDF'), true);
assert.equal(pdfEngine.isPdfFileName('a.docx'), false);
assert.equal(pdfEngine.isPdfFileName('a.pdfx'), false);
assert.equal(pdfEngine.isPdfFileName('a.pdf.1'), false, 'Only a plain .pdf name starts a PDF import (same as Android)');

// chunkRanges_splitPagesWithShortLastChunk
assert.deepEqual(pdfEngine.chunkRanges(25, 10), [{ start: 0, end: 9 }, { start: 10, end: 19 }, { start: 20, end: 24 }]);
assert.deepEqual(pdfEngine.chunkRanges(3, 10), [{ start: 0, end: 2 }]);
assert.deepEqual(pdfEngine.chunkRanges(0), []);
assert.deepEqual(pdfEngine.chunkRanges(10), [{ start: 0, end: 9 }], 'Default chunk size is 10 pages');
assert.equal(pdfEngine.CHUNK_PAGES, 10);
assert.deepEqual(pdfEngine.chunkRanges(3, 0), [{ start: 0, end: 0 }, { start: 1, end: 1 }, { start: 2, end: 2 }], 'A chunk size below 1 counts as one page per chunk');

// buildUserPrompt_marksGlobalPageNumbers：页码从整本的书页号接着数，提示词原文与 Android 一致
const pdfPrompt = pdfEngine.buildUserPrompt([' 第一页正文 ', '第二页正文'], 10);
assert.ok(pdfPrompt.includes('【第11页】'));
assert.ok(pdfPrompt.includes('【第12页】'));
assert.ok(pdfPrompt.includes('第一页正文'));
assert.ok(pdfPrompt.includes('只输出 JSON 数组'));
assert.equal(pdfPrompt, [
  '下面是一本教材按页 OCR 得到的文字，页与页之间用【第N页】分隔。',
  '请找出其中适合朗读、背诵的课文篇目（现代文、古诗词、文言文、名句），忽略：目录、单元导语、生字表、拼音、注释、插图说明、课后练习、页眉页脚、页码。',
  '只输出 JSON 数组，每项格式：',
  '{"title":"课文标题（不带课号）","author":"作者，没有就空字符串","startPage":1,"endPage":2,"text":"课文正文，保留原文标点和换行，去掉拼音"}',
  '要求：',
  '1. 同一篇课文跨页时合并成一项，text 按原文顺序拼接。',
  '2. 不要把练习题、识字表、和大人一起读等算作课文。',
  '3. 如果这一段里没有课文，输出 []。',
  '',
  '【第11页】',
  '第一页正文',
  '',
  '【第12页】',
  '第二页正文'
].join('\n'));
assert.equal(pdfEngine.SYSTEM_PROMPT, '你是语文教材整理助手。只输出 JSON，不要输出任何解释或 Markdown 代码块。');

// parseLessons_acceptsFencedAndWrappedJsonAndFiltersBadRows
const filler = n => `这是第${n}段现编的示例正文，只用来跑单元测试。`;
const fenced = [
  '好的，结果如下：',
  '```json',
  '[',
  `  {"title":"1 示例篇目","author":"","startPage":2,"endPage":3,"text":"${filler(1)}"},`,
  `  {"title":"示例篇目二","author":" 示例作者 ","startPage":5,"endPage":5,"text":"${filler(2)}"},`,
  '  {"title":"","author":"","startPage":9,"endPage":9,"text":"没有标题的行要丢掉呀"},',
  '  {"title":"太短","author":"","startPage":1,"endPage":1,"text":"短"},',
  `  {"title":"页码越界","author":"","startPage":99,"endPage":120,"text":"${filler(3)}"}`,
  ']',
  '```'
].join('\n');
const parsedPdf = pdfEngine.parseLessons(fenced, 10);
assert.equal(parsedPdf.length, 3);
assert.equal(parsedPdf[0].title, '示例篇目');
assert.equal(parsedPdf[1].author, '示例作者');
assert.equal(parsedPdf[0].startPage, 2);
assert.equal(parsedPdf[0].endPage, 3);
// 页码超出总页数：夹到最后一页（Kotlin coerceIn 在 min > max 时取 max）
assert.equal(parsedPdf[2].startPage, 10);
assert.equal(parsedPdf[2].endPage, 10);
assert.equal(parsedPdf[2].text, filler(3));
assert.equal(parsedPdf[0].selected, true);
assert.equal(parsedPdf[0].importedArticleId, '');
assert.equal(new Set(parsedPdf.map(l => l.id)).size, 3, 'Lesson ids are unique inside a chunk');
assert.ok(parsedPdf.every(l => /^lesson_\d+_\d+$/.test(l.id)), 'Lesson id = lesson_<startPage>_<title hash>');
// 同一标题再解析一次得到相同的 id；标题不同 id 就不同
const reparsed = pdfEngine.parseLessons(`[{"title":"第5课 示例篇目二","startPage":5,"text":"${filler(2)}"}]`, 10);
assert.equal(reparsed.length, 1);
assert.equal(reparsed[0].id, parsedPdf[1].id);
assert.notEqual(parsedPdf[0].id, parsedPdf[1].id);
const wrappedPdf = `{"lessons":[{"title":"示例篇目三","startPage":1,"endPage":1,"text":"${filler(4)}"}]}`;
assert.equal(pdfEngine.parseLessons(wrappedPdf, 5).length, 1);
assert.equal(pdfEngine.parseLessons(wrappedPdf, 5)[0].title, '示例篇目三');
assert.deepEqual(pdfEngine.parseLessons('不是 JSON', 5), []);
assert.deepEqual(pdfEngine.parseLessons('', 5), []);
assert.deepEqual(pdfEngine.parseLessons('[]', 5), []);
assert.deepEqual(pdfEngine.parseLessons('{"lessons":"不是数组"}', 5), []);
assert.deepEqual(pdfEngine.parseLessons(`[{"title":"没有正文"}]`, 5), []);
// endPage 缺省等于 startPage；页码写成字符串也认；不是对象的行跳过
const loosePdf = pdfEngine.parseLessons(
  `["略",{"title":"示例篇目四","startPage":"4","text":"${filler(5)}"},{"title":"示例篇目五","startPage":6.7,"endPage":"-4","text":"${filler(6)}"}]`,
  8
);
assert.equal(loosePdf.length, 2);
assert.equal(loosePdf[0].startPage, 4);
assert.equal(loosePdf[0].endPage, 4);
assert.equal(loosePdf[1].startPage, 6);
assert.equal(loosePdf[1].endPage, 6, 'endPage below startPage is clamped up to startPage');
// 模型输出里的尾逗号、字符串里的裸换行：先按原文解析，不行就修复一遍再解析
const sloppyPdf = pdfEngine.parseLessons('[{"title":"示例篇目六","startPage":7,"endPage":7,"text":"第一行示例\n\n第二行示例内容",},]', 9);
assert.equal(sloppyPdf.length, 1);
assert.equal(sloppyPdf[0].text, '第一行示例\n\n第二行示例内容');

// normalizeTitle_stripsLessonNumbersAndBrackets
assert.equal(pdfEngine.normalizeTitle('1 示例篇目'), '示例篇目');
assert.equal(pdfEngine.normalizeTitle('第2课 示例篇目二'), '示例篇目二');
assert.equal(pdfEngine.normalizeTitle('课文3 示例篇目三'), '示例篇目三');
assert.equal(pdfEngine.normalizeTitle('《示例篇目四》'), '示例篇目四');
assert.equal(pdfEngine.normalizeTitle('  示例  篇目五  '), '示例 篇目五', 'Whitespace inside collapses to one space');
assert.equal(pdfEngine.normalizeTitle('一、示例篇目六'), '示例篇目六');
assert.equal(pdfEngine.normalizeTitle('5. 示例篇目七'), '示例篇目七');
assert.equal(pdfEngine.normalizeTitle('“「示例篇目八」”'), '示例篇目八');
assert.equal(pdfEngine.normalizeTitle('示例篇目'), '示例篇目', 'Plain titles stay as they are');
assert.equal(pdfEngine.normalizeTitle(`「${'长'.repeat(60)}」`).length, 40, 'Titles are cut to 40 characters');

// mergeLessons_joinsSameTitleAcrossChunkBoundary
const mkLesson = (id, title, text, startPage, endPage, author = '') => ({ id, title, author, text, startPage, endPage, selected: true, importedArticleId: '' });
const mergeInput = [
  mkLesson('c', '示例篇目二', '另一篇的正文内容。', 5, 5),
  mkLesson('b', '示例篇目', '第二段示例正文。', 4, 4),
  mkLesson('a', '示例篇目', '第一段示例正文。', 2, 3)
];
const mergedPdf = pdfEngine.mergeLessons(mergeInput, 8);
assert.equal(mergedPdf.length, 2);
assert.equal(mergedPdf[0].title, '示例篇目');
assert.equal(mergedPdf[0].id, 'a', 'The merged lesson keeps the id of the first part');
assert.equal(mergedPdf[0].startPage, 2);
assert.equal(mergedPdf[0].endPage, 4);
assert.equal(mergedPdf[0].text, '第一段示例正文。\n\n第二段示例正文。');
assert.equal(mergedPdf[1].title, '示例篇目二');
assert.equal(mergeInput.length, 3, 'mergeLessons must not mutate its input');
// 跨了三块的同名篇目接成一篇；页码范围取并集
const chained = pdfEngine.mergeLessons([
  mkLesson('x1', '示例篇目', '一。', 1, 2), mkLesson('x2', '示例篇目', '二。', 3, 4), mkLesson('x3', '示例篇目', '三。', 5, 6)
], 20);
assert.equal(chained.length, 1);
assert.equal(`${chained[0].startPage}-${chained[0].endPage}`, '1-6');
assert.equal(chained[0].text, '一。\n\n二。\n\n三。');
// 同标题但中间隔着别的页（不相连）不合并；页码相接但标题不同也不合并
assert.equal(pdfEngine.mergeLessons([mkLesson('p', '示例篇目', '甲。', 1, 1), mkLesson('q', '示例篇目', '乙。', 5, 5)], 9).length, 2);
assert.equal(pdfEngine.mergeLessons([mkLesson('p', '示例篇目', '甲。', 1, 1), mkLesson('q', '别的篇目', '乙。', 2, 2)], 9).length, 2);
// 一段已经包含另一段：取更长的，不重复拼；作者前一个没有就用后一个的；没有页码的永远算相连
const overlapping = pdfEngine.mergeLessons([
  mkLesson('s', '示例篇目', '前半句。', 1, 1, ''), mkLesson('t', '示例篇目', '前半句。后半句。', 2, 2, '示例作者')
], 9);
assert.equal(overlapping.length, 1);
assert.equal(overlapping[0].text, '前半句。后半句。');
assert.equal(overlapping[0].author, '示例作者');
assert.equal(overlapping[0].endPage, 2);
const noPage = pdfEngine.mergeLessons([mkLesson('u', '示例篇目', '甲。', 0, 0), mkLesson('v', '示例篇目', '乙。', 30, 30)], 9);
assert.equal(noPage.length, 1);
assert.equal(noPage[0].endPage, 9, 'endPage is capped at the page count');
// 排序：按起始页、结束页；没有页码的排在最后
const ordered = pdfEngine.mergeLessons([
  mkLesson('n', '无页码', '丙。', 0, 0), mkLesson('m', '第三篇', '乙。', 4, 4), mkLesson('l', '第一篇', '甲。', 2, 5)
], 9).map(l => l.title);
assert.deepEqual(ordered, ['第一篇', '第三篇', '无页码']);
assert.deepEqual(pdfEngine.mergeLessons([], 9), []);

// toArticle_usesLessonTitleTagAndBlankLinePages
const pdfArticle = pdfEngine.toArticle(
  mkLesson('x', '示例篇目', '第一段示例正文。\n\n第二段示例正文。', 1, 2), '语文·一年级上册', 42
);
assert.equal(pdfArticle.title, '示例篇目');
assert.equal(pdfArticle.tag, '语文·一年级上册');
assert.equal(pdfArticle.sourceType, pdfEngine.SOURCE_TYPE);
assert.equal(pdfArticle.sourceType, 'PDF 识别');
assert.equal(pdfArticle.lang, 'ZH');
assert.equal(pdfArticle.pages.length, 2);
assert.deepEqual(pdfArticle.pages, ['第一段示例正文。', '第二段示例正文。']);
assert.equal(pdfArticle.status, 'NEW');
assert.equal(pdfArticle.id, 'art_42_x');
assert.equal(pdfArticle.content, '第一段示例正文。\n\n第二段示例正文。');
assert.equal(pdfArticle.archived, false);
assert.equal(pdfArticle.sessions.length, 0);
assert.equal(pdfArticle.pendingErrors.length, 0);
// 没有空行的正文不预分段（朗读页按句子自动分）；标签为空用「PDF导入」；标题为空拿正文开头；英文自动判断
const plainPdfArticle = pdfEngine.toArticle(mkLesson('y', '示例篇目', 'One line of sample text.', 1, 1), '  ', 43);
assert.deepEqual(plainPdfArticle.pages, []);
assert.equal(plainPdfArticle.tag, 'PDF导入');
assert.equal(plainPdfArticle.lang, 'EN');
const untitledPdf = pdfEngine.toArticle(mkLesson('z', '', '这是一篇没有标题的示例正文内容。', 1, 1), '语文', 44);
assert.equal(untitledPdf.title, '这是一篇没有标题的示例正文内容。'.substring(0, 18));
assert.equal(untitledPdf.tag, '语文');

// 勾选、导入标记、拷贝
const selectionInput = [mkLesson('a', '甲', '甲的示例正文。', 1, 1), mkLesson('b', '乙', '乙的示例正文。', 2, 2)];
const afterToggle = pdfEngine.withLessonSelected(selectionInput, 'b', false);
assert.deepEqual(afterToggle.map(l => l.selected), [true, false]);
assert.deepEqual(selectionInput.map(l => l.selected), [true, true], 'withLessonSelected returns a new list');
const afterImport = pdfEngine.withLessonImported(afterToggle, 'a', 'art_1');
assert.equal(afterImport[0].importedArticleId, 'art_1');
assert.equal(afterImport[1].importedArticleId, '');
assert.equal(afterImport[1].selected, false, 'Other lessons keep their state');
const taskForCount = { id: 'pdf_1', status: 'ready', progressCurrent: 0, progressTotal: 0, stageLabel: '', lessons: afterImport };
assert.equal(pdfEngine.selectedCount(taskForCount), 0, 'Only checked, not-yet-imported lessons count');
assert.equal(pdfEngine.importedCount(taskForCount), 1);
assert.equal(pdfEngine.selectedCount({ ...taskForCount, lessons: afterToggle }), 1);
const taskCopy = pdfEngine.copyPdfImportTask({ ...pdfTask, lessons: selectionInput });
taskCopy.pages.push('新的一页');
taskCopy.lessons[0].title = '改过了';
assert.equal(pdfTask.pages.length, 2, 'copyPdfImportTask copies the pages array');
assert.equal(selectionInput[0].title, '甲', 'copyPdfImportTask copies the lessons');

// 状态文案与 Android 端 taskStatusLabel 一致
const mkTask = (status, extra = {}) => ({ id: 't', fileName: 'a.pdf', filePath: '', tag: '', status, progressCurrent: 0, progressTotal: 0, stageLabel: '', error: '', pageCount: 0, pages: [], lessons: [], createdAt: 0, updatedAt: 0, ...extra });
assert.equal(pdfEngine.taskStatusLabel(mkTask('pending')), '等待识别');
assert.equal(pdfEngine.taskStatusLabel(mkTask('ocr')), '正在识别文字…');
assert.equal(pdfEngine.taskStatusLabel(mkTask('splitting')), '正在拆分课文…');
assert.equal(pdfEngine.taskStatusLabel(mkTask('splitting', { progressCurrent: 3, progressTotal: 7 })), '正在拆分课文 3/7');
assert.equal(pdfEngine.taskStatusLabel(mkTask('ready', { lessons: selectionInput })), '找到 2 篇课文');
assert.equal(pdfEngine.taskStatusLabel(mkTask('importing')), '正在导入…');
assert.equal(pdfEngine.taskStatusLabel(mkTask('done', { lessons: afterImport })), '已导入 1 篇');
assert.equal(pdfEngine.taskStatusLabel(mkTask('failed')), '识别失败');
assert.equal(pdfEngine.taskStatusLabel(mkTask('cancelled')), '已取消');
assert.equal(pdfEngine.taskStatusLabel(mkTask('whatever', { stageLabel: '别的阶段' })), '别的阶段');
// v1.7 下载的几步，与 Android 端 taskStatusLabel 一致：进度大于 0 是百分比，否则「正在下载…」
assert.equal(pdfEngine.taskStatusLabel(mkTask('downloading')), '正在下载…');
assert.equal(pdfEngine.taskStatusLabel(mkTask('downloading', { progressCurrent: 45 })), '正在下载 45%');
assert.equal(pdfEngine.taskStatusLabel(mkTask('downloaded')), '已下载，还没有识别课文');
assert.equal(pdfEngine.taskStatusLabel(mkTask('download_failed')), '下载失败');
assert.equal(pdfEngine.taskStatusLabel(mkTask('download_failed', { stageLabel: '下载失败', error: '别的原因' })), '下载失败', 'The status label wins over the stage label');
assert.deepEqual(['pending', 'ocr', 'splitting', 'importing'].map(s => pdfEngine.isPdfImportProcessing(s)), [true, true, true, true]);
assert.deepEqual(['ready', 'done', 'failed', 'cancelled'].map(s => pdfEngine.isPdfImportProcessing(s)), [false, false, false, false]);
// 下载中不交给识别队列，但也在进行中（列表里转圈）
assert.deepEqual(['downloading', 'downloaded', 'download_failed', 'pending'].map(s => pdfEngine.isPdfDownloading(s)), [true, false, false, false]);
assert.deepEqual(['downloading', 'downloaded', 'download_failed'].map(s => pdfEngine.isPdfImportProcessing(s)), [false, false, false]);
assert.equal(pdfEngine.processingTitle('downloading'), '正在下载…');
// 拷贝任务时新的两个字段也要带上（否则重试一次就把下载地址丢了，目录里会再下载一遍）
const copiedDownloadTask = pdfEngine.copyPdfImportTask({ ...pdfTask, sourceUrl: 'https://e.com/a.pdf', startAfterDownload: true });
assert.equal(copiedDownloadTask.sourceUrl, 'https://e.com/a.pdf');
assert.equal(copiedDownloadTask.startAfterDownload, true);
// 进行中的标题与进度
assert.equal(pdfEngine.processingTitle('pending'), '准备开始识别…');
assert.equal(pdfEngine.processingTitle('ocr'), '正在识别整本文字…');
assert.equal(pdfEngine.processingTitle('splitting'), '正在拆分课文…');
assert.equal(pdfEngine.processingTitle('importing'), '正在导入…');
assert.equal(pdfEngine.progressPercent(mkTask('splitting', { progressCurrent: 2, progressTotal: 5 })), 40);
assert.equal(pdfEngine.progressPercent(mkTask('splitting', { progressCurrent: 7, progressTotal: 7 })), 100);
assert.equal(pdfEngine.progressPercent(mkTask('splitting', { progressCurrent: 0, progressTotal: 0 })), 0, 'No total yet: the bar is indeterminate');
assert.equal(pdfEngine.progressPercent(mkTask('ocr')), 0);
assert.equal(pdfEngine.progressPercent(mkTask('splitting', { progressCurrent: -3, progressTotal: 5 })), 0);
// 下载阶段：进度就是记录里的百分比，夹在 0..100；还没开始（0）时界面画来回走的一段
assert.equal(pdfEngine.progressPercent(mkTask('downloading', { progressCurrent: 37 })), 37);
assert.equal(pdfEngine.progressPercent(mkTask('downloading', { progressCurrent: 150 })), 100);
assert.equal(pdfEngine.progressPercent(mkTask('downloading', { progressCurrent: -4 })), 0);
assert.equal(pdfEngine.progressPercent(mkTask('downloading', { progressCurrent: 12.9 })), 12);
assert.equal(pdfEngine.progressPercent(mkTask('downloading')), 0);
// 课文一行的信息
assert.equal(pdfEngine.pageLabel(mkLesson('a', '甲', '甲。', 2, 3)), '第 2–3 页');
assert.equal(pdfEngine.pageLabel(mkLesson('a', '甲', '甲。', 5, 5)), '第 5 页');
assert.equal(pdfEngine.pageLabel(mkLesson('a', '甲', '甲。', 0, 0)), '');
assert.equal(pdfEngine.lessonMeta(mkLesson('a', '甲', '天地玄黄 宇宙洪荒', 2, 3, '示例作者')), '示例作者 · 第 2–3 页 · 8 字');
assert.equal(pdfEngine.lessonMeta(mkLesson('a', '甲', '天地玄黄', 0, 0)), '4 字');
console.log('   PASSED pdfImportEngine.uts');

console.log('7.6) Testing remoteCatalogEngine.uts (GitHub URL rules, GitHub page → embedded tree, contents API / JSON index listing, size, tag, messages)...');
// 地址转换、网页目录解析、目录解析、大小和标签的断言与 Android 端 RemoteCatalogEngineTest 一一对应；
// 目录条目都是现编的占位内容（仓库是 o/r），不放任何教材目录或教材文件。
const remoteEngine = loadUtsModule('utils/remoteCatalogEngine.uts', {
  tagFromFileName: pdfEngine.tagFromFileName,
  taskStatusLabel: pdfEngine.taskStatusLabel,
  UTSJSONObject: FakeJSONObject,
  JSON: utsJson
});

// normalizeSourceUrl_keepsGithubWebAndUsesHeadForRepoRoot
assert.equal(
  remoteEngine.normalizeSourceUrl('https://github.com/TapXWorld/ChinaTextbook/tree/master/小学/语文/统编版'),
  'https://github.com/TapXWorld/ChinaTextbook/tree/master/小学/语文/统编版',
  'A GitHub web folder stays as it is: the page is read directly instead of the rate-limited API'
);
assert.equal(
  remoteEngine.normalizeSourceUrl('https://github.com/owner/repo'),
  'https://github.com/owner/repo/tree/HEAD',
  'A bare repository becomes the default branch page'
);
assert.equal(
  remoteEngine.normalizeSourceUrl('https://api.github.com/repos/owner/repo/contents/docs?ref=main'),
  'https://api.github.com/repos/owner/repo/contents/docs?ref=main'
);
assert.equal(remoteEngine.normalizeSourceUrl(' https://example.com/index.json '), 'https://example.com/index.json');
assert.equal(remoteEngine.normalizeSourceUrl('ftp://example.com/index.json'), '');
assert.equal(remoteEngine.normalizeSourceUrl('not a url'), '');
assert.equal(remoteEngine.normalizeSourceUrl(''), '');
// 末尾斜杠、.git 后缀的仓库根也进默认分支；网页目录末尾的斜杠、http、多级中文路径都原样保留
assert.equal(remoteEngine.normalizeSourceUrl('https://github.com/owner/repo/'), 'https://github.com/owner/repo/tree/HEAD');
assert.equal(remoteEngine.normalizeSourceUrl('https://github.com/owner/repo.git'), 'https://github.com/owner/repo/tree/HEAD');
assert.equal(remoteEngine.normalizeSourceUrl('http://github.com/owner/repo'), 'https://github.com/owner/repo/tree/HEAD');
assert.equal(remoteEngine.normalizeSourceUrl(' https://github.com/o/r '), 'https://github.com/o/r/tree/HEAD');
assert.equal(remoteEngine.normalizeSourceUrl('https://github.com/owner/repo/tree/HEAD'), 'https://github.com/owner/repo/tree/HEAD');
assert.equal(remoteEngine.normalizeSourceUrl('https://github.com/owner/repo/tree/main/'), 'https://github.com/owner/repo/tree/main/');
assert.equal(remoteEngine.normalizeSourceUrl('https://github.com/owner/repo.git/tree/dev'), 'https://github.com/owner/repo.git/tree/dev');
assert.equal(
  remoteEngine.normalizeSourceUrl('  https://github.com/TapXWorld/ChinaTextbook/tree/master/小学/语文/统编版/  '),
  'https://github.com/TapXWorld/ChinaTextbook/tree/master/小学/语文/统编版/'
);
assert.equal(
  remoteEngine.normalizeSourceUrl('http://github.com/o/r/tree/main/语文/一年级'),
  'http://github.com/o/r/tree/main/语文/一年级'
);
assert.equal(remoteEngine.normalizeSourceUrl('https://github.com/o/r/tree/main/📚'), 'https://github.com/o/r/tree/main/📚');
// 写成 https://api.github.com/repos/o/r/contents/path（没有 ?ref）也原样请求
assert.equal(remoteEngine.normalizeSourceUrl('https://api.github.com/repos/o/r/contents'), 'https://api.github.com/repos/o/r/contents');

// parseGithubWebUrl_splitsOwnerRepoRefAndPath
const webRef = remoteEngine.parseGithubWebUrl('https://github.com/TapXWorld/ChinaTextbook/tree/master/小学/语文/统编版');
assert.deepEqual(
  { owner: webRef.owner, repo: webRef.repo, ref: webRef.ref, path: webRef.path },
  { owner: 'TapXWorld', repo: 'ChinaTextbook', ref: 'master', path: '小学/语文/统编版' }
);
const headRef = remoteEngine.parseGithubWebUrl(' https://github.com/owner/repo/tree/HEAD/ ');
assert.deepEqual(
  { owner: headRef.owner, repo: headRef.repo, ref: headRef.ref, path: headRef.path },
  { owner: 'owner', repo: 'repo', ref: 'HEAD', path: '' },
  'tree/HEAD has no path; the slashes at both ends are dropped'
);
const dotGitRef = remoteEngine.parseGithubWebUrl('https://github.com/owner/repo.git/tree/dev/docs/');
assert.deepEqual({ owner: dotGitRef.owner, repo: dotGitRef.repo, ref: dotGitRef.ref, path: dotGitRef.path }, { owner: 'owner', repo: 'repo', ref: 'dev', path: 'docs' });
assert.equal(remoteEngine.parseGithubWebUrl('https://github.com/o/r/tree/main/%E4%B8%80%E5%B9%B4%E7%BA%A7').path, '%E4%B8%80%E5%B9%B4%E7%BA%A7', 'The path is taken as written; GitHub pages accept encoded paths');
// 不是 tree 页面的地址不算 GitHub 网页目录
assert.equal(remoteEngine.parseGithubWebUrl('https://github.com/owner/repo'), null);
assert.equal(remoteEngine.parseGithubWebUrl('https://github.com/owner/repo/blob/main/a.pdf'), null);
assert.equal(remoteEngine.parseGithubWebUrl('https://api.github.com/repos/owner/repo/contents/docs?ref=main'), null);
assert.equal(remoteEngine.parseGithubWebUrl('https://example.com/index.json'), null);
assert.equal(remoteEngine.parseGithubWebUrl(''), null);

// isGithubApiUrl
assert.equal(remoteEngine.isGithubApiUrl('https://api.github.com/repos/o/r/contents/docs?ref=main'), true);
assert.equal(remoteEngine.isGithubApiUrl('https://api.github.com/repos/o/r/contents'), true);
assert.equal(remoteEngine.isGithubApiUrl(' https://api.github.com/repos/o/r/contents/a/b '), true);
assert.equal(remoteEngine.isGithubApiUrl('https://github.com/o/r/tree/main'), false);
assert.equal(remoteEngine.isGithubApiUrl('https://raw.githubusercontent.com/o/r/main/a.pdf'), false);
assert.equal(remoteEngine.isGithubApiUrl('https://example.com/index.json'), false);

// githubApiUrlOf_buildsContentsApiUrl（只有浏览器端用得到：浏览器读不了 github.com 的网页）
assert.equal(remoteEngine.githubApiUrlOf('https://github.com/owner/repo/tree/main'), 'https://api.github.com/repos/owner/repo/contents/?ref=main');
assert.equal(remoteEngine.githubApiUrlOf('https://github.com/owner/repo/tree/HEAD'), 'https://api.github.com/repos/owner/repo/contents/?ref=HEAD');
assert.equal(remoteEngine.githubApiUrlOf('https://github.com/owner/repo/tree/main/'), 'https://api.github.com/repos/owner/repo/contents/?ref=main');
assert.equal(remoteEngine.githubApiUrlOf('https://github.com/owner/repo.git/tree/dev'), 'https://api.github.com/repos/owner/repo/contents/?ref=dev');
assert.equal(remoteEngine.githubApiUrlOf('https://github.com/owner/repo.git/tree/dev/docs'), 'https://api.github.com/repos/owner/repo/contents/docs?ref=dev');
assert.equal(
  remoteEngine.githubApiUrlOf('http://github.com/o/r/tree/main/语文/一年级'),
  'https://api.github.com/repos/o/r/contents/%E8%AF%AD%E6%96%87/%E4%B8%80%E5%B9%B4%E7%BA%A7?ref=main'
);
// 只有字母、数字和 . - * _ 原样保留；空格 ~ ! ( ) 等都写成大写的 %XX
assert.equal(
  remoteEngine.githubApiUrlOf('https://github.com/o/r/tree/main/a b/~c!/d*e(f)g.h-i_j'),
  'https://api.github.com/repos/o/r/contents/a%20b/%7Ec%21/d*e%28f%29g.h-i_j?ref=main'
);
// 表情这类四字节的字符按 UTF-8 编码成 4 个字节
assert.equal(
  remoteEngine.githubApiUrlOf('https://github.com/o/r/tree/main/📚'),
  'https://api.github.com/repos/o/r/contents/%F0%9F%93%9A?ref=main'
);
assert.equal(remoteEngine.githubApiUrlOf('https://github.com/owner/repo'), '');
assert.equal(remoteEngine.githubApiUrlOf('https://api.github.com/repos/o/r/contents'), '');

// parseGithubTreeHtml_readsEmbeddedTreeAndBuildsRawUrls
/** 和 Java URLEncoder 一致的逐段编码，用来核对拼出来的地址 */
const urlEncoded = text => encodeURIComponent(text).replace(/[!'()*]/g, ch => '%' + ch.charCodeAt(0).toString(16).toUpperCase());
/** 拼一个 GitHub 目录页：前面有别的 <script>，嵌入的目录数据在后面 */
const githubTreePage = (embeddedJson, attributes = 'type="application/json" data-target="react-app.embeddedData"') => [
  '<!DOCTYPE html><html lang="zh-CN"><head>',
  '<script src="https://github.githubassets.com/assets/example-abc.js"></script>',
  '<script type="application/json" data-target="react-partial.embeddedData">{"payload":{"something":"else &quot;quoted&quot;"}}</script>',
  '</head><body>',
  `<script ${attributes}>${embeddedJson}</script>`,
  '<div class="file-wrap">示例页面</div>',
  '</body></html>'
].join('\n');
const treeRouteJson = route => JSON.stringify({ payload: { codeViewTreeRoute: route } });
const TREE_URL = 'https://github.com/o/r/tree/master/示例目录/语文/一年级';
const treeJson = treeRouteJson({
  path: '示例目录/语文/一年级',
  refInfo: { name: 'master', refType: 'branch', currentOid: 'abc123' },
  tree: {
    items: [
      { name: '示例教材三年级上册.pdf', path: '示例目录/语文/一年级/示例教材三年级上册.pdf', contentType: 'file' },
      { name: '子目录', path: '示例目录/语文/一年级/子目录', contentType: 'directory' }
    ]
  }
});
const treeListing = remoteEngine.parseGithubTreeHtml(githubTreePage(treeJson), TREE_URL);
assert.notEqual(treeListing, null);
assert.equal(treeListing.items.length, 2);
assert.equal(treeListing.items[0].kind, 'pdf');
assert.equal(treeListing.items[0].name, '示例教材三年级上册.pdf');
assert.ok(treeListing.items[0].url.startsWith('https://raw.githubusercontent.com/o/r/abc123/'));
assert.ok(treeListing.items[0].url.endsWith('.pdf'));
assert.equal(treeListing.items[1].kind, 'dir');
assert.ok(treeListing.items[1].url.includes('/tree/abc123/'));
assert.equal(remoteEngine.parseGithubTreeHtml('<html></html>', 'https://github.com/o/r/tree/master'), null);
// 地址用提交号（不是分支名）、路径逐段编码；网页里没有文件大小，size 一律是 0；标题取地址路径的最后一段
const treePrefix = `${urlEncoded('示例目录')}/${urlEncoded('语文')}/${urlEncoded('一年级')}`;
assert.equal(treeListing.items[0].url, `https://raw.githubusercontent.com/o/r/abc123/${treePrefix}/${urlEncoded('示例教材三年级上册.pdf')}`);
assert.equal(treeListing.items[1].url, `https://github.com/o/r/tree/abc123/${treePrefix}/${urlEncoded('子目录')}`);
assert.equal(treeListing.items[0].size, 0);
assert.equal(treeListing.items[1].size, 0);
assert.equal(treeListing.title, '一年级');
assert.equal(treeListing.sourceUrl, TREE_URL);
// <script> 标签里属性的先后无所谓；这个标记必须是 <script> 标签的属性
const swappedAttrs = remoteEngine.parseGithubTreeHtml(githubTreePage(treeJson, 'data-target="react-app.embeddedData" type="application/json"'), TREE_URL);
assert.equal(swappedAttrs.items.length, 2, 'Attribute order inside the <script> tag does not matter');
assert.equal(remoteEngine.parseGithubTreeHtml(`<div data-target="react-app.embeddedData">${treeJson}</div>`, TREE_URL), null);
assert.equal(remoteEngine.parseGithubTreeHtml(`<script>var target = 'react-app.embeddedData'; var data = ${treeJson};</script>`, TREE_URL), null, 'Only the tagged script counts');

// 网页把 " & < > 写成实体时先还原再解析；&amp; 最后还原，名字里本来写着 &lt; 的不会被再还原一次
const escapeHtml = text => text.replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const escapedListing = remoteEngine.parseGithubTreeHtml(githubTreePage(`\n  ${escapeHtml(treeJson)}\n`), TREE_URL);
assert.deepEqual(
  escapedListing.items.map(it => [it.kind, it.name, it.url]),
  treeListing.items.map(it => [it.kind, it.name, it.url]),
  'Entity-escaped embedded data decodes to the same listing'
);
const ampJson = treeRouteJson({
  refInfo: { name: 'master', currentOid: 'abc123' },
  tree: {
    items: [
      { name: '甲 & 乙.pdf', path: 'a & b/甲 & 乙.pdf', contentType: 'file' },
      { name: '写着 &lt; 和 &quot; 的示例.pdf', path: 'x/写着 &lt; 和 &quot; 的示例.pdf', contentType: 'file' }
    ]
  }
});
const ampListing = remoteEngine.parseGithubTreeHtml(githubTreePage(escapeHtml(ampJson)), 'https://github.com/o/r/tree/master');
assert.deepEqual(ampListing.items.map(it => it.name), ['甲 & 乙.pdf', '写着 &lt; 和 &quot; 的示例.pdf']);
assert.equal(ampListing.items[0].url, 'https://raw.githubusercontent.com/o/r/abc123/a%20%26%20b/%E7%94%B2%20%26%20%E4%B9%99.pdf');

// 只留子目录和 .pdf 的文件：其他文件、快捷方式、子模块、缺名字 / 缺路径 / 缺类型的行、不是对象的行都跳过
const mixedListing = remoteEngine.parseGithubTreeHtml(githubTreePage(treeRouteJson({
  refInfo: { name: 'main', currentOid: 'fff000' },
  tree: {
    items: [
      { name: '示例.pdf', path: 'a/示例.pdf', contentType: 'file' },
      { name: '说明.md', path: 'a/说明.md', contentType: 'file' },
      { name: '大写.PDF', path: 'a/大写.PDF', contentType: 'file' },
      { name: '快捷方式.pdf', path: 'a/快捷方式.pdf', contentType: 'symlink' },
      { name: '子模块', path: 'a/子模块', contentType: 'submodule' },
      { name: '', path: 'a/没有名字.pdf', contentType: 'file' },
      { name: '没有路径.pdf', path: '', contentType: 'file' },
      { name: '没有类型.pdf', path: 'a/没有类型.pdf' },
      'junk', 42, null
    ]
  }
})), 'https://github.com/o/r/tree/main/a');
assert.deepEqual(mixedListing.items.map(it => [it.kind, it.name, it.url]), [
  ['pdf', '示例.pdf', 'https://raw.githubusercontent.com/o/r/fff000/a/%E7%A4%BA%E4%BE%8B.pdf'],
  ['pdf', '大写.PDF', 'https://raw.githubusercontent.com/o/r/fff000/a/%E5%A4%A7%E5%86%99.PDF']
]);

// 条目地址里的 ref：提交号 → 分支名 → 地址里的那一段；标题：路径最后一段（解码）→ 分支名 → 主机名
const oneItemJson = refInfo => treeRouteJson(Object.assign({ tree: { items: [{ name: '示例.pdf', path: '示例.pdf', contentType: 'file' }] } }, refInfo == null ? {} : { refInfo }));
const nameOnly = remoteEngine.parseGithubTreeHtml(githubTreePage(oneItemJson({ name: 'dev', refType: 'branch' })), 'https://github.com/o/r/tree/master');
assert.equal(nameOnly.items[0].url, 'https://raw.githubusercontent.com/o/r/dev/%E7%A4%BA%E4%BE%8B.pdf', 'Without a commit id the branch name is used');
const urlRefOnly = remoteEngine.parseGithubTreeHtml(githubTreePage(oneItemJson(null)), 'https://github.com/o/r/tree/v1.2');
assert.equal(urlRefOnly.items[0].url, 'https://raw.githubusercontent.com/o/r/v1.2/%E7%A4%BA%E4%BE%8B.pdf', 'Without refInfo the ref from the address is used');
assert.equal(urlRefOnly.title, 'github.com', 'Without a path or branch name the title falls back to the host');
const headRefOnly = remoteEngine.parseGithubTreeHtml(githubTreePage(oneItemJson(null)), 'https://github.com/o/r/tree/HEAD/');
assert.equal(headRefOnly.items[0].url, 'https://raw.githubusercontent.com/o/r/HEAD/%E7%A4%BA%E4%BE%8B.pdf');
const rootListing = remoteEngine.parseGithubTreeHtml(githubTreePage(treeRouteJson({
  path: '/',
  refInfo: { name: 'main', refType: 'branch', currentOid: 'def456' },
  tree: { items: [{ name: '示例目录', path: '示例目录', contentType: 'directory' }], totalCount: 1 }
})), 'https://github.com/o/r/tree/main');
assert.equal(rootListing.title, 'main', 'The repository root has no path, so the branch name is the title');
assert.equal(rootListing.items[0].url, 'https://github.com/o/r/tree/def456/%E7%A4%BA%E4%BE%8B%E7%9B%AE%E5%BD%95');
// 真实的 tree/HEAD 页面：refInfo.name 是一串提交号、refType 是 tree（仓库没有给分支名），不能拿来当标题，退回主机名；
// 条目的地址照常用这串提交号
const HEAD_SHA = 'a1b2c3d4e5f60718293a4b5c6d7e8f90a1b2c3d4';
const headPageListing = remoteEngine.parseGithubTreeHtml(githubTreePage(treeRouteJson({
  path: '/',
  refInfo: { name: HEAD_SHA, refType: 'tree', currentOid: HEAD_SHA, canEdit: false },
  tree: { items: [{ name: '示例目录', path: '示例目录', contentType: 'directory' }], totalCount: 1 }
})), 'https://github.com/o/r/tree/HEAD');
assert.equal(headPageListing.title, 'github.com', 'A commit id is not a title: the default branch page falls back to the host');
assert.equal(headPageListing.items[0].url, `https://github.com/o/r/tree/${HEAD_SHA}/%E7%A4%BA%E4%BE%8B%E7%9B%AE%E5%BD%95`);
// 地址直接写着提交号（refType 是 commit）：同样不把提交号当标题
const commitPageListing = remoteEngine.parseGithubTreeHtml(githubTreePage(treeRouteJson({
  refInfo: { name: HEAD_SHA, refType: 'commit', currentOid: HEAD_SHA },
  tree: { items: [{ name: '示例目录', path: '示例目录', contentType: 'directory' }] }
})), `https://github.com/o/r/tree/${HEAD_SHA}`);
assert.equal(commitPageListing.title, 'github.com');
// 写明分支的页面照旧用分支名当标题
const branchPageListing = remoteEngine.parseGithubTreeHtml(githubTreePage(treeRouteJson({
  refInfo: { name: 'main', refType: 'branch', currentOid: HEAD_SHA },
  tree: { items: [{ name: '示例目录', path: '示例目录', contentType: 'directory' }] }
})), 'https://github.com/o/r/tree/main');
assert.equal(branchPageListing.title, 'main');
const encodedPathListing = remoteEngine.parseGithubTreeHtml(githubTreePage(treeJson), `https://github.com/o/r/tree/master/${treePrefix}`);
assert.equal(encodedPathListing.title, '一年级', 'A percent-encoded path is decoded for the title');
assert.equal(remoteEngine.parseGithubTreeHtml(githubTreePage(treeJson), 'https://github.com/o/r/tree/master/100%').title, '100%', 'A broken escape does not crash: the title stays as written');
assert.equal(remoteEngine.parseGithubTreeHtml(githubTreePage(treeJson), '  ' + TREE_URL + '  ').title, '一年级', 'Spaces around the address are ignored');

// 没有这一层数据、数据坏了、地址不是 tree 页面：返回 null，界面提示「没有读到目录数据」
// 没有 tree.items 是空目录（0 条，不是 null）
const emptyTree = remoteEngine.parseGithubTreeHtml(githubTreePage(treeRouteJson({ refInfo: { name: 'main' }, tree: { items: [] } })), 'https://github.com/o/r/tree/main/空目录');
assert.deepEqual(emptyTree.items, []);
assert.equal(emptyTree.title, '空目录');
const noTree = remoteEngine.parseGithubTreeHtml(githubTreePage(treeRouteJson({ refInfo: { name: 'main' } })), 'https://github.com/o/r/tree/main/空目录');
assert.notEqual(noTree, null);
assert.deepEqual(noTree.items, []);
assert.equal(remoteEngine.parseGithubTreeHtml(githubTreePage('{"payload":{"other":1}}'), TREE_URL), null, 'payload without codeViewTreeRoute');
assert.equal(remoteEngine.parseGithubTreeHtml(githubTreePage('{"title":"示例仓库"}'), TREE_URL), null, 'No payload at all');
assert.equal(remoteEngine.parseGithubTreeHtml(githubTreePage('[]'), TREE_URL), null, 'The embedded data must be an object');
assert.equal(remoteEngine.parseGithubTreeHtml(githubTreePage('{"payload":{"codeViewTreeRoute":'), TREE_URL), null, 'Broken JSON');
assert.equal(remoteEngine.parseGithubTreeHtml(githubTreePage('not json'), TREE_URL), null);
assert.equal(remoteEngine.parseGithubTreeHtml('', TREE_URL), null);
assert.equal(remoteEngine.parseGithubTreeHtml(githubTreePage(treeJson), 'https://github.com/o/r'), null, 'Only tree pages carry the data');
assert.equal(remoteEngine.parseGithubTreeHtml(githubTreePage(treeJson), 'https://api.github.com/repos/o/r/contents?ref=main'), null);
assert.equal(remoteEngine.parseGithubTreeHtml(githubTreePage(treeJson), 'https://example.com/index.json'), null);

// parseListing_readsGithubContentsApi
const githubListing = remoteEngine.parseListing([
  '[',
  '{"name":"小学","path":"小学","type":"dir","url":"https://api.github.com/repos/o/r/contents/小学?ref=master"},',
  '{"name":"语文一年级上册.pdf","path":"语文一年级上册.pdf","type":"file","size":10926278,',
  ' "url":"https://api.github.com/repos/o/r/contents/语文一年级上册.pdf?ref=master",',
  ' "download_url":"https://raw.githubusercontent.com/o/r/master/语文一年级上册.pdf"},',
  '{"name":"README.md","path":"README.md","type":"file","size":100,"url":"https://api.github.com/...","download_url":"https://raw.../README.md"}',
  ']'
].join('\n'), 'https://github.com/o/r');
assert.notEqual(githubListing, null);
assert.equal(githubListing.items.length, 2, 'Only folders and .pdf files are kept');
assert.equal(githubListing.items[0].kind, 'dir');
assert.equal(githubListing.items[0].name, '小学');
assert.equal(githubListing.items[0].url, 'https://api.github.com/repos/o/r/contents/小学?ref=master');
assert.equal(githubListing.items[0].size, 0);
assert.equal(githubListing.items[1].kind, 'pdf');
assert.equal(githubListing.items[1].name, '语文一年级上册.pdf');
assert.equal(githubListing.items[1].size, 10926278);
assert.ok(githubListing.items[1].url.endsWith('.pdf'));
assert.equal(githubListing.items[1].url, 'https://raw.githubusercontent.com/o/r/master/语文一年级上册.pdf', 'A PDF is downloaded through download_url');
assert.equal(githubListing.title, 'github.com', 'A GitHub folder without its own name falls back to the host');
assert.equal(githubListing.sourceUrl, 'https://github.com/o/r');
// 大小写成字符串也认，小数和认不出的当 0；没有 download_url 时退回 url；快捷方式、没有地址的、不是对象的行都跳过
const githubLoose = remoteEngine.parseListing(JSON.stringify([
  { name: ' 上册.PDF ', type: 'file', size: '2048', url: 'https://api.github.com/repos/o/r/contents/x?ref=main' },
  { name: '半本.pdf', type: 'file', size: 12.5, url: 'https://api.github.com/repos/o/r/contents/y?ref=main' },
  { name: '坏大小.pdf', type: 'file', size: 'abc', url: 'https://api.github.com/repos/o/r/contents/z?ref=main' },
  { name: '快捷方式.pdf', type: 'symlink', url: 'https://api.github.com/repos/o/r/contents/shortcut?ref=main' },
  { name: '没有地址.pdf', type: 'file', url: '' },
  'junk', 42, null,
  { type: 'dir', name: '子目录', url: 'https://api.github.com/repos/o/r/contents/sub?ref=main' }
]), 'https://github.com/o/r');
assert.deepEqual(githubLoose.items.map(it => [it.kind, it.name, it.size, it.url]), [
  ['pdf', '上册.PDF', 2048, 'https://api.github.com/repos/o/r/contents/x?ref=main'],
  ['pdf', '半本.pdf', 0, 'https://api.github.com/repos/o/r/contents/y?ref=main'],
  ['pdf', '坏大小.pdf', 0, 'https://api.github.com/repos/o/r/contents/z?ref=main'],
  ['dir', '子目录', 0, 'https://api.github.com/repos/o/r/contents/sub?ref=main']
]);

// parseListing_readsJsonIndex
const indexListing = remoteEngine.parseListing(
  '{"name":"我的教材","items":[{"title":"语文一年级上册","url":"https://example.com/a.pdf","size":12345678},{"title":"不是PDF","url":"https://example.com/b.txt"}]}',
  'https://example.com/index.json'
);
assert.notEqual(indexListing, null);
assert.equal(indexListing.title, '我的教材');
assert.equal(indexListing.items.length, 1);
assert.equal(indexListing.items[0].kind, 'pdf');
assert.equal(indexListing.items[0].size, 12345678);
assert.equal(indexListing.items[0].name, '语文一年级上册');
assert.equal(indexListing.items[0].url, 'https://example.com/a.pdf');
// 也接受直接的数组形式
const bareArray = remoteEngine.parseListing('[{"title":"x","url":"https://e.com/x.pdf"}]', 'https://e.com');
assert.equal(bareArray.items.length, 1);
assert.equal(bareArray.items[0].name, 'x');
assert.equal(bareArray.items[0].url, 'https://e.com/x.pdf');
assert.equal(bareArray.title, 'e.com');
assert.equal(remoteEngine.parseListing('{}', 'https://e.com'), null);
// 根上写 title、条目用 name 也可以；没有地址、不是 .pdf、不是对象的行跳过；没有 size 就是 0；没有名字用主机名
const indexLoose = remoteEngine.parseListing(JSON.stringify({
  title: '  ',
  items: [
    { name: ' 用 name 当标题 ', url: 'https://e.com/one.PDF', size: '4096' },
    { title: '没有大小', url: 'https://e.com/two.pdf' },
    { title: '没有地址' },
    { url: 'https://e.com/three.pdf' },
    { title: '网页', url: 'https://e.com/page.html' },
    'junk'
  ]
}), 'https://e.com/index.json');
assert.deepEqual(indexLoose.items.map(it => [it.name, it.url, it.size]), [
  ['用 name 当标题', 'https://e.com/one.PDF', 4096],
  ['没有大小', 'https://e.com/two.pdf', 0]
]);
assert.equal(indexLoose.title, 'e.com');
// 认不出的内容一律返回 null，界面提示「不是我们支持的目录」
assert.equal(remoteEngine.parseListing('not json', 'https://e.com'), null);
assert.equal(remoteEngine.parseListing('', 'https://e.com'), null);
assert.equal(remoteEngine.parseListing('   \n ', 'https://e.com'), null);
assert.equal(remoteEngine.parseListing('<html><body>不是目录的网页</body></html>', 'https://e.com'), null);
assert.equal(remoteEngine.parseListing('null', 'https://e.com'), null);
assert.equal(remoteEngine.parseListing('42', 'https://e.com'), null);
assert.equal(remoteEngine.parseListing('{"name":"有名字但没有 items"}', 'https://e.com'), null);
assert.equal(remoteEngine.parseListing('{"items":"不是数组"}', 'https://e.com'), null);
assert.deepEqual(remoteEngine.parseListing('[]', 'https://e.com').items, []);

// helpers_formatSizeAndTag
assert.equal(remoteEngine.displaySize(10_926_278), '10.4 MB');
assert.equal(remoteEngine.displaySize(12_288), '12 KB');
assert.equal(remoteEngine.displaySize(500), '500 B');
assert.equal(remoteEngine.displaySize(0), '');
assert.equal(remoteEngine.displaySize(1023), '1023 B');
assert.equal(remoteEngine.displaySize(1_048_576), '1.0 MB');
assert.equal(remoteEngine.displaySize(10_485_759), '10.0 MB', 'Just under 10 MB rounds to 10.0');
assert.equal(remoteEngine.displaySize(100 * 1024 * 1024), '100.0 MB');
assert.equal(remoteEngine.displaySize(-5), '', 'Unknown or invalid sizes show nothing');
assert.equal(remoteEngine.tagFor('义务教育教科书·语文一年级上册.pdf'), '语文·一年级上册');
assert.equal(remoteEngine.tagFor('部编版数学二年级上册.pdf'), '数学·二年级上册');
assert.equal(remoteEngine.tagFor('我的篇目.pdf'), 'PDF导入');
assert.equal(remoteEngine.tagFor('义务教育教科书·语文一年级上册.pdf'), pdfEngine.tagFromFileName('义务教育教科书·语文一年级上册.pdf'), 'tagFor reuses the PDF import engine');
assert.equal(remoteEngine.hostOf('https://example.com/index.json'), 'example.com');
assert.equal(remoteEngine.hostOf('https://e.com'), 'e.com');
assert.equal(remoteEngine.hostOf('https://example.com:8080/a/b?x=1#top'), 'example.com');
assert.equal(remoteEngine.hostOf('not a url'), '');

// 界面用的整理：子目录和 PDF 分开排序，面包屑，添加目录时存下来的一条
const dirItem = (name, url) => ({ name, url, kind: 'dir', size: 0 });
const pdfItem = (name, url, size = 0) => ({ name, url, kind: 'pdf', size });
const mixedItems = [pdfItem('乙.pdf', 'https://e.com/b.pdf', 2), dirItem('二年级', 'https://e.com/2'), dirItem('一年级', 'https://e.com/1'), pdfItem('甲.pdf', 'https://e.com/a.pdf', 1)];
assert.deepEqual(remoteEngine.sortedDirs(mixedItems).map(it => it.name), ['一年级', '二年级']);
assert.deepEqual(remoteEngine.sortedPdfs(mixedItems).map(it => it.name), ['乙.pdf', '甲.pdf']);
assert.equal(mixedItems.length, 4, 'sortedDirs / sortedPdfs must not mutate their input');
assert.deepEqual(remoteEngine.sortedDirs([]), []);
assert.equal(remoteEngine.breadcrumbText([
  { title: '示例目录', sourceUrl: 'https://github.com/o/r/tree/main', items: [] },
  { title: '', sourceUrl: 'https://api.github.com/repos/o/r/contents/sub?ref=main', items: [] }
]), '示例目录 / 目录');
assert.equal(remoteEngine.breadcrumbText([]), '');
const builtSource = remoteEngine.buildRemoteCatalogSource(1700000000000, ' https://example.com/index.json ', '  ', '我的教材');
assert.equal(builtSource.id, 'catalog_1700000000000');
assert.equal(builtSource.title, '我的教材', 'A blank display name falls back to the listing title');
assert.equal(builtSource.url, 'https://example.com/index.json');
assert.equal(builtSource.createdAt, 1700000000000);
assert.equal(remoteEngine.buildRemoteCatalogSource(1, 'https://github.com/o/r/tree/main', '自定义名字', '').title, '自定义名字');
assert.equal(remoteEngine.buildRemoteCatalogSource(2, 'https://github.com/o/r/tree/main', '', '').title, 'github.com', 'Without any name the host is used');

// 给家长看的提示与 Android 端逐条一致
assert.equal(remoteEngine.fetchErrorMessage(403), 'GitHub 接口请求太频繁，请过一会儿再试。');
assert.equal(remoteEngine.fetchErrorMessage(404), '目录不存在，或者这个仓库不是公开的。');
assert.equal(remoteEngine.fetchErrorMessage(503), '目录服务暂时不可用，请稍后再试。');
assert.equal(remoteEngine.fetchErrorMessage(418), '读取目录失败（418），请检查地址。');
// GitHub 网页：太频繁是 429；403 不代表限流，按普通的读取失败说
assert.equal(remoteEngine.fetchPageErrorMessage(429), 'GitHub 访问太频繁，请过一会儿再试。');
assert.equal(remoteEngine.fetchPageErrorMessage(403), '读取目录失败（403），请检查地址。');
assert.equal(remoteEngine.fetchPageErrorMessage(404), '目录不存在，或者这个仓库不是公开的。');
assert.equal(remoteEngine.fetchPageErrorMessage(500), '目录服务暂时不可用，请稍后再试。');
assert.equal(remoteEngine.fetchPageErrorMessage(418), '读取目录失败（418），请检查地址。');
// 下载失败的原因（v1.7）：404、403 各有一句，5xx 说服务暂时不可用，其余 4xx 和没见过的状态码是通用的一句
assert.equal(remoteEngine.downloadErrorMessage(502), '下载服务暂时不可用（502），请稍后再试。');
assert.equal(remoteEngine.downloadErrorMessage(500), '下载服务暂时不可用（500），请稍后再试。');
assert.equal(remoteEngine.downloadErrorMessage(599), '下载服务暂时不可用（599），请稍后再试。');
assert.equal(remoteEngine.downloadErrorMessage(404), '文件不存在（404），可能已经从目录里移走了。');
assert.equal(remoteEngine.downloadErrorMessage(403), '没有权限下载这个文件（403）。');
assert.equal(remoteEngine.downloadErrorMessage(418), '下载失败（418），请稍后再试。');
assert.equal(remoteEngine.downloadErrorMessage(400), '下载失败（400），请稍后再试。');
assert.equal(remoteEngine.downloadErrorMessage(429), '下载失败（429），请稍后再试。');
assert.equal(remoteEngine.downloadErrorMessage(302), '下载失败（302），请稍后再试。');
assert.equal(remoteEngine.DOWNLOAD_NETWORK_ERROR_MESSAGE, '下载失败：网络连接中断，请检查网络后再试。');
assert.equal(remoteEngine.EMPTY_DOWNLOAD_MESSAGE, '下载到的文件是空的，请换一个试试。');
assert.equal(remoteEngine.BAD_FILE_URL_MESSAGE, '这个文件的地址不对，请换一个试试。');
assert.equal(remoteEngine.DOWNLOAD_QUEUED_LABEL, '等待下载');
assert.equal(remoteEngine.DOWNLOAD_RUNNING_LABEL, '正在下载…');
assert.equal(remoteEngine.DOWNLOADED_LABEL, '已下载，还没有识别课文');
assert.equal(remoteEngine.DOWNLOAD_FAILED_LABEL, '下载失败');
// 值得自动重试的：网络断了 / 超时（没有状态码，按 0 算）、5xx、429；其余 4xx 重试也没用
assert.deepEqual([0, -1, 429, 500, 502, 503, 599].filter(s => remoteEngine.isRetryableDownloadStatus(s)), [0, -1, 429, 500, 502, 503, 599]);
assert.deepEqual([200, 301, 400, 401, 403, 404, 418, 600].filter(s => remoteEngine.isRetryableDownloadStatus(s)), []);
// 只认 http(s)
assert.deepEqual(['https://e.com/a.pdf', ' http://e.com/a.pdf ', 'HTTPS://e.com'].map(u => remoteEngine.isHttpUrl(u)), [true, true, true]);
assert.deepEqual(['ftp://e.com/a.pdf', 'e.com/a.pdf', '', '   '].map(u => remoteEngine.isHttpUrl(u)), [false, false, false, false]);

// isSameRemoteFile（规格 6.1，与 Android 端逐句一致）：地址都是现编的占位内容，仓库是 o/r
const SHA2 = '00ff00ff00ff00ff00ff00ff00ff00ff00ff00ff';
const raw = (ref, path) => `https://raw.githubusercontent.com/o/r/${ref}${path.length > 0 ? '/' + path : ''}`;
const sameFile = remoteEngine.isSameRemoteFile;
assert.equal(sameFile(raw(HEAD_SHA, 'a/b.pdf'), raw(HEAD_SHA, 'a/b.pdf')), true, 'The same commit-pinned address');
assert.equal(sameFile(`  ${raw(HEAD_SHA, 'a/b.pdf')}  `, `${raw(HEAD_SHA, 'a/b.pdf')}  `), true, 'Spaces at both ends are ignored');
// 按提交号固定的地址和带分支名的地址是同一份（目录页面给的下载地址按提交号固定，仓库一更新提交号就变）
assert.equal(sameFile(raw(HEAD_SHA, 'a/b.pdf'), raw('main', 'a/b.pdf')), true, 'Pinned vs branch name');
assert.equal(sameFile(raw('main', 'a/b.pdf'), raw(HEAD_SHA, 'a/b.pdf')), true, 'Either order');
assert.equal(sameFile(raw(HEAD_SHA, 'x/y/z.pdf'), raw('dev', 'x/y/z.pdf')), true, 'Branch names take exactly one segment');
assert.equal(sameFile(raw(HEAD_SHA, 'x/y.pdf'), raw('main', 'y.pdf')), false, 'Removing the branch name must leave the same path');
assert.equal(sameFile(raw(HEAD_SHA, 'a.pdf'), raw('main', 'main/a.pdf')), false);
assert.equal(sameFile(raw(HEAD_SHA, 'x/y.pdf'), raw('release-1.0', 'x/y.pdf')), true, 'A branch name may contain dots and dashes');
// 两边都是分支名：路径必须完全一样
assert.equal(sameFile(raw('main', 'a/b.pdf'), raw('main', 'a/b.pdf')), true);
assert.equal(sameFile(raw('main', 'a/b.pdf'), raw('dev', 'a/b.pdf')), false);
// 两边按不同的提交号固定、路径一样：算同一份
assert.equal(sameFile(raw(HEAD_SHA, 'a.pdf'), raw(SHA2, 'a.pdf')), true);
// 仓库不分大小写，路径分大小写
assert.equal(sameFile(`https://raw.githubusercontent.com/O/R/${HEAD_SHA}/a/b.pdf`, raw(HEAD_SHA, 'a/b.pdf')), true);
assert.equal(sameFile(raw(HEAD_SHA, 'a/B.pdf'), raw('main', 'a/b.pdf')), false);
assert.equal(sameFile(raw(HEAD_SHA, 'a/b.pdf'), `https://raw.githubusercontent.com/o/r2/${HEAD_SHA}/a/b.pdf`), false);
// 路径逐段百分号解码后比较；+ 就是 +（不是空格）
assert.equal(sameFile(raw(HEAD_SHA, '%E8%AF%AD%E6%96%87/%E4%B8%80%E5%B9%B4%E7%BA%A7.pdf'), raw('main', '语文/一年级.pdf')), true);
assert.equal(sameFile(raw(HEAD_SHA, '语文/一年级.pdf'), raw(SHA2, '%E8%AF%AD%E6%96%87/%E4%B8%80%E5%B9%B4%E7%BA%A7.pdf')), true);
assert.equal(sameFile(raw(HEAD_SHA, 'a+b.pdf'), raw('main', 'a%2Bb.pdf')), true);
assert.equal(sameFile(raw(HEAD_SHA, 'a%20b.pdf'), raw('main', 'a b.pdf')), true);
assert.equal(sameFile(raw(HEAD_SHA, 'a%20b.pdf'), raw('main', 'a+b.pdf')), false, '+ is not a space');
// 写得不规范的百分号编码原样比较；空段丢掉；只有第一段是 40 位提交号才算按提交号固定
assert.equal(sameFile(raw(HEAD_SHA, '100%.pdf'), raw('main', '100%.pdf')), true);
assert.equal(sameFile(raw(HEAD_SHA, '100%.pdf'), raw('main', '100.pdf')), false);
assert.equal(sameFile('https://raw.githubusercontent.com/o/r//main//a.pdf', raw(HEAD_SHA, 'a.pdf')), true);
assert.equal(sameFile(raw('main', `${HEAD_SHA}/a.pdf`), raw(HEAD_SHA, `${HEAD_SHA}/a.pdf`)), true, 'Only the first segment is looked at when telling a commit id from a branch name');
// 其他地址：去掉 # 后面部分后完全相同才算同一个，任一为空则不是；大小写、参数都算不同
assert.equal(sameFile('https://example.com/a.pdf', 'https://example.com/a.pdf'), true);
assert.equal(sameFile(' https://example.com/a.pdf ', 'https://example.com/a.pdf#page=2'), true);
assert.equal(sameFile('https://example.com/a.pdf', 'https://example.com/b.pdf'), false);
assert.equal(sameFile('https://example.com/a.pdf?v=1', 'https://example.com/a.pdf?v=2'), false);
assert.equal(sameFile('https://example.com/a.pdf', 'https://EXAMPLE.com/a.pdf'), false);
assert.equal(sameFile('', 'https://example.com/a.pdf'), false);
assert.equal(sameFile('   ', ''), false);
// 只有一边是 GitHub raw 地址：不是同一份（匹配区分大小写，大写的域名不算）
assert.equal(sameFile(raw(HEAD_SHA, 'a.pdf'), 'https://example.com/o/r/main/a.pdf'), false);
assert.equal(sameFile('https://example.com/o/r/main/a.pdf', raw(HEAD_SHA, 'a.pdf')), false);
assert.equal(sameFile('https://RAW.githubusercontent.com/o/r/main/a.pdf', raw('main', 'a.pdf')), false);

// findItemTask（规格 6.2；Android 端 findItemTask_prefersSourceUrlThenLegacyFileName）：
// 先按下载地址找（新的在前）；旧版本建的任务（和本机选的同名文件）没记地址，再按文件名找。按地址找到的优先，哪怕按文件名匹配的那条排在前面
const remoteTask = (id, status, extra = {}) => ({ ...mkTask(status), id, fileName: '示例.pdf', filePath: '', sourceUrl: '', startAfterDownload: false, ...extra });
const bookItem = pdfItem('示例教材三年级上册.pdf', raw(HEAD_SHA, '语文/示例教材三年级上册.pdf'), 10926278);
assert.equal(remoteEngine.findItemTask([], bookItem), null);
const byUrl = remoteTask('pdf_url', 'ready', { sourceUrl: raw('master', '语文/示例教材三年级上册.pdf'), fileName: '随便叫什么.pdf' });
const byName = remoteTask('pdf_name', 'done', { fileName: bookItem.name });
const sameNameOtherUrl = remoteTask('pdf_other', 'ready', { sourceUrl: 'https://example.com/other.pdf', fileName: bookItem.name });
assert.equal(remoteEngine.findItemTask([sameNameOtherUrl, byName, byUrl], bookItem).id, 'pdf_url', 'A match by download address wins, even when a name match comes first in the list');
assert.equal(remoteEngine.findItemTask([sameNameOtherUrl, byName], bookItem).id, 'pdf_name', 'Tasks from before v1.7 (no download address) are matched by file name');
assert.equal(remoteEngine.findItemTask([sameNameOtherUrl], bookItem), null, 'A task with another download address is not matched by file name');
assert.equal(remoteEngine.findItemTask([byName], { ...bookItem, url: 'https://example.com/another.pdf' }).id, 'pdf_name', 'The item address only matters for tasks that have a download address');
assert.equal(remoteEngine.findItemTask([remoteTask('pdf_same', 'downloading', { sourceUrl: bookItem.url })], bookItem).id, 'pdf_same');
assert.equal(remoteEngine.DOWNLOAD_NO_URL_MESSAGE, '这条记录没有下载地址，请删除后重新下载。');

// itemState（规格 6.3）：每一项处在哪一步
const stateOf = (status, fileExists, extra = {}) => remoteEngine.itemState(remoteTask('t', status, { sourceUrl: 'https://example.com/a.pdf', ...extra }), fileExists);
assert.equal(remoteEngine.itemState(null, false), 'NOT_DOWNLOADED');
assert.equal(remoteEngine.itemState(null, true), 'NOT_DOWNLOADED');
assert.equal(stateOf('downloading', false), 'DOWNLOADING');
assert.equal(stateOf('downloading', true), 'DOWNLOADING');
assert.equal(stateOf('download_failed', false), 'DOWNLOAD_FAILED');
assert.equal(stateOf('download_failed', true), 'DOWNLOAD_FAILED');
assert.equal(stateOf('downloaded', true), 'DOWNLOADED');
assert.equal(stateOf('downloaded', false), 'DOWNLOADED', 'A downloaded record whose file vanished still counts as downloaded until recognition notices');
assert.equal(stateOf('pending', true), 'RECOGNIZING');
assert.equal(stateOf('ocr', true), 'RECOGNIZING');
assert.equal(stateOf('splitting', true), 'RECOGNIZING');
assert.equal(stateOf('importing', true), 'RECOGNIZING');
assert.equal(stateOf('ready', true), 'RECOGNIZED');
assert.equal(stateOf('done', false), 'RECOGNIZED');
assert.equal(stateOf('failed', true), 'RECOGNIZE_FAILED', 'Recognition failed but the PDF is still there');
assert.equal(stateOf('failed', false), 'FILE_MISSING', 'Recognition failed, the PDF is gone and there is a download address');
assert.equal(stateOf('failed', false, { sourceUrl: '   ' }), 'RECOGNIZE_FAILED', 'A PDF picked on this device has no download address: it counts as a recognition failure');
assert.equal(stateOf('cancelled', true), 'DOWNLOADED', 'Anything else counts as downloaded');
assert.equal(stateOf('whatever', false), 'DOWNLOADED');
// 「已下载 N/M」数的是这四步
const ALL_STATES = ['NOT_DOWNLOADED', 'DOWNLOADING', 'DOWNLOADED', 'RECOGNIZING', 'RECOGNIZED', 'RECOGNIZE_FAILED', 'DOWNLOAD_FAILED', 'FILE_MISSING'];
assert.deepEqual(ALL_STATES.filter(s => remoteEngine.isDownloaded(s)), ['DOWNLOADED', 'RECOGNIZING', 'RECOGNIZED', 'RECOGNIZE_FAILED']);
// 目录里的标记、第二行和弹窗文案（与 Android、iOS 端同一套说法）
const dlTask = (status, extra = {}) => remoteTask('t', status, { sourceUrl: 'https://example.com/a.pdf', ...extra });
assert.equal(remoteEngine.downloadBadgeText(0, false), '等待下载', 'Queued: just tapped, or waiting for the automatic retry');
assert.equal(remoteEngine.downloadBadgeText(0, true), '下载中…', 'Data is coming in but the server reports no size');
assert.equal(remoteEngine.downloadBadgeText(45, false), '下载中 45%', 'A percentage wins over the started flag');
assert.equal(remoteEngine.downloadBadgeText(45, true), '下载中 45%');
assert.equal(remoteEngine.itemMarkerText('NOT_DOWNLOADED', 0, false), '下载');
assert.equal(remoteEngine.itemMarkerText('DOWNLOADING', 0, false), '等待下载');
assert.equal(remoteEngine.itemMarkerText('DOWNLOADING', 0, true), '下载中…');
assert.equal(remoteEngine.itemMarkerText('DOWNLOADING', 45, true), '下载中 45%');
assert.equal(remoteEngine.itemMarkerText('DOWNLOADED', 0, false), '已下载');
assert.equal(remoteEngine.itemMarkerText('RECOGNIZING', 0, false), '已下载');
assert.equal(remoteEngine.itemMarkerText('RECOGNIZED', 0, false), '已下载');
assert.equal(remoteEngine.itemMarkerText('RECOGNIZE_FAILED', 0, false), '已下载');
assert.equal(remoteEngine.itemMarkerText('DOWNLOAD_FAILED', 0, false), '下载失败');
assert.equal(remoteEngine.itemMarkerText('FILE_MISSING', 0, false), '需重新下载');
// 任务记录上「正在下载」这一步的说法（任务详情页用）
assert.equal(remoteEngine.downloadStepText(dlTask('downloading')), '正在下载…', 'A fresh record says it is downloading');
assert.equal(remoteEngine.downloadStepText(dlTask('downloading', { stageLabel: '等待下载' })), '等待下载', '…and one waiting for a retry says so');
assert.equal(remoteEngine.downloadStepText(dlTask('downloading', { progressCurrent: 7, stageLabel: '等待下载' })), '正在下载 7%');
// 第二行是「大小 · 说明」：下载中按实时进度说，下载失败、识别失败写原因，其余和任务状态文案一致；哪一项没有就不写
const detailOf = (item, state, task, percent = 0, started = false, localBytes = 0) => remoteEngine.itemDetailText(item, state, task, percent, started, localBytes);
assert.equal(detailOf(bookItem, 'NOT_DOWNLOADED', null), '10.4 MB');
assert.equal(detailOf(bookItem, 'DOWNLOADING', dlTask('downloading'), 45, true), '10.4 MB · 正在下载… 45%');
assert.equal(detailOf(bookItem, 'DOWNLOADING', dlTask('downloading'), 0, false), '10.4 MB · 等待下载…');
assert.equal(detailOf(bookItem, 'DOWNLOADING', dlTask('downloading'), 0, true), '10.4 MB · 正在下载…');
assert.equal(detailOf(bookItem, 'DOWNLOADED', dlTask('downloaded')), '10.4 MB · 已下载，还没有识别课文');
assert.equal(detailOf(bookItem, 'DOWNLOAD_FAILED', dlTask('download_failed', { error: '文件不存在（404），可能已经从目录里移走了。' })), '10.4 MB · 文件不存在（404），可能已经从目录里移走了。');
assert.equal(detailOf(bookItem, 'RECOGNIZE_FAILED', dlTask('failed', { error: '识别没有完成：网络连接不上，请检查网络后再试' })), '10.4 MB · 识别没有完成：网络连接不上，请检查网络后再试', 'A recognition failure shows its reason');
assert.equal(detailOf(bookItem, 'RECOGNIZE_FAILED', dlTask('failed')), '10.4 MB', '…and only the size when there is no reason');
assert.equal(detailOf(bookItem, 'RECOGNIZING', dlTask('pending')), '10.4 MB · 等待识别');
assert.equal(detailOf(bookItem, 'RECOGNIZING', dlTask('ocr')), '10.4 MB · 正在识别文字…');
assert.equal(detailOf(bookItem, 'RECOGNIZED', dlTask('ready', { lessons: selectionInput })), '10.4 MB · 找到 2 篇课文');
// 目录没给大小（GitHub 网页目录就是这样）：下载过的用本机文件的大小；还在下载的不用（文件会换一份）
const noSizeItem = pdfItem('语文一年级上册.pdf', raw(HEAD_SHA, '语文/语文一年级上册.pdf'));
assert.equal(detailOf(noSizeItem, 'NOT_DOWNLOADED', null, 0, false, 10926278), '');
assert.equal(detailOf(noSizeItem, 'DOWNLOADING', dlTask('downloading'), 3, true, 10926278), '正在下载… 3%');
assert.equal(detailOf(noSizeItem, 'DOWNLOADED', dlTask('downloaded'), 0, false, 10926278), '10.4 MB · 已下载，还没有识别课文');
assert.equal(detailOf(noSizeItem, 'DOWNLOADED', dlTask('downloaded')), '已下载，还没有识别课文', 'The size is not known yet: only the status');
assert.equal(detailOf(noSizeItem, 'FILE_MISSING', dlTask('failed', { error: 'PDF 文件不在了（可能被系统清理了）…' }), 0, false, 0), '识别失败', 'Only download / recognition failures show the reason; a missing file shows the status, as on Android / iOS');
// 点一项时弹窗的标题和说明
assert.equal(remoteEngine.itemDialogTitle('NOT_DOWNLOADED'), '下载教材');
assert.equal(remoteEngine.itemDialogTitle('DOWNLOADING'), '正在下载');
assert.equal(remoteEngine.itemDialogTitle('DOWNLOADED'), '已经下载过');
assert.equal(remoteEngine.itemDialogTitle('RECOGNIZING'), '正在识别');
assert.equal(remoteEngine.itemDialogTitle('RECOGNIZED'), '已经识别过');
assert.equal(remoteEngine.itemDialogTitle('RECOGNIZE_FAILED'), '识别没有完成');
assert.equal(remoteEngine.itemDialogTitle('DOWNLOAD_FAILED'), '下载没有完成');
assert.equal(remoteEngine.itemDialogTitle('FILE_MISSING'), 'PDF 文件不在了');
const bodyOf = (state, task, item = bookItem, percent = 0) => remoteEngine.itemDialogBody(state, task, item, percent);
const BOOK = '《示例教材三年级上册.pdf》';
assert.equal(bodyOf('NOT_DOWNLOADED', null), `${BOOK} 10.4 MB\n下载在后台进行，完成后标记「已下载」，以后不用重复下载。\n「下载并识别」会在下载完自动识别整本文字，再拆成一篇篇课文（识别文字按页计费）。`);
assert.equal(bodyOf('NOT_DOWNLOADED', null, pdfItem('无大小.pdf', 'https://e.com/x.pdf')), '《无大小.pdf》\n下载在后台进行，完成后标记「已下载」，以后不用重复下载。\n「下载并识别」会在下载完自动识别整本文字，再拆成一篇篇课文（识别文字按页计费）。', 'No size: no extra space after the name');
assert.equal(bodyOf('DOWNLOADING', dlTask('downloading'), bookItem, 45), `${BOOK} 正在后台下载（45%），完成后会标记「已下载」。可以离开这个页面，也可以切到后台。`);
assert.equal(bodyOf('DOWNLOADED', dlTask('downloaded')), `${BOOK} 已经下载到这台设备，不用重复下载。\n接下来识别整本文字、拆成一篇篇课文（识别文字按页计费）。`);
assert.equal(bodyOf('RECOGNIZING', dlTask('splitting')), `${BOOK} 正在识别课文，可以离开这个页面。`);
assert.equal(bodyOf('RECOGNIZED', dlTask('ready', { lessons: selectionInput })), `${BOOK} 找到 2 篇课文。`);
assert.equal(bodyOf('RECOGNIZE_FAILED', dlTask('failed', { error: '网络连接不上，请检查网络后再试' })), `${BOOK} 识别没有完成：网络连接不上，请检查网络后再试\n重试会用本机已经下载好的 PDF，不会重新下载。`);
assert.equal(bodyOf('RECOGNIZE_FAILED', dlTask('failed', { error: '识别没有完成：没有找到课文。请确认这是语文教材。' })), `${BOOK} 识别没有完成：没有找到课文。请确认这是语文教材。\n重试会用本机已经下载好的 PDF，不会重新下载。`, 'The reason the queue writes already starts with 识别没有完成：: it is not doubled');
assert.equal(bodyOf('DOWNLOAD_FAILED', dlTask('download_failed', { error: '文件不存在（404），可能已经从目录里移走了。' })), `${BOOK} 下载没有完成：文件不存在（404），可能已经从目录里移走了。\n可以重试下载，或者删掉这条记录。`);
assert.equal(bodyOf('FILE_MISSING', dlTask('failed')), `${BOOK} 的 PDF 不在这台设备上了（可能被系统清理了）。\n重新下载后会自动接着识别，不用重新找文件。`);
assert.equal(bodyOf('DOWNLOADED', null), '');
assert.equal(remoteEngine.BAD_SOURCE_URL_MESSAGE, '目录地址不对，请粘贴完整的 http(s) 地址。');
assert.equal(remoteEngine.UNSUPPORTED_LISTING_MESSAGE, '这个地址不是 GitHub 目录，也不是我们支持的 JSON 索引。');
assert.equal(remoteEngine.NO_TREE_DATA_MESSAGE, '这个 GitHub 页面里没有读到目录数据，请确认地址是 tree 目录页。');
assert.equal(remoteEngine.TOO_LARGE_PDF_MESSAGE, '这个 PDF 超过 100 MB，识别服务一次处理不了，请换一份更小的。');
assert.equal(remoteEngine.MAX_REMOTE_PDF_BYTES, 100 * 1024 * 1024, 'Same 100 MB cap as the PDF import queue');
console.log('   PASSED remoteCatalogEngine.uts');

console.log('7.7) Testing services/remoteCatalog.uts (App reads the GitHub page itself; browsers, API URLs and JSON indexes go through JSON)...');
// 用假的 uni.request 记下每一次请求，再按预设回应；请求地址、请求头和给家长看的提示都要对得上。
// 目录条目都是现编的占位内容，不放任何教材目录或教材文件。
const requestLog = [];
let nextReply = { statusCode: 200, data: '' };
const requestStub = (options) => {
  requestLog.push(options);
  if (nextReply.fail === true) {
    options.fail({ errMsg: 'request:fail' });
  } else {
    options.success({ statusCode: nextReply.statusCode, data: nextReply.data, header: {} });
  }
  return {};
};
const NETWORK_ERROR_TEXT = '网络连接不上，请检查网络后再试';
const loadRemoteService = web => loadUtsModule('services/remoteCatalog.uts', {
  ...remoteEngine,
  isWebPlatform: () => web,
  fileSize: () => Promise.resolve(0),
  deleteFileQuietly: () => {},
  NETWORK_ERROR: NETWORK_ERROR_TEXT,
  uni: { request: requestStub }
});
/** 等请求结束，失败时返回给家长看的提示，成功时返回 null */
const failureOf = async pending => {
  try {
    await pending;
    return null;
  } catch (err) {
    return err.message;
  }
};
const appRemote = loadRemoteService(false);
const webRemote = loadRemoteService(true);
const PAGE_URL = 'https://github.com/o/r/tree/master/示例目录/语文/一年级';
const API_URL = 'https://api.github.com/repos/o/r/contents/docs?ref=main';
const contentsJson = JSON.stringify([
  { name: '子目录', path: '子目录', type: 'dir', url: 'https://api.github.com/repos/o/r/contents/子目录?ref=main' },
  { name: '示例.pdf', path: '示例.pdf', type: 'file', size: 2048, url: 'https://api.github.com/repos/o/r/contents/示例.pdf?ref=main', download_url: 'https://raw.githubusercontent.com/o/r/main/示例.pdf' }
]);

// App 端的 GitHub 网页目录：请求网页本身（不碰有限流的接口），读里面嵌入的数据；地址两头的空白先去掉
requestLog.length = 0;
nextReply = { statusCode: 200, data: githubTreePage(treeJson) };
const viaPage = await appRemote.fetchRemoteCatalogUrl(`  ${PAGE_URL}  `, '一年级的教材');
assert.equal(requestLog.length, 1);
assert.equal(requestLog[0].url, PAGE_URL, 'The GitHub page itself is requested, never the rate-limited API');
assert.equal(requestLog[0].method, 'GET');
assert.equal(requestLog[0].timeout, 30000);
assert.equal(requestLog[0].header.Accept, 'text/html');
assert.equal(requestLog[0].header['User-Agent'], 'ReadCraft');
assert.equal(requestLog[0].dataType, 'text', 'The page must come back as text instead of a JSON parse attempt');
assert.equal(viaPage.title, '一年级的教材', 'The name given by the caller wins');
assert.equal(viaPage.sourceUrl, PAGE_URL);
assert.deepEqual(
  viaPage.items.map(it => [it.kind, it.name, it.url]),
  treeListing.items.map(it => [it.kind, it.name, it.url])
);
assert.equal(viaPage.items[0].size, 0, 'The page carries no file size');
// 调用方没给名字时用目录自己的标题（地址路径的最后一段）
nextReply = { statusCode: 200, data: githubTreePage(treeJson) };
assert.equal((await appRemote.fetchRemoteCatalogUrl(PAGE_URL)).title, '一年级');
// 仓库根地址：先规范成 tree/HEAD，再请求这个页面（照真实页面的样子，refInfo.name 是一串提交号）；
// 用户没填显示名称时标题退回主机名，不会变成提交号
const headPageData = githubTreePage(treeRouteJson({ path: '/', refInfo: { name: HEAD_SHA, refType: 'tree', currentOid: HEAD_SHA }, tree: { items: [{ name: '示例目录', path: '示例目录', contentType: 'directory' }] } }));
requestLog.length = 0;
nextReply = { statusCode: 200, data: headPageData };
const repoRoot = await appRemote.fetchRemoteCatalogUrl('https://github.com/o/r', '示例仓库');
assert.equal(requestLog[0].url, 'https://github.com/o/r/tree/HEAD');
assert.equal(requestLog[0].header.Accept, 'text/html');
assert.equal(repoRoot.title, '示例仓库', 'The display name given by the caller wins');
assert.equal(repoRoot.items[0].url, `https://github.com/o/r/tree/${HEAD_SHA}/%E7%A4%BA%E4%BE%8B%E7%9B%AE%E5%BD%95`);
nextReply = { statusCode: 200, data: headPageData };
const unnamedRoot = await appRemote.fetchRemoteCatalogUrl('https://github.com/o/r', '');
assert.equal(unnamedRoot.title, 'github.com', 'Without a display name the title is the host, never the commit id');
assert.equal(unnamedRoot.sourceUrl, 'https://github.com/o/r/tree/HEAD', 'Retrying goes back to the same page');

// GitHub 接口地址、JSON 索引：照旧按 JSON 请求
requestLog.length = 0;
nextReply = { statusCode: 200, data: contentsJson };
const viaApi = await appRemote.fetchRemoteCatalogUrl(API_URL);
assert.equal(requestLog[0].url, API_URL);
assert.equal(requestLog[0].header.Accept, 'application/vnd.github+json');
assert.equal(requestLog[0].header['User-Agent'], 'ReadCraft');
assert.equal(requestLog[0].dataType, 'json');
assert.equal(viaApi.sourceUrl, API_URL);
assert.deepEqual(viaApi.items.map(it => [it.kind, it.name, it.size]), [['dir', '子目录', 0], ['pdf', '示例.pdf', 2048]]);
// 运行时已经把 JSON 解析成对象时也认
nextReply = { statusCode: 200, data: utsJsonParse(contentsJson) };
assert.equal((await appRemote.fetchRemoteCatalogUrl(API_URL)).items.length, 2);
nextReply = { statusCode: 200, data: '{"name":"我的教材","items":[{"title":"示例篇目","url":"https://e.com/a.pdf"}]}' };
const viaIndex = await appRemote.fetchRemoteCatalogUrl(' https://example.com/index.json ');
assert.equal(requestLog[2].url, 'https://example.com/index.json');
assert.equal(requestLog[2].header.Accept, 'application/vnd.github+json');
assert.equal(viaIndex.title, '我的教材');
assert.equal(viaIndex.items[0].kind, 'pdf');

// 失败：地址不对时根本不发请求；状态码、内容认不出、网络失败都变成一句给家长看的提示
requestLog.length = 0;
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl('ftp://example.com/index.json')), remoteEngine.BAD_SOURCE_URL_MESSAGE);
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl('not a url')), remoteEngine.BAD_SOURCE_URL_MESSAGE);
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl('   ')), remoteEngine.BAD_SOURCE_URL_MESSAGE);
assert.equal(requestLog.length, 0, 'An invalid address never reaches the network');

// GitHub 网页分支：429 才是太频繁，403 按普通的读取失败说；页面里没有目录数据、网络失败各有一句提示
requestLog.length = 0;
nextReply = { statusCode: 429, data: '' };
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl(PAGE_URL)), 'GitHub 访问太频繁，请过一会儿再试。');
nextReply = { statusCode: 404, data: '' };
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl(PAGE_URL)), '目录不存在，或者这个仓库不是公开的。');
nextReply = { statusCode: 403, data: '' };
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl(PAGE_URL)), '读取目录失败（403），请检查地址。');
nextReply = { statusCode: 503, data: '' };
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl(PAGE_URL)), '目录服务暂时不可用，请稍后再试。');
nextReply = { statusCode: 200, data: '<html><body>不是目录的网页</body></html>' };
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl(PAGE_URL)), remoteEngine.NO_TREE_DATA_MESSAGE);
nextReply = { statusCode: 200, data: '' };
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl(PAGE_URL)), remoteEngine.NO_TREE_DATA_MESSAGE, 'An empty page');
nextReply = { fail: true };
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl(PAGE_URL)), NETWORK_ERROR_TEXT);
assert.equal(requestLog.length, 7);
assert.ok(requestLog.every(req => req.url === PAGE_URL && req.header.Accept === 'text/html'), 'Every attempt goes to the page, never to the API');

// 接口 / JSON 索引分支：403 是接口的太频繁；内容认不出时说「不是我们支持的目录」
requestLog.length = 0;
nextReply = { statusCode: 403, data: '' };
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl(API_URL)), 'GitHub 接口请求太频繁，请过一会儿再试。');
nextReply = { statusCode: 404, data: '' };
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl(API_URL)), '目录不存在，或者这个仓库不是公开的。');
nextReply = { statusCode: 200, data: 'not json' };
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl(API_URL)), remoteEngine.UNSUPPORTED_LISTING_MESSAGE);
nextReply = { statusCode: 200, data: '<html><body>不是目录的网页</body></html>' };
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl('https://example.com/index.json')), remoteEngine.UNSUPPORTED_LISTING_MESSAGE);
nextReply = { fail: true };
assert.equal(await failureOf(appRemote.fetchRemoteCatalogUrl('https://example.com/index.json')), NETWORK_ERROR_TEXT);
assert.equal(requestLog.length, 5);

// 浏览器端：读不了跨域的 github.com 网页，GitHub 网页目录换成 contents 接口地址；接口地址、JSON 索引照旧
requestLog.length = 0;
nextReply = { statusCode: 200, data: contentsJson };
const webListing = await webRemote.fetchRemoteCatalogUrl(PAGE_URL, '一年级的教材');
assert.equal(requestLog[0].url, `https://api.github.com/repos/o/r/contents/${treePrefix}?ref=master`, 'A browser asks the API instead of the page');
assert.equal(requestLog[0].header.Accept, 'application/vnd.github+json');
assert.equal(requestLog[0].dataType, 'json');
assert.equal(webListing.title, '一年级的教材');
assert.equal(webListing.sourceUrl, PAGE_URL, 'The listing still remembers the address the user added');
assert.equal(webListing.items[1].url, 'https://raw.githubusercontent.com/o/r/main/示例.pdf');
nextReply = { statusCode: 200, data: contentsJson };
await webRemote.fetchRemoteCatalogUrl('https://github.com/o/r');
assert.equal(requestLog[1].url, 'https://api.github.com/repos/o/r/contents/?ref=HEAD');
nextReply = { statusCode: 200, data: contentsJson };
await webRemote.fetchRemoteCatalogUrl(API_URL);
assert.equal(requestLog[2].url, API_URL);
nextReply = { statusCode: 200, data: '{"items":[]}' };
await webRemote.fetchRemoteCatalogUrl('https://example.com/index.json');
assert.equal(requestLog[3].url, 'https://example.com/index.json');
// 浏览器端退回接口后被限流，说的还是接口的那句提示
nextReply = { statusCode: 403, data: '' };
assert.equal(await failureOf(webRemote.fetchRemoteCatalogUrl(PAGE_URL)), 'GitHub 接口请求太频繁，请过一会儿再试。');
nextReply = { fail: true };
assert.equal(await failureOf(webRemote.fetchRemoteCatalogUrl(PAGE_URL)), NETWORK_ERROR_TEXT);
assert.equal(await failureOf(webRemote.fetchRemoteCatalogUrl('not a url')), remoteEngine.BAD_SOURCE_URL_MESSAGE);
assert.equal(requestLog.length, 6);

console.log('   PASSED services/remoteCatalog.uts');

console.log('7.8) Testing downloads by task record (services/remoteCatalog.uts + services/pdfImportQueue.uts): record first, auto retry, no retry on 4xx, delete while downloading, startup recovery...');
// 真的存储、真的识别队列、真的下载服务，只把网络（uni.downloadFile）、文件系统和定时器换成假的。
// 等重试的定时器由测试手动触发，所以 2 秒、5 秒的间隔不用真的等。
const NETWORK_INTERRUPTED = remoteEngine.DOWNLOAD_NETWORK_ERROR_MESSAGE;
const TOO_LARGE = remoteEngine.TOO_LARGE_PDF_MESSAGE;
const EMPTY_FILE = remoteEngine.EMPTY_DOWNLOAD_MESSAGE;
const MAX_BYTES = remoteEngine.MAX_REMOTE_PDF_BYTES;
const fileSizes = new Map(); // 路径 → 字节数；表里没有的就是文件不存在
const deletedPaths = [];
const timers = [];
let timerSeq = 1;
const fakeSetTimeout = (fn, ms) => { const id = timerSeq++; timers.push({ id, fn, ms }); return id; };
const fakeClearTimeout = (id) => { const at = timers.findIndex(t => t.id === id); if (at >= 0) timers.splice(at, 1); };
const downloadCalls = [];
/** 假的 uni.downloadFile：记下每次请求，成功 / 失败 / 进度都由测试触发；abort 之后异步回调一次失败（和平台一样） */
const uniDownloadStub = (options) => {
  const call = { options, aborted: false, progress: null, recordsAtStart: storageMod.loadPdfImportTasks().map(t => `${t.id}:${t.status}`) };
  call.abort = () => { call.aborted = true; Promise.resolve().then(() => options.fail({ errMsg: 'downloadFile:fail abort' })); };
  downloadCalls.push(call);
  return { abort: () => call.abort(), onProgressUpdate: (cb) => { call.progress = cb; } };
};
let ocrCalls = 0;
let chatCalls = 0;
let ocrShouldFail = true;
const fileSizeOf = (p) => Promise.resolve(fileSizes.has(p) ? fileSizes.get(p) : -1);
const queueMod = loadUtsModule('services/pdfImportQueue.uts', {
  ...storageMod,
  resolveProfile: (settings) => settings.deepseek,
  recognizeFileWithDeepSeekOcr: () => {
    ocrCalls++;
    return ocrShouldFail ? Promise.reject(new Error('模拟的识别服务失败')) : Promise.resolve({ pages: ['第一页的占位正文。'], fullText: '第一页的占位正文。', pageCount: 1 });
  },
  callChatText: () => { chatCalls++; return Promise.resolve('[]'); },
  fileSize: fileSizeOf,
  SYSTEM_PROMPT: pdfEngine.SYSTEM_PROMPT,
  buildUserPrompt: pdfEngine.buildUserPrompt,
  chunkRanges: pdfEngine.chunkRanges,
  parseLessons: pdfEngine.parseLessons,
  mergeLessons: pdfEngine.mergeLessons,
  copyPdfImportTask: pdfEngine.copyPdfImportTask
});
/** 每次重新加载得到一个干净的下载服务（进行中的下载清零） */
const loadDownloadService = () => loadUtsModule('services/remoteCatalog.uts', {
  ...remoteEngine,
  ...queueMod,
  ...storageMod,
  copyPdfImportTask: pdfEngine.copyPdfImportTask,
  isWebPlatform: () => false,
  fileSize: fileSizeOf,
  fileHasContent: (p) => fileSizeOf(p).then(n => n > 0),
  pdfImportStoragePath: (taskId) => `/data/pdf_imports/${taskId}.pdf`,
  storeDownloadedPdf: (tempPath, taskId) => {
    const dest = `/data/pdf_imports/${taskId}.pdf`;
    fileSizes.set(dest, fileSizes.get(tempPath));
    return Promise.resolve(dest);
  },
  deleteFileQuietly: (p) => { deletedPaths.push(p); fileSizes.delete(p); },
  deleteStoredPdf: (p) => { deletedPaths.push(p); fileSizes.delete(p); fileSizes.delete(`${p}.part`); },
  NETWORK_ERROR: NETWORK_ERROR_TEXT,
  setTimeout: fakeSetTimeout,
  clearTimeout: fakeClearTimeout,
  uni: { request: requestStub, downloadFile: uniDownloadStub }
});
/** 让排队的 Promise 都跑完 */
const flush = async (rounds = 8) => { for (let i = 0; i < rounds; i++) await new Promise(r => setTimeout(r, 0)); };
/** 触发所有等着重试的定时器 */
const fireTimers = async () => { const due = timers.splice(0); for (const t of due) t.fn(); await flush(); };
const DOWNLOAD_ITEM = pdfItem('示例教材一年级上册.pdf', 'https://example.com/a.pdf', 2048);
const taskOf = (id) => storageMod.getPdfImportTaskById(id);
const setApiKey = (key) => { const s = storageMod.loadSettings(); s.deepseek.apiKey = key; storageMod.saveSettings(s); };
const seedTask = (id, status, extra = {}) => {
  storageMod.upsertPdfImportTask({ ...pdfTask, id, fileName: DOWNLOAD_ITEM.name, filePath: `/data/pdf_imports/${id}.pdf`, sourceUrl: DOWNLOAD_ITEM.url, status, error: '', lessons: [], pages: [], ...extra });
  return taskOf(id);
};
/** 这次下载以 2xx 结束：临时文件里是 bytes 字节 */
const succeedWith = async (call, bytes = 2048, statusCode = 200) => {
  const tempPath = `tmp://${downloadCalls.indexOf(call)}.pdf`;
  fileSizes.set(tempPath, bytes);
  call.options.success({ statusCode, tempFilePath: tempPath });
  await flush();
  return tempPath;
};
const succeed = (call, bytes = 2048) => succeedWith(call, bytes, 200);
const failNetwork = async (call) => { call.options.fail({ errMsg: 'downloadFile:fail timeout' }); await flush(); };
const callFor = (url) => downloadCalls.find(c => c.options.url === url);
const statusHistory = [];
let watchHandle = -1;
/** 记下一条任务依次经过的状态（相邻相同的只记一次）；同一时间只看一条任务 */
const watch = (id) => {
  if (watchHandle != -1) queueMod.unsubscribePdfImportQueue(watchHandle);
  watchHandle = queueMod.subscribePdfImportQueue(() => { const t = taskOf(id); if (t != null && statusHistory[statusHistory.length - 1] !== t.status) statusHistory.push(t.status); });
};
const freshDownloads = () => {
  storageMod.savePdfImportTasks([]);
  downloadCalls.length = 0; timers.length = 0; fileSizes.clear(); deletedPaths.length = 0; statusHistory.length = 0;
  ocrCalls = 0; chatCalls = 0; ocrShouldFail = true;
  setApiKey('sk-test-not-real');
  return loadDownloadService();
};
const storedPathOf = (id) => `/data/pdf_imports/${id}.pdf`;

// ---- A. 仅下载：记录先落地 → 进度 → 复制进用户目录 → 标记「已下载」 ----
{
  const svc = freshDownloads();
  let notified = 0;
  const handle = queueMod.subscribePdfImportQueue(() => { notified++; });
  const started = svc.startCatalogDownload(DOWNLOAD_ITEM, false);
  assert.equal(started.error, '');
  assert.match(started.taskId, /^pdf_\d+(_\d+)?$/);
  assert.equal(downloadCalls.length, 1);
  assert.deepEqual(downloadCalls[0].recordsAtStart, [`${started.taskId}:downloading`], 'The record exists before the request goes out');
  assert.equal(downloadCalls[0].options.url, DOWNLOAD_ITEM.url);
  assert.equal(downloadCalls[0].options.timeout, 600000);
  assert.equal(downloadCalls[0].options.header['User-Agent'], 'ReadCraft');
  let task = taskOf(started.taskId);
  assert.deepEqual(
    { status: task.status, progress: task.progressCurrent, total: task.progressTotal, stage: task.stageLabel, sourceUrl: task.sourceUrl, startAfterDownload: task.startAfterDownload, filePath: task.filePath, fileName: task.fileName, error: task.error, tag: task.tag, pages: task.pages.length, lessons: task.lessons.length },
    { status: 'downloading', progress: 0, total: 100, stage: '正在下载…', sourceUrl: DOWNLOAD_ITEM.url, startAfterDownload: false, filePath: storedPathOf(started.taskId), fileName: DOWNLOAD_ITEM.name, error: '', tag: remoteEngine.tagFor(DOWNLOAD_ITEM.name), pages: 0, lessons: 0 }
  );
  assert.equal(remoteEngine.itemState(task, true), 'DOWNLOADING');
  // 实时进度在内存里：刚点下去、还没收到数据，是「等待下载」（和 iOS 端一样按「已经开始收到数据」区分）
  let live = svc.catalogDownloadLive();
  assert.deepEqual(live, [{ taskId: started.taskId, percent: 0, started: false }], 'The request is in flight, so the download shows up as live');
  assert.equal(remoteEngine.itemMarkerText('DOWNLOADING', live[0].percent, live[0].started), '等待下载');
  // 进度：每变 1% 更新内存里的实时值并通知页面；写进记录（落盘）的只有第一次收到数据、每 5%、100%
  const progress = downloadCalls[0].progress;
  progress({ progress: 1, totalBytesWritten: 20, totalBytesExpectedToWrite: 2048 });
  await flush();
  live = svc.catalogDownloadLive();
  assert.deepEqual(live, [{ taskId: started.taskId, percent: 1, started: true }]);
  task = taskOf(started.taskId);
  assert.equal(task.status, 'downloading');
  assert.equal(task.progressCurrent, 0, '1% is kept in memory only: the whole task list is not rewritten on every percent');
  assert.equal(task.stageLabel, '正在下载…');
  assert.equal(remoteEngine.itemMarkerText('DOWNLOADING', live[0].percent, live[0].started), '下载中 1%');
  progress({ progress: 45, totalBytesWritten: 920, totalBytesExpectedToWrite: 2048 });
  progress({ progress: 45, totalBytesWritten: 930, totalBytesExpectedToWrite: 2048 });
  progress({ progress: 46, totalBytesWritten: 940, totalBytesExpectedToWrite: 2048 });
  await flush();
  task = taskOf(started.taskId);
  assert.equal(task.status, 'downloading');
  assert.equal(task.progressCurrent, 45, 'Every 5% is written to the record');
  assert.equal(task.stageLabel, '正在下载…');
  assert.equal(svc.catalogDownloadLive()[0].percent, 46);
  assert.equal(remoteEngine.itemMarkerText('DOWNLOADING', 46, true), '下载中 46%');
  assert.equal(remoteEngine.itemDetailText(DOWNLOAD_ITEM, 'DOWNLOADING', task, 46, true, 0), '2 KB · 正在下载… 46%');
  assert.equal(notified, 4, 'One notification when the record is written, one per percent change');
  // 下载完成：复制进用户目录 → 标记「已下载」；临时文件删掉；「仅下载」不交给识别队列
  const tempPath = await succeed(downloadCalls[0]);
  task = taskOf(started.taskId);
  assert.equal(task.status, 'downloaded');
  assert.equal(task.progressCurrent, 100);
  assert.equal(task.progressTotal, 100);
  assert.equal(task.stageLabel, '已下载，还没有识别课文');
  assert.equal(task.filePath, storedPathOf(started.taskId));
  assert.equal(task.error, '');
  assert.equal(fileSizes.get(storedPathOf(started.taskId)), 2048, 'The PDF is stored in the user directory under <task id>.pdf');
  assert.deepEqual(deletedPaths, [tempPath], 'The temporary file is removed after it is copied');
  assert.equal(ocrCalls, 0);
  assert.equal(storageMod.loadPdfImportTasks().length, 1, 'One PDF, one record');
  assert.equal(remoteEngine.findItemTask(storageMod.loadPdfImportTasks(), DOWNLOAD_ITEM).id, started.taskId);
  assert.equal(remoteEngine.itemState(task, true), 'DOWNLOADED');
  assert.equal(remoteEngine.isDownloaded(remoteEngine.itemState(task, true)), true);
  assert.equal(remoteEngine.itemMarkerText('DOWNLOADED', 0, false), '已下载');
  assert.equal(remoteEngine.itemDetailText(DOWNLOAD_ITEM, 'DOWNLOADED', task, 0, false, 2048), '2 KB · 已下载，还没有识别课文');
  assert.deepEqual(svc.catalogDownloadLive(), [], 'Nothing is downloading any more');
  queueMod.unsubscribePdfImportQueue(handle);
}

// ---- B. 下载并识别：标记「已下载」后紧接着交给识别队列，记录还是同一条 ----
{
  const svc = freshDownloads();
  const started = svc.startCatalogDownload(DOWNLOAD_ITEM, true);
  statusHistory.push(taskOf(started.taskId).status);
  watch(started.taskId);
  await succeed(downloadCalls[0]);
  await flush(24);
  const task = taskOf(started.taskId);
  assert.equal(task.startAfterDownload, true);
  assert.deepEqual(statusHistory, ['downloading', 'downloaded', 'pending', 'ocr', 'failed'], 'downloaded first, then handed to the recognition queue');
  assert.equal(ocrCalls, 1);
  assert.ok(task.error.startsWith('识别没有完成：'));
  assert.equal(storageMod.loadPdfImportTasks().length, 1);
  assert.equal(remoteEngine.itemState(task, true), 'RECOGNIZE_FAILED', 'Every step after the download still counts as downloaded');
  assert.equal(remoteEngine.itemMarkerText('RECOGNIZE_FAILED', task), '已下载');
}

// ---- C. 网络失败自动重试：隔 2 秒、5 秒再试，最多再试 2 次；第三次成功 ----
{
  const svc = freshDownloads();
  const started = svc.startCatalogDownload(DOWNLOAD_ITEM, false);
  const id = started.taskId;
  downloadCalls[0].progress({ progress: 60, totalBytesWritten: 1228, totalBytesExpectedToWrite: 2048 });
  await flush();
  await failNetwork(downloadCalls[0]);
  assert.equal(taskOf(id).status, 'downloading', 'A network failure is retried instead of being reported right away');
  assert.equal(taskOf(id).error, '');
  assert.equal(taskOf(id).progressCurrent, 0, 'Progress goes back to zero while waiting for the retry');
  assert.equal(taskOf(id).stageLabel, '等待下载');
  assert.deepEqual(svc.catalogDownloadLive(), [], 'Waiting for the retry: no request is in flight, so it is not "downloading" right now');
  assert.equal(remoteEngine.itemMarkerText('DOWNLOADING', 0, false), '等待下载');
  assert.equal(downloadCalls.length, 1);
  assert.deepEqual(timers.map(t => t.ms), [2000], 'The first retry waits 2 seconds');
  await fireTimers();
  assert.equal(downloadCalls.length, 2);
  assert.deepEqual(svc.catalogDownloadLive(), [{ taskId: id, percent: 0, started: false }], 'The retry is in flight again: back to "waiting for the first byte"');
  await failNetwork(downloadCalls[1]);
  assert.deepEqual(timers.map(t => t.ms), [5000], 'The second retry waits 5 seconds');
  await fireTimers();
  assert.equal(downloadCalls.length, 3);
  await succeed(downloadCalls[2]);
  assert.equal(taskOf(id).status, 'downloaded', 'The third attempt succeeded');
  assert.equal(taskOf(id).error, '');
  assert.equal(timers.length, 0);
  assert.equal(storageMod.loadPdfImportTasks().length, 1, 'Retries reuse the same record');
}

// ---- C2. 三次都失败：记成下载失败，原因写给家长 ----
{
  const svc = freshDownloads();
  const started = svc.startCatalogDownload(DOWNLOAD_ITEM, false);
  for (let attempt = 0; attempt < 3; attempt++) {
    assert.equal(downloadCalls.length, attempt + 1);
    await failNetwork(downloadCalls[attempt]);
    if (attempt < 2) await fireTimers();
  }
  const task = taskOf(started.taskId);
  assert.equal(downloadCalls.length, 3, 'At most two more attempts');
  assert.equal(timers.length, 0, 'Nothing is scheduled after the last failure');
  assert.equal(task.status, 'download_failed');
  assert.equal(task.error, NETWORK_INTERRUPTED);
  assert.equal(task.stageLabel, '下载失败');
  assert.equal(task.progressCurrent, 0);
  assert.equal(remoteEngine.itemState(task, true), 'DOWNLOAD_FAILED');
  assert.equal(remoteEngine.itemMarkerText('DOWNLOAD_FAILED', 0, false), '下载失败');
  assert.equal(remoteEngine.itemDetailText(DOWNLOAD_ITEM, 'DOWNLOAD_FAILED', task, 0, false, 0), `2 KB · ${NETWORK_INTERRUPTED}`);
  assert.deepEqual(svc.catalogDownloadLive(), []);
  assert.ok(deletedPaths.includes(storedPathOf(started.taskId)), 'Half-downloaded files in the user directory are cleaned up');
}

// ---- D. 4xx 不重试：一次就记成下载失败，各有一句原因 ----
{
  const svc = freshDownloads();
  for (const [code, message] of [[404, '文件不存在（404），可能已经从目录里移走了。'], [403, '没有权限下载这个文件（403）。'], [418, '下载失败（418），请稍后再试。'], [301, '下载失败（301），请稍后再试。']]) {
    downloadCalls.length = 0; timers.length = 0; deletedPaths.length = 0;
    const started = svc.startCatalogDownload(DOWNLOAD_ITEM, false);
    const tempPath = await succeedWith(downloadCalls[0], 100, code);
    const task = taskOf(started.taskId);
    assert.equal(task.status, 'download_failed', `${code} is final`);
    assert.equal(task.error, message);
    assert.equal(downloadCalls.length, 1, `${code} is not retried`);
    assert.equal(timers.length, 0);
    assert.ok(deletedPaths.includes(tempPath), 'The file that came back with the error is removed');
  }
}
// 5xx、429（被限流）会重试；重试用完写最后一次的原因
{
  const svc = freshDownloads();
  const started = svc.startCatalogDownload(DOWNLOAD_ITEM, false);
  await succeedWith(downloadCalls[0], 100, 500);
  await fireTimers();
  await succeedWith(downloadCalls[1], 100, 503);
  await fireTimers();
  await succeedWith(downloadCalls[2], 100, 429);
  const task = taskOf(started.taskId);
  assert.equal(downloadCalls.length, 3);
  assert.equal(timers.length, 0);
  assert.equal(task.status, 'download_failed');
  assert.equal(task.error, '下载失败（429），请稍后再试。', 'The reason comes from the last attempt');
}

// ---- E. 空文件、超过 100 MB：不重试；目录里已知超过 100 MB 的当场拒绝 ----
{
  const svc = freshDownloads();
  let started = svc.startCatalogDownload(DOWNLOAD_ITEM, false);
  let tempPath = await succeedWith(downloadCalls[0], 0);
  assert.equal(taskOf(started.taskId).status, 'download_failed');
  assert.equal(taskOf(started.taskId).error, EMPTY_FILE);
  assert.equal(downloadCalls.length, 1, 'An empty file is not retried');
  assert.equal(timers.length, 0);
  assert.ok(deletedPaths.includes(tempPath));
  downloadCalls.length = 0; timers.length = 0;
  // 下完核对实际大小才发现超过上限
  started = svc.startCatalogDownload(DOWNLOAD_ITEM, false);
  tempPath = await succeedWith(downloadCalls[0], MAX_BYTES + 1);
  assert.equal(taskOf(started.taskId).status, 'download_failed');
  assert.equal(taskOf(started.taskId).error, TOO_LARGE);
  assert.equal(downloadCalls.length, 1, 'A file over 100 MB is not retried');
  assert.equal(timers.length, 0);
  assert.ok(deletedPaths.includes(tempPath));
  downloadCalls.length = 0; timers.length = 0;
  // 下载途中从进度里发现超过上限：立刻中断，不重试
  started = svc.startCatalogDownload(DOWNLOAD_ITEM, false);
  downloadCalls[0].progress({ progress: 3, totalBytesWritten: 4096, totalBytesExpectedToWrite: MAX_BYTES + 1 });
  await flush();
  assert.equal(downloadCalls[0].aborted, true, 'The request is aborted as soon as the expected size is over the cap');
  assert.equal(taskOf(started.taskId).status, 'download_failed');
  assert.equal(taskOf(started.taskId).error, TOO_LARGE);
  assert.equal(downloadCalls.length, 1);
  assert.equal(timers.length, 0);
  downloadCalls.length = 0; timers.length = 0;
  // 服务器不报总大小时，看已经下到的字节数
  started = svc.startCatalogDownload(DOWNLOAD_ITEM, false);
  downloadCalls[0].progress({ progress: 0, totalBytesWritten: MAX_BYTES + 1, totalBytesExpectedToWrite: 0 });
  await flush();
  assert.equal(downloadCalls[0].aborted, true);
  assert.equal(taskOf(started.taskId).error, TOO_LARGE);
  // 目录里已知超过 100 MB：当场拒绝，不建记录、不发请求
  const recordsBefore = storageMod.loadPdfImportTasks().length;
  const callsBefore = downloadCalls.length;
  assert.deepEqual(svc.startCatalogDownload({ ...DOWNLOAD_ITEM, size: 200 * 1024 * 1024 }, true), { taskId: '', error: TOO_LARGE });
  assert.equal(storageMod.loadPdfImportTasks().length, recordsBefore);
  assert.equal(downloadCalls.length, callsBefore);
  // 地址不是 http(s)：同样拒绝
  assert.deepEqual(svc.startCatalogDownload({ ...DOWNLOAD_ITEM, url: 'ftp://example.com/a.pdf' }, false), { taskId: '', error: remoteEngine.BAD_FILE_URL_MESSAGE });
  assert.equal(svc.startCatalogDownload({ ...DOWNLOAD_ITEM, url: '   ' }, false).taskId, '');
  assert.equal(downloadCalls.length, callsBefore);
}

// ---- F. 启动恢复：目标文件完整的当作下载成功，其余自动重新下载；重复调用不重复启动 ----
{
  const svc = freshDownloads();
  seedTask('pdf_ok', 'downloading', { progressCurrent: 62 });
  fileSizes.set(storedPathOf('pdf_ok'), 2048);
  svc.resumeCatalogDownloads();
  await flush();
  assert.equal(taskOf('pdf_ok').status, 'downloaded', 'A complete target file counts as a finished download');
  assert.equal(taskOf('pdf_ok').progressCurrent, 100);
  assert.equal(downloadCalls.length, 0, 'Nothing is downloaded again');
  assert.equal(ocrCalls, 0, 'A download-only task stays downloaded after recovery');
  // 目标文件不在了、是空的、网页端刷新后 blob 地址失效了：自动重新下载
  seedTask('pdf_gone', 'downloading', { startAfterDownload: true, sourceUrl: 'https://example.com/gone.pdf' });
  seedTask('pdf_zero', 'downloading', { sourceUrl: 'https://example.com/zero.pdf' });
  fileSizes.set(storedPathOf('pdf_zero'), 0);
  seedTask('pdf_web', 'downloading', { sourceUrl: 'https://example.com/web.pdf', filePath: 'blob:revoked' });
  svc.resumeCatalogDownloads();
  svc.resumeCatalogDownloads();
  await flush();
  assert.equal(downloadCalls.length, 3, 'Each interrupted download is started again, exactly once');
  assert.ok(callFor('https://example.com/gone.pdf').recordsAtStart.includes('pdf_gone:downloading'), 'The interrupted record is still there, in downloading, when the request goes out');
  assert.equal(callFor('https://example.com/web.pdf').options.url, 'https://example.com/web.pdf', 'The address stored on the record is used');
  // 恢复出来的下载照常走完：该重试的重试，该识别的识别
  await failNetwork(callFor('https://example.com/gone.pdf'));
  assert.equal(taskOf('pdf_gone').status, 'downloading');
  await fireTimers();
  await succeed(downloadCalls[downloadCalls.length - 1]);
  await succeed(callFor('https://example.com/zero.pdf'));
  await succeed(callFor('https://example.com/web.pdf'));
  await flush(24);
  assert.equal(taskOf('pdf_gone').status, 'failed', 'download → downloaded → pending → ocr → (stubbed) failure');
  assert.equal(taskOf('pdf_gone').startAfterDownload, true);
  assert.equal(ocrCalls, 1);
  assert.equal(taskOf('pdf_zero').status, 'downloaded');
  assert.equal(taskOf('pdf_web').status, 'downloaded');
  assert.equal(taskOf('pdf_web').filePath, storedPathOf('pdf_web'), 'The record points at the newly stored file, not at the dead blob address');
  // 没有下载地址的「下载中」记录：记成下载失败，不卡住
  seedTask('pdf_nourl', 'downloading', { sourceUrl: '' });
  svc.resumeCatalogDownloads();
  await flush();
  assert.equal(taskOf('pdf_nourl').status, 'download_failed');
  assert.equal(taskOf('pdf_nourl').error, remoteEngine.DOWNLOAD_NO_URL_MESSAGE, 'Same wording as the Android / iOS resume');
  // 上次下完、选了「下载并识别」但还没来得及交给识别队列：启动时交过去
  ocrCalls = 0;
  seedTask('pdf_handoff', 'downloaded', { startAfterDownload: true, progressCurrent: 100 });
  fileSizes.set(storedPathOf('pdf_handoff'), 2048);
  svc.resumeCatalogDownloads();
  await flush(24);
  assert.equal(taskOf('pdf_handoff').status, 'failed', 'pending → ocr → the stubbed OCR fails');
  assert.equal(ocrCalls, 1);
  // 其余状态启动时不动
  seedTask('pdf_keep', 'downloaded');
  seedTask('pdf_failed', 'download_failed', { error: '上次的原因' });
  seedTask('pdf_ready', 'ready');
  const callsBefore = downloadCalls.length;
  svc.resumeCatalogDownloads();
  await flush();
  assert.equal(taskOf('pdf_keep').status, 'downloaded');
  assert.equal(taskOf('pdf_failed').error, '上次的原因');
  assert.equal(taskOf('pdf_ready').status, 'ready');
  assert.equal(downloadCalls.length, callsBefore);
}

// ---- G. 下载途中删除：取消下载、删记录和文件；迟到的回调不算数 ----
{
  const svc = freshDownloads();
  let notified = 0;
  const handle = queueMod.subscribePdfImportQueue(() => { notified++; });
  const started = svc.startCatalogDownload(DOWNLOAD_ITEM, false);
  const id = started.taskId;
  fileSizes.set(`${storedPathOf(id)}.part`, 100);
  const notifiedBefore = notified;
  svc.deletePdfImportWithFile(id);
  assert.equal(downloadCalls[0].aborted, true, 'Deleting while downloading aborts the request');
  assert.equal(storageMod.loadPdfImportTasks().length, 0, 'The record is gone');
  assert.ok(deletedPaths.includes(storedPathOf(id)), 'and so is the stored file');
  assert.equal(fileSizes.has(`${storedPathOf(id)}.part`), false, 'and a half-written .part');
  assert.equal(notified, notifiedBefore + 1, 'Pages are told that the record is gone');
  // 中断之后的失败回调（平台在 abort 后会回调一次）
  await flush();
  assert.equal(storageMod.loadPdfImportTasks().length, 0);
  assert.equal(timers.length, 0, 'An aborted download is not retried');
  // 迟到的成功回调、进度回调也都不算数：不会把记录写回来
  fileSizes.set('tmp://late.pdf', 2048);
  downloadCalls[0].options.success({ statusCode: 200, tempFilePath: 'tmp://late.pdf' });
  downloadCalls[0].progress({ progress: 50, totalBytesWritten: 1024, totalBytesExpectedToWrite: 2048 });
  await flush();
  await fireTimers();
  assert.equal(storageMod.loadPdfImportTasks().length, 0, 'A late callback must not bring the record back');
  assert.equal(downloadCalls.length, 1, 'and must not start a retry');
  assert.equal(timers.length, 0);
  assert.ok(deletedPaths.includes('tmp://late.pdf'), 'A file that arrives after the delete is removed');
  // 删除一条「已下载」的记录：连同本机的那一份
  seedTask('pdf_done', 'downloaded');
  fileSizes.set(storedPathOf('pdf_done'), 10);
  svc.deletePdfImportWithFile('pdf_done');
  assert.equal(storageMod.loadPdfImportTasks().length, 0);
  assert.equal(fileSizes.has(storedPathOf('pdf_done')), false);
  // 删一条不在了的记录：什么都不发生
  svc.deletePdfImportWithFile('nope');
  assert.equal(storageMod.loadPdfImportTasks().length, 0);
  queueMod.unsubscribePdfImportQueue(handle);
}

// ---- H. 重试下载 / 重新下载：复用原来那条记录，已经识别过文字的不重复识别 ----
{
  const svc = freshDownloads();
  seedTask('pdf_rf', 'download_failed', { error: NETWORK_INTERRUPTED, startAfterDownload: false });
  assert.equal(svc.retryCatalogDownload('pdf_rf'), '');
  let task = taskOf('pdf_rf');
  assert.equal(task.status, 'downloading');
  assert.equal(task.error, '');
  assert.equal(task.stageLabel, '正在下载…');
  assert.equal(storageMod.loadPdfImportTasks().length, 1, 'The failed record is reused');
  assert.deepEqual(downloadCalls[0].recordsAtStart, ['pdf_rf:downloading']);
  assert.equal(downloadCalls[0].options.url, DOWNLOAD_ITEM.url);
  await succeed(downloadCalls[0]);
  await flush(20);
  assert.equal(taskOf('pdf_rf').status, 'downloaded', 'Retrying a download-only task ends in downloaded');
  assert.equal(ocrCalls, 0);
  // 「下载并识别」的任务重试：下完自动识别
  seedTask('pdf_ra', 'download_failed', { error: NETWORK_INTERRUPTED, startAfterDownload: true, sourceUrl: 'https://example.com/ra.pdf' });
  svc.retryCatalogDownload('pdf_ra');
  assert.equal(callFor('https://example.com/ra.pdf').recordsAtStart[0], 'pdf_ra:downloading');
  await succeed(callFor('https://example.com/ra.pdf'));
  await flush(24);
  assert.equal(taskOf('pdf_ra').status, 'failed', 'downloaded → pending → ocr → (stubbed) failure');
  assert.equal(ocrCalls, 1);
  // 重新下载：识别失败且 PDF 不在了；pages 留着，下完从拆课文接着做
  ocrCalls = 0; chatCalls = 0;
  seedTask('pdf_rd', 'failed', { error: '识别没有完成：网络连接不上，请检查网络后再试', pages: ['第一页的占位正文。'], pageCount: 1, sourceUrl: 'https://example.com/rd.pdf' });
  assert.equal(remoteEngine.itemState(taskOf('pdf_rd'), false), 'FILE_MISSING');
  watch('pdf_rd');
  assert.equal(svc.redownloadCatalogPdf('pdf_rd'), '');
  task = taskOf('pdf_rd');
  assert.equal(task.status, 'downloading');
  assert.equal(task.startAfterDownload, true, 'A re-download goes on to recognize automatically');
  assert.deepEqual(task.pages, ['第一页的占位正文。'], 'Text that was already recognized is kept');
  assert.equal(task.error, '');
  await succeed(callFor('https://example.com/rd.pdf'));
  await flush(40);
  assert.deepEqual(statusHistory, ['downloading', 'downloaded', 'pending', 'splitting', 'failed']);
  assert.equal(ocrCalls, 0, 'The text is already there: no second OCR');
  assert.equal(chatCalls, 1, 'It goes straight on to splitting');
  assert.ok(taskOf('pdf_rd').error.includes('没有找到课文'));
  // 记录不在了：什么都不做；没有下载地址的：说清原因、不改记录
  assert.equal(svc.retryCatalogDownload('nope'), '');
  assert.equal(svc.redownloadCatalogPdf('nope'), '');
  seedTask('pdf_nourl', 'download_failed', { sourceUrl: '' });
  assert.equal(svc.retryCatalogDownload('pdf_nourl'), remoteEngine.BAD_FILE_URL_MESSAGE);
  assert.equal(taskOf('pdf_nourl').status, 'download_failed');
  // 不在失败状态的记录不重新下载
  seedTask('pdf_busy', 'ocr', { sourceUrl: 'https://example.com/busy.pdf' });
  assert.equal(svc.redownloadCatalogPdf('pdf_busy'), '');
  assert.equal(taskOf('pdf_busy').status, 'ocr');
  assert.equal(callFor('https://example.com/busy.pdf'), undefined);
}

// ---- I. 同一份 PDF 不会同时下两次，也只会有一条记录 ----
{
  const svc = freshDownloads();
  const first = svc.startCatalogDownload(DOWNLOAD_ITEM, false);
  const second = svc.startCatalogDownload(DOWNLOAD_ITEM, false);
  assert.equal(second.taskId, first.taskId);
  assert.equal(downloadCalls.length, 1, 'Starting the same file again while it is downloading does not start a second request');
  await succeed(downloadCalls[0]);
  const third = svc.startCatalogDownload(DOWNLOAD_ITEM, false);
  assert.equal(third.taskId, first.taskId, 'The same record is reused');
  assert.equal(storageMod.loadPdfImportTasks().length, 1, 'One PDF, one record');
  assert.equal(downloadCalls.length, 2);
}

// ---- J. 「识别课文」「重试识别」（识别队列）：没填 API Key 停在已下载；复用本机 PDF，有文字的不再识别整本 ----
{
  freshDownloads();
  ocrShouldFail = true;
  setApiKey('');
  seedTask('pdf_q1', 'downloaded');
  fileSizes.set(storedPathOf('pdf_q1'), 2048);
  assert.equal(queueMod.startPdfRecognition('pdf_q1'), '请先在「家长中心」里填好识别服务的 API Key，再开始识别。PDF 已经下载好了，不用重新下载。', 'Same wording as the Android / iOS screens');
  assert.equal(taskOf('pdf_q1').status, 'downloaded', 'The record stays downloaded so the PDF can be used once the key is filled in');
  assert.equal(ocrCalls, 0);
  assert.equal(queueMod.startPdfRecognition('nope'), '这条任务已经不在了。');
  // 填好之后：进入识别队列
  setApiKey('sk-test-not-real');
  watch('pdf_q1');
  assert.equal(queueMod.startPdfRecognition('pdf_q1'), '');
  await flush(24);
  assert.deepEqual(statusHistory, ['pending', 'ocr', 'failed']);
  assert.equal(ocrCalls, 1);
  // 识别文字这一步就失败了：重试时重新识别整本
  statusHistory.length = 0; ocrCalls = 0;
  queueMod.retryPdfRecognition('pdf_q1');
  await flush(24);
  assert.deepEqual(statusHistory, ['pending', 'ocr', 'failed']);
  assert.equal(ocrCalls, 1, 'Without any recognized text the whole book is recognized again');
  // 识别文字成功、拆课文失败：文字已经存在任务里
  ocrShouldFail = false;
  statusHistory.length = 0; ocrCalls = 0; chatCalls = 0;
  queueMod.retryPdfRecognition('pdf_q1');
  await flush(40);
  assert.deepEqual(statusHistory, ['pending', 'ocr', 'splitting', 'failed']);
  assert.equal(ocrCalls, 1);
  assert.equal(chatCalls, 1);
  assert.deepEqual(taskOf('pdf_q1').pages, ['第一页的占位正文。']);
  // 再重试：复用本机的 PDF，已经识别过文字的从拆课文接着做，不重新识别整本
  statusHistory.length = 0; ocrCalls = 0; chatCalls = 0;
  queueMod.retryPdfRecognition('pdf_q1');
  await flush(40);
  assert.deepEqual(statusHistory, ['splitting', 'failed']);
  assert.equal(ocrCalls, 0, 'No second OCR when the text is already there');
  assert.equal(chatCalls, 1);
  // 不是已下载 / 失败状态的记录：两个操作都不动它
  ocrShouldFail = true;
  seedTask('pdf_q5', 'ready', { lessons: selectionInput, stageLabel: '找到 2 篇课文' });
  assert.equal(queueMod.startPdfRecognition('pdf_q5'), '');
  queueMod.retryPdfRecognition('pdf_q5');
  await flush();
  assert.equal(taskOf('pdf_q5').status, 'ready');
  // PDF 不在了：从网络目录下载的提示重新下载（目录里是「需重新下载」），本机选的提示重新选择
  seedTask('pdf_q2', 'downloaded');
  queueMod.startPdfRecognition('pdf_q2');
  seedTask('pdf_q3', 'failed', { sourceUrl: '', filePath: '/tmp/local.pdf', error: '上次的原因' });
  queueMod.retryPdfRecognition('pdf_q3');
  await flush(24);
  const t2 = taskOf('pdf_q2');
  assert.equal(t2.status, 'failed');
  assert.equal(t2.error, '识别没有完成：PDF 文件不在了（可能被系统清理了）。重新下载后可以接着识别，不用再识别整本文字。', 'Same wording as the Android / iOS queues');
  assert.equal(remoteEngine.itemState(t2, false), 'FILE_MISSING');
  const t3 = taskOf('pdf_q3');
  assert.equal(t3.status, 'failed');
  assert.equal(t3.error, '识别没有完成：PDF 文件不在了，请重新选择一次。');
  assert.equal(remoteEngine.itemState(t3, false), 'RECOGNIZE_FAILED');
  // 上次下完、选了「下载并识别」，启动时交给识别队列，可是这时没填 API Key：说清 PDF 已经下载好了，不用重新下载
  setApiKey('');
  seedTask('pdf_q6', 'downloaded', { startAfterDownload: true, progressCurrent: 100, progressTotal: 100 });
  fileSizes.set(storedPathOf('pdf_q6'), 2048);
  const svc6 = loadDownloadService();
  statusHistory.length = 0;
  watch('pdf_q6');
  svc6.resumeCatalogDownloads();
  await flush(24);
  assert.deepEqual(statusHistory, ['pending', 'failed']);
  assert.equal(taskOf('pdf_q6').error, '识别没有完成：请先在「家长中心」里填好识别服务的 API Key，再点「重试识别」。PDF 已经下载好了，不用重新下载。');
  assert.equal(remoteEngine.itemState(taskOf('pdf_q6'), true), 'RECOGNIZE_FAILED', 'The PDF is still on the device: retry recognizing instead of downloading again');
  setApiKey('sk-test-not-real');
}
if (watchHandle != -1) queueMod.unsubscribePdfImportQueue(watchHandle);
assert.deepEqual(timers, [], 'No timer is left waiting at the end');
console.log('   PASSED downloads by task record');

console.log('8) Validating uni-app x manifest.json, pages.json, TabBar PNGs & ArcoIcon SVGs...');
const manifest = JSON.parse(fs.readFileSync(path.join(ROOT, 'manifest.json'), 'utf8'));
assert.ok(manifest['uni-app-x'] !== undefined, 'manifest.json must declare uni-app-x');
assert.equal(manifest.versionName, '1.12.0', 'manifest versionName must be 1.4.1');
assert.equal(String(manifest.versionCode), '1120', 'manifest versionCode must be 141');
const perms = manifest['app-android'].distribute.permissions.join('\n');
assert.ok(perms.includes('CAMERA') && perms.includes('RECORD_AUDIO'), 'Missing camera/record permissions');
const pkg = JSON.parse(fs.readFileSync(path.join(ROOT, 'package.json'), 'utf8'));
assert.equal(pkg.version, '1.12.0', 'package.json version must be 1.4.1');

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
  // AppButton 的图标颜色由按钮样式决定（components/AppButton.uvue）：soft → accent、outline → ink、ghost → ink2、primary → white
  const buttonToneOf = { soft: 'accent', outline: 'ink', ghost: 'ink2', primary: 'white' };
  for (const m of txt.matchAll(/<AppButton\b([^>]*)>/g)) {
    const icon = /(?:^|\s)icon="([^"]+)"/.exec(m[1]);
    if (!icon) continue;
    const kind = /(?:^|\s)kind="([^"]+)"/.exec(m[1]);
    const kindName = kind ? kind[1] : 'primary';
    const tone = buttonToneOf[kindName] ?? kindName;
    const svgPath = path.join(ROOT, `static/icons/${icon[1]}-${tone}.svg`);
    assert.ok(fs.existsSync(svgPath), `Missing AppButton icon asset ${icon[1]}-${tone}.svg (icon="${icon[1]}" kind="${kindName}") referenced in ${path.relative(ROOT, file)}`);
  }
  // Check no tag selectors inside <style>
  const styleMatch = txt.match(/<style>([\s\S]*?)<\/style>/);
  if (styleMatch) {
    assert.ok(!/^\s*(view|text|image|button)\s*\{/m.test(styleMatch[1]), `Tag selector found in ${path.relative(ROOT, file)}`);
  }
}

// 筛选图标（「我的篇目」标题行 + 摘要行）的颜色是按条件动态绑定的（:tone="..."），上面的静态扫描扫不到，单独核对两份资产都在
for (const tone of ['ink2', 'accent']) {
  assert.ok(fs.existsSync(path.join(ROOT, `static/icons/filter-${tone}.svg`)), `Missing ArcoIcon asset filter-${tone}.svg (filter button on pages/reading/index.uvue, tone bound dynamically)`);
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
