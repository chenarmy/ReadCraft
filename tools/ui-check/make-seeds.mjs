// 生成 Android 截图检查用的测试数据（seed-result.json、seed-stress.json）。
// 时间用占位符，运行时由 android-screens.sh 替换成真实时间戳。
// 用法：node tools/ui-check/make-seeds.mjs
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));
const jingyeText = '床前明月光，疑是地上霜。\n举头望明月，低头思故乡。';

const session = (id, at, label, recognized, accuracy, errorCount, feedback = '') => ({
  id, articleId: 'art_seed_jingyesi', createdAt: at, createdAtLabel: label,
  mode: '看原文朗读', pageIndex: 0, audioPath: '', durationSec: 15, wpm: 58,
  recognizedText: recognized, accuracy, errorCount, aiFeedback: feedback,
  sentenceStartIndex: 0, sentenceCount: 2
});

const result = {
  version: '1.4.0',
  articles: [
    {
      id: 'art_seed_jingyesi', title: '《静夜思》·李白', lang: 'ZH', tag: '小学·一年级下册', sourceType: '背诵库',
      content: jingyeText, pages: [jingyeText], status: 'PRACTICING', archived: false,
      createdAt: '__NOW_MINUS_3H_MS__', updatedAt: '__NOW_MINUS_2H_MS__', lastPassedAt: 0, reviewStage: 0,
      sessions: [
        session('sess_seed_0', '__NOW_MINUS_3H_MS__', '12-20 18:02', '床前明月光，疑是地上霜。举头望明月，低头是故乡。', 78, 2),
        session('sess_seed_1', '__NOW_MINUS_2H_MS__', '12-20 19:16', '床前明月光，疑是地上霜。举头望明月，低头是故乡。', 90, 1,
          '这一遍比上次流畅多了。「思」读成了「是」，把「低头思故乡」单独再读两遍就记住了。')
      ],
      pendingErrors: [
        { sentenceIndex: 0, pageIndex: 0, text: '床前明月光，疑是地上霜。', summary: '漏读「明月」', resolved: false, lastVerifyAccuracy: 0, lastRecognizedText: '', lastAudioPath: '' },
        { sentenceIndex: 1, pageIndex: 0, text: '举头望明月，低头思故乡。', summary: '误读「思 → 是」', resolved: false, lastVerifyAccuracy: 50, lastRecognizedText: '举头望明月，低头是故乡。', lastAudioPath: '' },
        { sentenceIndex: 0, pageIndex: 0, text: '床前明月光，疑是地上霜。', summary: '家长确认读对了', resolved: true, lastVerifyAccuracy: 95, lastRecognizedText: '', lastAudioPath: '' }
      ]
    },
    {
      // 今天刚过关：任务卡里算作已完成
      id: 'art_seed_chunxiao', title: '《春晓》·孟浩然', lang: 'ZH', tag: '小学·一年级下册', sourceType: '背诵库',
      content: '春眠不觉晓，处处闻啼鸟。\n夜来风雨声，花落知多少。', pages: [], status: 'PASSED', archived: false,
      createdAt: '__NOW_MINUS_1D_MS__', updatedAt: '__NOW_MINUS_2H_MS__', lastPassedAt: '__NOW_MINUS_2H_MS__', reviewStage: 0,
      sessions: [], pendingErrors: []
    },
    {
      // 到期复习：任务卡排第一
      id: 'art_seed_yonge', title: '《咏鹅》·骆宾王', lang: 'ZH', tag: '小学·一年级上册', sourceType: '背诵库',
      content: '鹅，鹅，鹅，曲项向天歌。白毛浮绿水，红掌拨清波。', pages: [], status: 'PASSED', archived: false,
      createdAt: '__NOW_MINUS_10D_MS__', updatedAt: '__NOW_MINUS_2D_MS__', lastPassedAt: '__NOW_MINUS_2D_MS__', reviewStage: 0,
      sessions: [], pendingErrors: []
    },
    {
      // 读得很准的一篇：从「更多 → 逐字对照」进去能看到绿色的「过关啦」结论卡
      id: 'art_seed_minong', title: '《悯农》·李绅', lang: 'ZH', tag: '小学·二年级上册', sourceType: '背诵库',
      content: '锄禾日当午，汗滴禾下土。\n谁知盘中餐，粒粒皆辛苦。', pages: [], status: 'PASSED', archived: false,
      createdAt: '__NOW_MINUS_6D_MS__', updatedAt: '__NOW_MINUS_5D_MS__', lastPassedAt: '__NOW_MINUS_5D_MS__', reviewStage: 1,
      sessions: [{
        id: 'sess_seed_minong', articleId: 'art_seed_minong', createdAt: '__NOW_MINUS_5D_MS__', createdAtLabel: '12-16 20:08',
        mode: '看原文朗读', pageIndex: 0, audioPath: '', durationSec: 11, wpm: 62,
        recognizedText: '锄禾日当午，汗滴禾下土。谁知盘中餐，粒粒皆辛苦。', accuracy: 100, errorCount: 0, aiFeedback: '',
        sentenceStartIndex: 0, sentenceCount: 2
      }],
      pendingErrors: []
    },
    {
      id: 'art_seed_sonnet',
      title: "Sonnet 18: Shall I compare thee to a summer's day? · William Shakespeare",
      lang: 'EN', tag: '英语·基础', sourceType: '背诵库',
      content: "Shall I compare thee to a summer's day?\nThou art more lovely and more temperate:\nRough winds do shake the darling buds of May,\nAnd summer's lease hath all too short a date:",
      pages: [], status: 'PRACTICING', archived: false,
      createdAt: '__NOW_MINUS_5D_MS__', updatedAt: '__NOW_MINUS_5D_MS__', lastPassedAt: 0, reviewStage: 0,
      sessions: [], pendingErrors: []
    },
    {
      // 12 句、每段 5 句 → 3 段：用来截图检查朗读页左右滑动翻页（已通关、复习计划已完成，不进今日任务）
      id: 'art_seed_huoshaoyun', title: '《火烧云》·萧红', lang: 'ZH', tag: '语文·三年级下册', sourceType: 'PDF导入',
      content: '晚饭过后，火烧云上来了。\n霞光照得小孩子的脸红红的。\n大白狗变成红的了。\n红公鸡变成金的了。\n黑母鸡变成紫檀色的了。\n喂猪的老头儿笑盈盈的。\n他的两头小白猪变成小金猪了。\n旁边走来个乘凉的人对他说。\n您老人家必要高寿，您老是金胡子了。\n天空的云从西边一直烧到东边。\n红彤彤的，好像是天空着了火。\n一会儿红彤彤的，一会儿金灿灿的。',
      pages: [], status: 'PASSED', archived: false,
      createdAt: '__NOW_MINUS_3D_MS__', updatedAt: '__NOW_MINUS_1D_MS__', lastPassedAt: '__NOW_MINUS_1D_MS__', reviewStage: 5,
      sessions: [], pendingErrors: []
    }
  ],
  homeworks: [],
  libraryItems: [],
  // PDF 识别任务：一条已经拆好课文、一条识别失败，用来截图检查任务卡片和详情页
  pdfImports: [
    {
      id: 'pdf_seed_ready', fileName: '语文一年级上册.pdf', filePath: '/data/data/com.readcraft.app/files/pdf_imports/pdf_seed_ready.pdf',
      tag: '语文·一年级上册', status: 'ready', stageLabel: '找到 3 篇课文', pageCount: 12, pages: [],
      lessons: [
        { id: 'l1', title: '秋天', author: '', text: '天气凉了，树叶黄了，一片片叶子从树上落下来。\n\n天空那么蓝，那么高。', startPage: 2, endPage: 3, selected: true, importedArticleId: '' },
        { id: 'l2', title: '小小的船', author: '叶圣陶', text: '弯弯的月儿小小的船，小小的船儿两头尖。', startPage: 5, endPage: 5, selected: true, importedArticleId: '' },
        { id: 'l3', title: '江南', author: '汉乐府', text: '江南可采莲，莲叶何田田。', startPage: 9, endPage: 9, selected: false, importedArticleId: '' }
      ],
      createdAt: '__NOW_MINUS_1H_MS__', updatedAt: '__NOW_MINUS_1H_MS__'
    },
    {
      id: 'pdf_seed_failed', fileName: '数学练习册.pdf', filePath: '/data/data/com.readcraft.app/files/pdf_imports/pdf_seed_failed.pdf',
      tag: '数学·一年级上册', status: 'failed', stageLabel: '识别失败', error: '没有找到课文。请确认这是语文教材，或者点「再试一次」。',
      pageCount: 0, pages: [], lessons: [], createdAt: '__NOW_MINUS_2H_MS__', updatedAt: '__NOW_MINUS_2H_MS__'
    },
    // 从网络目录来的：一份下载成功（等用户点「识别课文」）、一份下载失败；本机测试目录里同名的两项会显示对应的标记
    {
      id: 'pdf_seed_downloaded', fileName: '语文三年级上册.pdf', filePath: '/data/data/com.readcraft.app/files/pdf_imports/pdf_seed_downloaded.pdf',
      tag: '语文·三年级上册', sourceUrl: 'http://10.0.2.2:8765/语文三年级上册.pdf', status: 'downloaded',
      stageLabel: '下载成功', progressCurrent: 100, progressTotal: 100,
      pageCount: 0, pages: [], lessons: [], createdAt: '__NOW_MINUS_40M_MS__', updatedAt: '__NOW_MINUS_40M_MS__'
    },
    {
      id: 'pdf_seed_download_failed', fileName: '英语三年级上册.pdf', filePath: '/data/data/com.readcraft.app/files/pdf_imports/pdf_seed_download_failed.pdf',
      tag: '英语·三年级上册', sourceUrl: 'http://10.0.2.2:8765/missing.pdf', status: 'download_failed',
      stageLabel: '下载失败', error: '文件不存在（404），可能已经从目录里移走了。',
      pageCount: 0, pages: [], lessons: [], createdAt: '__NOW_MINUS_30M_MS__', updatedAt: '__NOW_MINUS_30M_MS__'
    }
  ],
  remoteCatalogs: [
    {
      id: 'catalog_seed', title: '示例教材目录', url: 'https://example.com/catalog.json', createdAt: '__NOW_MINUS_3H_MS__'
    },
    {
      // 截图脚本在本机 8765 端口起了一个目录服务（serve-fixtures.py），模拟器里用 10.0.2.2 访问
      id: 'catalog_seed_local', title: '本机测试目录', url: 'http://10.0.2.2:8765/catalog.json', createdAt: '__NOW_MINUS_50M_MS__'
    }
  ]
};

// 压力数据：超长标题、30 段、超长错句、英文长标题——最容易挤在一起的情况
const longPages = [];
for (let i = 1; i <= 30; i++) {
  longPages.push(`第${i}句：故人西辞黄鹤楼，烟花三月下扬州。孤帆远影碧空尽，唯见长江天际流。`);
}
const essayLine = '庆历四年春，滕子京谪守巴陵郡。越明年，政通人和，百废具兴，乃重修岳阳楼，增其旧制，刻唐贤今人诗赋于其上，属予作文以记之。';

const stress = {
  version: '1.4.0',
  articles: [
    {
      id: 'art_stress_long',
      title: '《黄鹤楼送孟浩然之广陵·一个非常非常长的标题用来测试换行和省略是否正常》·李白',
      lang: 'ZH', tag: '小学·五年级上册·课外拓展·很长很长的分类标签', sourceType: '背诵库',
      content: longPages.join('\n\n'), pages: longPages, status: 'PRACTICING', archived: false,
      createdAt: '__NOW_MINUS_1D_MS__', updatedAt: '__NOW_MINUS_1H_MS__', lastPassedAt: 0, reviewStage: 0,
      sessions: [], pendingErrors: []
    },
    {
      id: 'art_stress_essay', title: '《岳阳楼记》·范仲淹', lang: 'ZH', tag: '初中·九年级上册', sourceType: '背诵库',
      content: essayLine, pages: [essayLine], status: 'PRACTICING', archived: false,
      createdAt: '__NOW_MINUS_2D_MS__', updatedAt: '__NOW_MINUS_2D_MS__', lastPassedAt: 0, reviewStage: 0,
      sessions: [],
      pendingErrors: [{
        sentenceIndex: 0, pageIndex: 0, text: essayLine,
        summary: '误读「滕子京 → 腾子经」 · 漏读「谪」 · 误读「属 → 嘱」 等5处',
        resolved: false, lastVerifyAccuracy: 60,
        lastRecognizedText: '庆历四年春，腾子经谪守巴陵郡。越明年，政通人和，百废具兴，乃重修岳阳楼，增其旧制，刻唐贤今人诗赋于其上，嘱予作文以记之。',
        lastAudioPath: ''
      }]
    },
    {
      id: 'art_stress_en',
      title: "A Red, Red Rose · Robert Burns · O my Luve is like a red, red rose, That's newly sprung in June",
      lang: 'EN', tag: '英语·基础', sourceType: '背诵库',
      content: "O my Luve is like a red, red rose\nThat's newly sprung in June;\nO my Luve is like the melody\nThat's sweetly played in tune.",
      pages: [], status: 'PRACTICING', archived: false,
      createdAt: '__NOW_MINUS_7D_MS__', updatedAt: '__NOW_MINUS_3D_MS__', lastPassedAt: 0, reviewStage: 0,
      sessions: [], pendingErrors: []
    }
  ],
  homeworks: [],
  libraryItems: []
};

for (const [name, data] of [['seed-result.json', result], ['seed-stress.json', stress]]) {
  fs.writeFileSync(path.join(here, name), JSON.stringify(data, null, 2) + '\n', 'utf8');
  console.log(`${name}: ${data.articles.length} articles`);
}
