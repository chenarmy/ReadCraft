// 生成「背诵库」数据包 content/recitation/recitation_pack.json，并同步到 Android / iOS / uni-app x 工程。
//
// 用法（在仓库根目录执行）：
//   node tools/recitation/build-pack.mjs --upstream <path/to/chinese-language-k12 data/poems.json>
//
// 输入：
//   1. 上游 K12 古诗文数据集 data/poems.json（版本与 sha256 锁定在 content/recitation/upstream.lock.json）
//   2. content/recitation/english/english.json（人工整理的英语篇目，文本取自古腾堡计划）
//
// 输出：
//   content/recitation/recitation_pack.json                   构建产物（唯一真源）
//   android-app/app/src/main/assets/recitation_pack.json     Android 副本
//   ios-app/Resources/recitation_pack.json                    iOS 副本
//   uniapp-app/static/recitation/recitation_pack.json         uni-app x 副本
// 各端副本必须逐字节一致，CI 会校验（tools/recitation/validate-pack.mjs）。
//
// 数据来源：
//   1. 古诗文（课内 + 课外）：chinese-language-k12 上游数据集（只取公有领域原文）
//   2. 现代散文与名著选读（中文）：content/recitation/modern/zh_extra.json（维基文库公有领域文本，逐条记录作者卒年与首发年）
//   3. 作文范文（中文）：content/recitation/essays/essays.json（读伴原创，CC0）
//   4. 英语名篇：content/recitation/english/english.json（Project Gutenberg 公有领域文本）
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, '..', '..');
const contentDir = path.join(repoRoot, 'content', 'recitation');
const packFile = path.join(contentDir, 'recitation_pack.json');
const lockFile = path.join(contentDir, 'upstream.lock.json');
const englishFile = path.join(contentDir, 'english', 'english.json');
const modernFile = path.join(contentDir, 'modern', 'zh_extra.json');
const essaysFile = path.join(contentDir, 'essays', 'essays.json');
const SHAKE_SOURCE = '古诗文原文属公有领域；篇目与文本整理自 chinese-language-k12 / 丢词大作战（CC BY 4.0）';
const copies = [
  path.join(repoRoot, 'android-app', 'app', 'src', 'main', 'assets', 'recitation_pack.json'),
  path.join(repoRoot, 'ios-app', 'Resources', 'recitation_pack.json'),
  path.join(repoRoot, 'uniapp-app', 'static', 'recitation', 'recitation_pack.json'),
];

const args = process.argv.slice(2);
const argValue = (name) => {
  const i = args.indexOf(name);
  return i >= 0 ? args[i + 1] : null;
};

const fail = (msg) => {
  console.error('ERROR: ' + msg);
  process.exit(1);
};

const sha256 = (buf) => crypto.createHash('sha256').update(buf).digest('hex');

const cleanLines = (lines) =>
  (lines || [])
    .map((s) => String(s == null ? '' : s).replace(/\u00a0/g, ' ').replace(/[ \t]+/g, ' ').trim())
    .filter((s) => s.length > 0);

// ---------- 1. 中文古诗文 ----------
const upstreamPath = argValue('--upstream');
if (!upstreamPath) fail('缺少 --upstream <data/poems.json>');
const upstreamBuf = fs.readFileSync(upstreamPath);
const lock = JSON.parse(fs.readFileSync(lockFile, 'utf8'))['chinese-language-k12'];
const digest = sha256(upstreamBuf);
if (digest !== lock.sha256) {
  fail(`上游文件 sha256 不匹配。\n  期望 ${lock.sha256}\n  实际 ${digest}\n若为有意升级，请同步更新 content/recitation/upstream.lock.json。`);
}
const upstream = JSON.parse(upstreamBuf.toString('utf8'));
const poems = upstream.poems;
if (!Array.isArray(poems) || poems.length === 0) fail('上游数据没有 poems 数组');

const STAGE_ORDER = { 小学: 0, 初中: 1, 高中: 2, 课外: 3, 英语: 4 };
const categoryOf = (form) => {
  const f = String(form || '');
  if (f === '文言') return '文言文';
  if (f.includes('楚辞')) return '楚辞';
  if (f.includes('曲')) return '曲';
  if (f.includes('词')) return '词';
  if (f.includes('文')) return '文';
  return '诗歌';
};
const levelOf = (x) => {
  if (x.stage === '小学' || x.stage === '初中') return Number.isFinite(Number(x.grade)) && Number(x.grade) > 0 ? Number(x.grade) : x.stage === '小学' ? 1 : 7;
  if (x.stage === '高中') return 10;
  if (x.stage === '课外') return 11;
  return 12;
};

// 文本约定（两端 App 依赖）：段落/诗节之间空一行（"\n\n"），诗节内的诗行用单个换行分隔。
// App 导入时按空行切成朗读段：一个诗节或一个自然段为一段，超长的无诗节文本再按行切。
//   - 诗行都很短（≤45 字）的诗：每 4 行一段
//   - 散文/词：每个自然段一段；过短的段落（如结尾感叹句）并入上一段
const zhText = (lines) => {
  if (lines.length <= 1) return lines.join('');
  const maxLen = Math.max(...lines.map((l) => l.length));
  if (maxLen <= 45) {
    const chunks = [];
    for (let i = 0; i < lines.length; i += 4) chunks.push(lines.slice(i, i + 4).join('\n'));
    return chunks.join('\n\n');
  }
  const blocks = [];
  for (const l of lines) {
    if (blocks.length && l.length < 16) blocks[blocks.length - 1] += '\n' + l;
    else blocks.push(l);
  }
  return blocks.join('\n\n');
};

// 课内篇目按教材册次（年级）排序；课外篇目保持上游顺序
const gradeRank = {};
Object.entries(upstream.byGrade || {}).forEach(([key, ids]) => {
  const grade = Number(String(key).split('-')[1]);
  ids.forEach((id, i) => {
    gradeRank[id] = (Number.isFinite(grade) ? grade : 99) * 10000 + i;
  });
});

const zhItems = [];
const seenIds = new Set();
for (const x of poems) {
  const text = zhText(cleanLines(x.fullLinesPunct && x.fullLinesPunct.length ? x.fullLinesPunct : x.linesPunct));
  if (!text) fail(`篇目 ${x.id}（${x.title}）正文为空`);
  if (String(x.license) !== 'public-domain') fail(`篇目 ${x.id}（${x.title}）不是公有领域：${x.license}`);
  const id = 'zh:' + x.id;
  if (seenIds.has(id)) fail('重复 id: ' + id);
  seenIds.add(id);
  const keyLines = x.recite === 'section' ? cleanLines(x.linesPunct) : [];
  zhItems.push({
    id,
    lang: 'ZH',
    stage: x.stage,
    level: levelOf(x),
    category: categoryOf(x.form),
    title: String(x.title || '').trim(),
    author: String(x.author || '佚名').trim(),
    dynasty: String(x.dynasty || '').trim(),
    volume: String(x.volume || '').trim(),
    recite: x.recite === 'section' ? 'section' : 'full',
    text,
    keyLines,
    source: SHAKE_SOURCE,
    _rank: gradeRank[x.id] == null ? Number.MAX_SAFE_INTEGER : gradeRank[x.id],
  });
}

// ---------- 1b. 现代散文、名著选读与作文范文（中文） ----------
// 维基文库文本：作者逝世满 50 年（≤ 1975）且原作发表于 1930 年及以前（美国公有领域）才允许收录；
// 作文范文必须是读伴原创（CC0）。任何一条不满足直接构建失败。
const modern = fs.existsSync(modernFile) ? JSON.parse(fs.readFileSync(modernFile, 'utf8')) : [];
const essays = fs.existsSync(essaysFile) ? JSON.parse(fs.readFileSync(essaysFile, 'utf8')) : [];
const extraZh = [];
for (const m of modern) {
  const tag = m.id || '(no id)';
  if (m.license !== 'public-domain') fail(`现代文 ${tag} 不是公有领域稿件：${m.license}`);
  const prov = m.provenance || {};
  if (!(prov.authorDiedYear > 0) || prov.authorDiedYear > 1975) fail(`现代文 ${tag} 作者卒年不符合公有领域条件：${prov.authorDiedYear}`);
  if (!(prov.publishedYear > 0) || prov.publishedYear > 1930) fail(`现代文 ${tag} 首发年不符合公有领域条件：${prov.publishedYear}`);
  if (!m.source || !prov.wikisourceUrl) fail(`现代文 ${tag} 缺少来源标注`);
  extraZh.push({ m, prefix: 'zh:modern:', source: m.source });
}
for (const e of essays) {
  const tag = e.id || '(no id)';
  if (e.license !== 'CC0-1.0') fail(`作文范文 ${tag} 许可应为 CC0：${e.license}`);
  if (e.author !== '读伴原创') fail(`作文范文 ${tag} 作者应为读伴原创：${e.author}`);
  if (!e.source) fail(`作文范文 ${tag} 缺少来源标注`);
  extraZh.push({ m: e, prefix: 'zh:essay:', source: e.source });
}
for (const { m, prefix, source } of extraZh) {
  if (!m.text || !m.title) fail(`${prefix}${m.id}: 缺少标题或正文`);
  const item = {
    id: prefix + m.id,
    lang: 'ZH',
    stage: m.stage || '课外',
    level: Number.isFinite(Number(m.level)) ? Number(m.level) : 11,
    category: m.category,
    title: m.title,
    author: m.author,
    dynasty: m.dynasty || '',
    volume: m.volume,
    recite: 'full',
    text: String(m.text).trim(),
    keyLines: [],
    source,
    _rank: Number.MAX_SAFE_INTEGER,
  };
  if (seenIds.has(item.id)) fail('重复 id: ' + item.id);
  seenIds.add(item.id);
  zhItems.push(item);
}

// ---------- 2. 英语名篇 ----------
const english = fs.existsSync(englishFile) ? JSON.parse(fs.readFileSync(englishFile, 'utf8')) : [];
const enItems = [];
for (const e of english) {
  // 英语文本保留诗节结构：先按空行分块，再清理每块内的行
  const enBlocks = String(e.text || '').split(/\n\s*\n/).map((b) => cleanLines(b.split('\n')).join('\n')).filter((b) => b.length > 0);
  const text = enBlocks.join('\n\n');
  if (!text) fail(`英语篇目 ${e.id} 正文为空`);
  const id = 'en:' + e.id;
  if (seenIds.has(id)) fail('重复 id: ' + id);
  seenIds.add(id);
  if (!String(e.source || '').includes('Project Gutenberg eBook #')) fail(`英语篇目 ${id} 缺少古腾堡计划出处（source 字段）`);
  enItems.push({
    id,
    lang: 'EN',
    stage: '英语',
    level: e.level === 2 ? 2 : 1,
    category: String(e.category || '').trim(),
    title: String(e.title || '').trim(),
    author: String(e.author || '').trim(),
    dynasty: '',
    volume: e.level === 2 ? '进阶' : '基础',
    recite: 'full',
    text,
    keyLines: [],
    source: e.source + '（公有领域）',
    _rank: enItems.length,
  });
}

// ---------- 3. 排序与输出 ----------
const items = [...zhItems, ...enItems].sort((a, b) => {
  const s = STAGE_ORDER[a.stage] - STAGE_ORDER[b.stage];
  if (s !== 0) return s;
  const l = a.level - b.level;
  if (l !== 0) return l;
  return a._rank - b._rank;
});

const stageCounts = {};
for (const it of items) stageCounts[it.stage] = (stageCounts[it.stage] || 0) + 1;

const pack = {
  schemaVersion: 1,
  packVersion: new Date().toISOString().slice(0, 10).replace(/-/g, '.'),
  attribution: {
    zh: `古诗文属公有领域（篇目整理自 chinese-language-k12 / 丢词大作战，CC BY 4.0，上游版本 ${lock.contentVersion}）；现代散文与名著选读取自中文维基文库的公有领域文本；作文范文为读伴原创（CC0）。`,
    en: 'English texts are public-domain works taken from Project Gutenberg; the selection was curated for ReadCraft.',
  },
  counts: stageCounts,
  items,
};

// 每个篇目独占一行，便于审阅与 diff
const head = JSON.stringify({ schemaVersion: pack.schemaVersion, packVersion: pack.packVersion, attribution: pack.attribution, counts: pack.counts });
const body = items.map((it) => {
  const { _rank, ...rest } = it;
  return '    ' + JSON.stringify(rest);
});
const jsonText = '{\n  "schemaVersion": ' + pack.schemaVersion + ',\n  "packVersion": "' + pack.packVersion + '",\n  "attribution": ' + JSON.stringify(pack.attribution) + ',\n  "counts": ' + JSON.stringify(pack.counts) + ',\n  "items": [\n' + body.join(',\n') + '\n  ]\n}\n';

fs.writeFileSync(packFile, jsonText, 'utf8');
for (const target of copies) {
  fs.mkdirSync(path.dirname(target), { recursive: true });
  fs.writeFileSync(target, jsonText, 'utf8');
}

console.log(`recitation_pack.json: ${items.length} 篇，${Buffer.byteLength(jsonText, 'utf8')} 字节，sha256 ${sha256(Buffer.from(jsonText, 'utf8')).slice(0, 16)}…`);
console.log('  ' + JSON.stringify(stageCounts));
console.log('  已同步: ' + copies.map((c) => path.relative(repoRoot, c)).join(', '));
