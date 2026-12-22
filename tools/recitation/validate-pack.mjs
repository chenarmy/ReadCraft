// 校验「背诵库」数据包及各端副本。CI 的 Verify 任务会执行；也可在本地直接运行：
//   node tools/recitation/validate-pack.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const repoRoot = path.resolve(here, '..', '..');
const source = path.join(repoRoot, 'content', 'recitation', 'recitation_pack.json');
const modernFile = path.join(repoRoot, 'content', 'recitation', 'modern', 'zh_extra.json');
const essaysFile = path.join(repoRoot, 'content', 'recitation', 'essays', 'essays.json');
const englishFile = path.join(repoRoot, 'content', 'recitation', 'english', 'english.json');
const copies = {
  android: path.join(repoRoot, 'android-app', 'app', 'src', 'main', 'assets', 'recitation_pack.json'),
  ios: path.join(repoRoot, 'ios-app', 'Resources', 'recitation_pack.json'),
  uniapp: path.join(repoRoot, 'uniapp-app', 'static', 'recitation', 'recitation_pack.json'),
};

const errors = [];
const warn = [];
const fail = (msg) => errors.push(msg);

const raw = fs.readFileSync(source);
const pack = JSON.parse(raw.toString('utf8'));

if (pack.schemaVersion !== 1) fail(`schemaVersion 应为 1，实际 ${pack.schemaVersion}`);
if (!/^\d{4}\.\d{2}\.\d{2}$/.test(String(pack.packVersion))) fail(`packVersion 格式不对：${pack.packVersion}`);
if (!pack.attribution || !pack.attribution.zh || !pack.attribution.en) fail('缺少数据来源署名（attribution）');
if (!Array.isArray(pack.items) || pack.items.length === 0) fail('items 为空');

const STAGES = ['小学', '初中', '高中', '课外', '英语'];
const counts = {};
const ids = new Set();
let keyLinePieces = 0;
for (const it of pack.items) {
  const tag = it.id || '(no id)';
  for (const key of ['id', 'lang', 'stage', 'title', 'text', 'recite', 'category', 'volume']) {
    if (it[key] === undefined || it[key] === null || it[key] === '') fail(`${tag}: 缺少字段 ${key}`);
  }
  if (ids.has(it.id)) fail(`重复 id: ${it.id}`);
  ids.add(it.id);
  if (it.lang !== 'ZH' && it.lang !== 'EN') fail(`${tag}: lang 非法 ${it.lang}`);
  if (!STAGES.includes(it.stage)) fail(`${tag}: stage 非法 ${it.stage}`);
  if ((it.stage === '英语') !== (it.lang === 'EN')) fail(`${tag}: stage 与 lang 不匹配`);
  if (!Number.isInteger(it.level) || it.level < 0) fail(`${tag}: level 非法 ${it.level}`);
  if (it.recite !== 'full' && it.recite !== 'section') fail(`${tag}: recite 非法 ${it.recite}`);
  if (it.recite === 'section') {
    keyLinePieces++;
    if (!Array.isArray(it.keyLines) || it.keyLines.length === 0) fail(`${tag}: section 篇目缺少名句 keyLines`);
    else if (it.keyLines.some((k) => typeof k !== 'string' || !k.trim())) fail(`${tag}: keyLines 含空行`);
  }
  const t = String(it.text);
  if (!t.trim()) fail(`${tag}: 正文为空`);
  if (/\t/.test(t)) fail(`${tag}: 正文含制表符`);
  if (/^[ \t]|[ \t]$/m.test(t)) fail(`${tag}: 正文行首或行尾有空格`);
  if (/\n{3,}/.test(t)) fail(`${tag}: 正文含连续空行`);
  if (/\[Illustration\]|<[a-zA-Z/]|_\d+\s*$|\[\d+\]/m.test(t)) fail(`${tag}: 正文残留标记`);
  if (/[\uFFFD]/.test(t)) fail(`${tag}: 正文含乱码替换字符`);
  if (t.startsWith('\n') || t.endsWith('\n')) fail(`${tag}: 正文首尾有多余换行`);
  if (!it.source || !String(it.source).trim()) fail(`${tag}: 缺少来源标注 source`);
  counts[it.stage] = (counts[it.stage] || 0) + 1;
}

for (const stage of STAGES) {
  if (counts[stage] !== (pack.counts || {})[stage]) fail(`counts.${stage} 记录为 ${pack.counts && pack.counts[stage]}，实际 ${counts[stage] || 0}`);
}
if ((counts['小学'] || 0) < 75 || (counts['初中'] || 0) < 60 || (counts['高中'] || 0) < 72) fail('课标背诵篇目数量不足（小学 75 / 初中 60 / 高中 72）');
if ((counts['英语'] || 0) < 30) fail('英语篇目少于 30 篇');

// 公有领域守卫：内置库只能收录公有领域文本，不得混入受版权保护的教材课文（仓库为公开仓库，放进来就等于公开传播）
for (const it of pack.items) {
  if (it.lang === 'ZH' && /外研社|外语教学与研究出版社/.test(String(it.text) + String(it.title))) {
    fail(`${it.id}: 疑似教材课文，内置库不得收录受版权保护的教材内容`);
  }
  if (it.lang === 'EN' && /Our World|Outcomes|Side by Side/i.test(String(it.title))) {
    fail(`${it.id}: 疑似教材课文标题，内置库不得收录受版权保护的教材内容`);
  }
}

// 现代散文与名著选读（维基文库）：作者逝世满 50 年（≤ 1975）且原作发表于 1930 年及以前（美国公有领域）
const modern = fs.existsSync(modernFile) ? JSON.parse(fs.readFileSync(modernFile, 'utf8')) : [];
const modernIds = new Set();
for (const m of modern) {
  const tag = `现代文 ${m.id}`;
  modernIds.add('zh:modern:' + m.id);
  if (m.license !== 'public-domain') fail(`${tag}: 许可应为 public-domain，实际 ${m.license}`);
  const prov = m.provenance || {};
  if (!(Number(prov.authorDiedYear) > 0) || Number(prov.authorDiedYear) > 1975) fail(`${tag}: 作者卒年 ${prov.authorDiedYear} 不满足「逝世满 50 年」`);
  if (!(Number(prov.publishedYear) > 0) || Number(prov.publishedYear) > 1930) fail(`${tag}: 首发年 ${prov.publishedYear} 不满足美国公有领域条件（≤ 1930）`);
  if (!prov.wikisourceUrl || !Number(prov.revid)) fail(`${tag}: 缺少维基文库页面地址或版本号`);
  if (m.author === '读伴原创' || /读伴/.test(m.author)) fail(`${tag}: 原创范文不应混入维基文库稿件`);
  if (!/public-domain/.test(m.license)) fail(`${tag}: 缺少公有领域依据`);
  const item = pack.items.find((i) => i.id === 'zh:modern:' + m.id);
  if (!item) fail(`${tag}: 数据包里找不到对应篇目`);
  else if (item.text !== String(m.text).trim()) fail(`${tag}: 数据包正文与源文件不一致，请重新运行 build-pack.mjs`);
  if (item && !String(item.source).includes('维基文库')) fail(`${tag}: 来源标注应写明中文维基文库`);
}
if (modern.length === 0) fail('缺少现代文源文件 content/recitation/modern/zh_extra.json');

// 作文范文：必须为读伴原创（CC0），不得混入外部版权作文
const essays = fs.existsSync(essaysFile) ? JSON.parse(fs.readFileSync(essaysFile, 'utf8')) : [];
const essayIds = new Set();
for (const e of essays) {
  const tag = `作文范文 ${e.id}`;
  essayIds.add('zh:essay:' + e.id);
  if (e.license !== 'CC0-1.0') fail(`${tag}: 许可应为 CC0-1.0，实际 ${e.license}`);
  if (e.author !== '读伴原创') fail(`${tag}: 作者应为读伴原创，实际 ${e.author}`);
  if (!/读伴原创|CC0/.test(String(e.source))) fail(`${tag}: 来源标注应写明读伴原创 / CC0`);
  const item = pack.items.find((i) => i.id === 'zh:essay:' + e.id);
  if (!item) fail(`${tag}: 数据包里找不到对应篇目`);
  else if (item.text !== String(e.text).trim()) fail(`${tag}: 数据包正文与源文件不一致，请重新运行 build-pack.mjs`);
}
if (essays.length === 0) fail('缺少作文范文源文件 content/recitation/essays/essays.json');

// 课外新增三类必须全部来自上面两份源文件，不能混入来源不明的篇目
for (const it of pack.items) {
  if (['现代散文', '名著选读', '作文范文'].includes(it.volume) && !modernIds.has(it.id) && !essayIds.has(it.id)) {
    fail(`${it.id}: 课内外延篇目 ${it.volume} 未在源文件中登记来源与许可`);
  }
}

// 英语名篇：必须都能追溯到 Project Gutenberg 电子书编号
const english = fs.existsSync(englishFile) ? JSON.parse(fs.readFileSync(englishFile, 'utf8')) : [];
const enIds = new Set();
for (const e of english) {
  const tag = `英语名篇 ${e.id}`;
  enIds.add('en:' + e.id);
  if (!/Project Gutenberg eBook #\d+/.test(String(e.source))) fail(`${tag}: 缺少 Project Gutenberg 电子书编号`);
  if (!/Project Gutenberg/.test(String(e.source))) fail(`${tag}: 来源标注应写明 Project Gutenberg`);
  const item = pack.items.find((i) => i.id === 'en:' + e.id);
  if (!item) fail(`${tag}: 数据包里找不到对应篇目`);
  else if (!/Project Gutenberg/.test(String(item.source))) fail(`${tag}: 数据包来源标注应写明 Project Gutenberg`);
}
if (english.length < 30) fail('英语名篇数量不足 30 篇');

for (const [name, file] of Object.entries(copies)) {
  if (!fs.existsSync(file)) { fail(`${name} 副本不存在：${path.relative(repoRoot, file)}`); continue; }
  const copy = fs.readFileSync(file);
  if (!copy.equals(raw)) fail(`${name} 副本与 content/recitation/recitation_pack.json 不一致，请重新运行 node tools/recitation/build-pack.mjs --upstream <data/poems.json>`);
}

for (const w of warn) console.warn('WARN  ' + w);
if (errors.length) {
  for (const e of errors) console.error('ERROR ' + e);
  process.exit(1);
}
console.log(`recitation_pack.json OK: ${pack.items.length} 篇（${STAGES.map((s) => `${s} ${counts[s] || 0}`).join('，')}），其中 ${keyLinePieces} 篇支持「仅背名句」，${raw.length} 字节，各端副本一致。`);
