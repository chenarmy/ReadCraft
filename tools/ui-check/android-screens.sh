#!/usr/bin/env bash
# 在 Android 模拟器里走一遍 App 的主要页面并截图，供人工检查间距、层次和有没有重叠。
# 由 .github/workflows/android-screens.yml 调用，截图输出到 tools/ui-check/out/。
#
# 点击全靠「按文字找节点」：读取 uiautomator 导出的界面树，找到文字所在的节点，点它的中心。
# 这样不依赖写死的坐标，界面改了也不用改脚本；只有底部 Tab 额外给了坐标兜底。
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/tools/ui-check/out"
APK="$ROOT/android-app/app/build/outputs/apk/debug/app-debug.apk"
PKG=com.readcraft.app
mkdir -p "$OUT"

log() { echo "[screens] $*"; }

shot() {
  sleep "${2:-1}"
  adb exec-out screencap -p > "$OUT/$1.png"
  log "shot $1"
}

# 导出当前界面树到标准输出。先删旧文件，避免读到上一屏的内容；界面没静止时 dump 会失败，重试几次。
dump_xml() {
  adb shell rm -f /sdcard/ui.xml
  for attempt in 1 2 3 4 5 6 7 8; do
    adb shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1
    if adb shell "[ -s /sdcard/ui.xml ]" 2>/dev/null; then
      adb shell cat /sdcard/ui.xml
      return 0
    fi
    sleep 1
  done
  return 1
}

# 点击辅助程序：从标准输出读界面树，按文字 / 前缀找节点并点击
TAP_PY="$ROOT/tools/ui-check/_tap.py"
cat > "$TAP_PY" <<'PY'
import re, subprocess, sys
mode, want = sys.argv[1], sys.argv[2]
occ = int(sys.argv[3]) if len(sys.argv) > 3 else 1
xml = sys.stdin.read()
nodes = re.findall(r'<node [^>]*>', xml)
def attr(n, key):
    m = re.search(r'%s="([^"]*)"' % key, n)
    return m.group(1) if m else None
def match(n):
    return attr(n, 'text') == want or attr(n, 'content-desc') == want
if mode == 'text':
    hits = [n for n in nodes if match(n)]
    if not hits:
        print('NOT FOUND:', want)
    else:
        node = hits[occ - 1] if occ > 0 else hits[occ]
        x1, y1, x2, y2 = map(int, re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', node).groups())
        subprocess.run(['adb', 'shell', 'input', 'tap', str((x1 + x2) // 2), str((y1 + y2) // 2)])
        sys.exit(0)
elif mode == 'prefix':
    for n in nodes:
        t = attr(n, 'text') or ''
        if t.startswith(want):
            x1, y1, x2, y2 = map(int, re.search(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"', n).groups())
            subprocess.run(['adb', 'shell', 'input', 'tap', str((x1 + x2) // 2), str((y1 + y2) // 2)])
            sys.exit(0)
    print('NOT FOUND prefix:', want)
elif mode == 'has':
    sys.exit(0 if any(match(n) for n in nodes) else 1)
elif mode == 'hasprefix':
    sys.exit(0 if any((attr(n, 'text') or '').startswith(want) for n in nodes) else 1)
# 没找到时把当前屏幕上的文字打出来，方便排查走到了哪一屏
seen = []
for n in nodes:
    t = attr(n, 'text') or attr(n, 'content-desc')
    if t and t not in seen:
        seen.append(t)
print('ON SCREEN:', ' | '.join(seen[:40]))
sys.exit(1)
PY

# 按文字或 content-desc 点击。$1=文字（精确匹配）$2=第几个匹配（从 1 开始；-1 表示最后一个，用来点底部 Tab）$3=点击后等待秒数
tap_text() {
  dump_xml | python3 "$TAP_PY" text "$1" "${2:-1}"
  sleep "${3:-1}"
}

# 第一个文字以某个前缀开头的节点（比如篇目列表里的第一张卡）
tap_prefix() {
  dump_xml | python3 "$TAP_PY" prefix "$1"
  sleep 2
}

has_text() {
  dump_xml | python3 "$TAP_PY" has "$1" >/dev/null 2>&1
}

# 当前屏有没有以这段文字开头的节点（比如「下载中 45%」）
has_prefix() {
  dump_xml | python3 "$TAP_PY" hasprefix "$1" >/dev/null 2>&1
}

# 功能检查：找到文字记 PASS，找不到记 FAIL；脚本最后有 FAIL 就以失败退出
FAILS=0
check() {
  if has_text "$2"; then
    log "CHECK PASS: $1"
  else
    log "CHECK FAIL: $1（当前屏没有「$2」）"
    FAILS=$((FAILS + 1))
  fi
}

# 等一段文字出现（最多等 $2 轮，每轮读一次界面树再等 1 秒），到了返回 0
wait_text() {
  local i
  for i in $(seq 1 "${2:-10}"); do
    has_text "$1" && return 0
    sleep 1
  done
  return 1
}

# 当前屏没有这段文字时先往下滑几次再点（结果态的「展开」通常在错句卡片下面）
# 滑动从屏幕中上部起手，避开底部的固定操作栏（从操作栏上起手滑不动页面）
tap_text_scroll() {
  local want="$1" occ="${2:-1}" tries="${3:-3}"
  local i
  for i in $(seq 1 "$tries"); do
    if has_text "$want"; then
      tap_text "$want" "$occ" 1
      return 0
    fi
    adb shell input swipe 540 1300 540 450 300
    sleep 1
  done
  tap_text "$want" "$occ" 1
}

tap_xy() {
  adb shell input tap "$1" "$2"
  sleep 2
}

# 底部三个 Tab（1080×2280）。先用文字找，找不到时按坐标兜底
TAB_Y=2040
tab_today() { tap_text "今日" -1 2 || tap_xy 180 "$TAB_Y"; }
tab_homework() { tap_text "作业检查" -1 2 || tap_xy 540 "$TAB_Y"; }
tab_review() { tap_text "复习本" -1 2 || tap_xy 900 "$TAB_Y"; }

# 把「今日」的列表滚回最上面。v1.12 起列表会记住位置：从朗读页回来、切回 Tab 时可能停在列表中间，
# 顶部的「筛选 / 批量」图标和状态标签不在屏幕上，后面要点的就找不到
home_top() {
  local i
  for i in $(seq 1 10); do
    if has_text "今日任务"; then return 0; fi
    adb shell input swipe 540 600 540 1900 250
    sleep 1
  done
  return 1
}

# 把一份现成的数据文件写进 App 的私有目录（debug 包才能 run-as），用来展示需要历史数据的页面。
# 文件里的 __NOW_*__ 占位符替换成相对当前时间的真实时间戳。
seed_db() {
  local now_ms=$(( $(date +%s) * 1000 ))
  adb shell am force-stop "$PKG"
  sed -e "s/__NOW_MS__/${now_ms}/g" \
      -e "s/__NOW_MINUS_1H_MS__/$((now_ms - 3600000))/g" \
      -e "s/__NOW_MINUS_2H_MS__/$((now_ms - 7200000))/g" \
      -e "s/__NOW_MINUS_3H_MS__/$((now_ms - 10800000))/g" \
      -e "s/__NOW_MINUS_1D_MS__/$((now_ms - 86400000))/g" \
      -e "s/__NOW_MINUS_2D_MS__/$((now_ms - 172800000))/g" \
      -e "s/__NOW_MINUS_3D_MS__/$((now_ms - 259200000))/g" \
      -e "s/__NOW_MINUS_5D_MS__/$((now_ms - 432000000))/g" \
      -e "s/__NOW_MINUS_6D_MS__/$((now_ms - 518400000))/g" \
      -e "s/__NOW_MINUS_7D_MS__/$((now_ms - 604800000))/g" \
      -e "s/__NOW_MINUS_10D_MS__/$((now_ms - 864000000))/g" \
      -e "s/__NOW_MINUS_30M_MS__/$((now_ms - 1800000))/g" \
      -e "s/__NOW_MINUS_40M_MS__/$((now_ms - 2400000))/g" \
      -e "s/__NOW_MINUS_50M_MS__/$((now_ms - 3000000))/g" \
      "$1" | adb exec-in run-as "$PKG" sh -c 'cat > files/readcraft_db.json'
  adb shell run-as "$PKG" sh -c "rm -f files/readcraft_db.json.tmp"
  # 「我的篇目」记住的筛选条件和位置（v1.12）也一起清掉：每一节都从「全部」、最上面开始
  adb shell run-as "$PKG" sh -c "rm -f shared_prefs/readcraft_ui_state.xml" || true
  log "seeded db from $(basename "$1")"
}

launch() {
  adb shell am force-stop "$PKG"
  sleep 1
  adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
  sleep 4
}

# ---------- 准备 ----------
node "$ROOT/tools/ui-check/make-seeds.mjs"
log "install"
adb install -r "$APK" >/dev/null
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 0
adb shell settings put system font_scale 1.0
adb shell wm density 440
adb shell wm size 1080x2280

# ---------- 1. 全新安装：引导 ----------
launch
shot 01-onboarding-step1 5
tap_text "我是家长，先设置" && shot 02-onboarding-step2
tap_text "去配置" 1 2 && { shot 03-onboarding-settings; tap_text "高级设置" 1 1; shot 03b-onboarding-settings-advanced; tap_text "返回"; }
tap_text "先跳过" && shot 04-onboarding-step3
tap_text "完成" 1 2

# ---------- 2. 今日：空状态 ----------
shot 05-today-empty 2
tap_text "拍照或粘贴" 1 3
shot 05b-capture-three-entries 2
adb shell input keyevent 4
sleep 1

# ---------- 3. 背诵库：列表 → 预览 → 导入 ----------
tap_text "从背诵库选一篇" 1 4
shot 06-library-list 2
tap_prefix "《"
shot 07-library-preview 2
tap_text "导入并开始背诵" 1 4
log "after import: $(dump_xml | python3 "$TAP_PY" text '__probe__' 2>&1 | tail -n 1)"

# ---------- 4. 朗读页：背诵态三种遮盖 ----------
shot 08-practice-read 2
tap_text "遮住原文" && shot 09-practice-masked
tap_text "看首字" && shot 10-practice-first-char
tap_text "看原文"

# ---------- 5. 更多菜单、字号、朗读记录 ----------
tap_text "更多" && shot 11-practice-more
tap_text "关闭"
tap_text "字号" 1 1 && { shot 12-practice-font; tap_text "大一些"; tap_text "大一些"; shot 13-practice-font-large; tap_text "好了"; }
tap_text "更多" && { tap_text "朗读记录" && shot 14-history-empty; tap_text "关闭" || adb shell input keyevent 4; }
adb shell input keyevent 4
sleep 1

# ---------- 6. 今日：有一篇；另外两个 Tab；家长中心 ----------
shot 15-today-one 2
tab_homework && shot 16-homework
tab_review && shot 17-review-empty
tab_today
tap_text "家长中心" 1 1 && {
  shot 18-parent-center
  adb shell input swipe 540 1800 540 600 400
  shot 19-parent-center-scrolled
  adb shell input swipe 540 600 540 1800 400
  adb shell input swipe 540 1500 540 400 400
  sleep 1
  shot 19b-parent-center-reading
  tap_text "返回" || adb shell input keyevent 4
}

# ---------- 7. 带历史数据的页面：错句、结果态、逐字对照、朗读记录、过关的结果卡 ----------
seed_db "$ROOT/tools/ui-check/seed-result.json"
launch
shot 20-today-with-errors 2

# PDF 识别课文：任务卡片 → 已拆好的课文清单 → 识别失败
tap_text "添加" 1 2
tap_text "语文一年级上册.pdf" 1 3
shot 20b-pdf-import-ready 2
check "课文清单初始选中 2 篇" "导入选中的 2 篇"
tap_text "全选" 1 2
shot 20b2-pdf-import-select-all 1
check "课文清单全选" "导入选中的 3 篇"
tap_text "全不选" 1 2
shot 20b3-pdf-import-select-none 1
check "课文清单全不选" "导入选中的 0 篇"
tap_text "返回" 1 2
tap_text "数学练习册.pdf" 1 2
shot 20c-pdf-import-failed 2
tap_text "返回" 1 1
# 网络目录：目录列表 → 浏览（已下载 / 下载失败 / 旧版本建的任务按文件名认出来）→ 后台下载一份
tap_text "网络目录" 1 2
shot 20d-remote-catalog 2
# 本机起一个目录服务（模拟器里用 10.0.2.2:8765 访问）；/slow/ 下的 PDF 故意下得慢，好截「下载中」和通知栏进度
python3 "$ROOT/tools/ui-check/serve-fixtures.py" "$ROOT/tools/ui-check/fixtures" 8765 >/tmp/fixtures.log 2>&1 &
FIXTURES_PID=$!
sleep 1
tap_text "本机测试目录" 1 3
shot 20e-remote-catalog-marks 2
check "已下载的标记和计数" "已下载 2/5"
tap_text "语文三年级上册.pdf" 1 2 && { shot 20f-remote-catalog-downloaded-dialog 2; tap_text "取消" 1 1; }
tap_text "英语三年级上册.pdf" 1 2 && { shot 20g-remote-catalog-failed-dialog 2; tap_text "取消" 1 1; }
tap_text "数学四年级下册.pdf" 1 2 && { shot 20h-remote-catalog-download-dialog 2; tap_text "仅下载" 1 1; }
sleep 3
shot 20i-remote-catalog-downloading 1
# 下载时界面一直在变，读界面树经常读不到，所以这一条只记一行日志，不算失败；以截图为准
if has_prefix "下载中"; then log "CHECK PASS: 下载中显示百分比"; else log "CHECK INFO: 没读到「下载中」（下载时界面一直在变，以截图 20i 为准）"; fi
# 回到桌面：下载靠前台服务在后台继续，通知栏能看到进度
adb shell input keyevent 3
sleep 4
adb shell cmd statusbar expand-notifications
shot 20k-download-notification 2
adb shell cmd statusbar collapse
# 回到 App（不重启）：下载还在进行
sleep 2
adb shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
sleep 3
shot 20j-remote-catalog-after-background 2
# 等下完：标记变成「已下载」，计数加一
wait_text "已下载 3/5" 40
shot 20l-remote-catalog-downloaded 2
check "后台下载完成后标记已下载" "已下载 3/5"
# 下载失败的重试：地址已经不存在，重试后还是失败，行上显示原因
tap_text "英语三年级上册.pdf" 1 2 && { tap_text "重试下载" 1 3; shot 20m-remote-catalog-retry-failed 2; check "重试失败后仍是下载失败" "下载失败"; }
kill "$FIXTURES_PID" 2>/dev/null
# 网络目录是从「添加篇目」进来的：先「返回」退到目录列表，再按两次返回回到「今日」
tap_text "返回" 1 1
adb shell input keyevent 4
sleep 1
adb shell input keyevent 4
sleep 2
tab_today
wait_text "我的篇目" 8
check "离开网络目录后回到今日" "我的篇目"

# 朗读页左右滑动翻页：三段的《火烧云》左滑到第 2 段，再右滑回第 1 段
tap_text_scroll "《火烧云》·萧红" 1 5
shot 20n-practice-swipe-page1 2
check "打开时在第 1 段" "第 1 / 3 段"
adb shell input swipe 900 1100 180 1100 250
sleep 2
shot 20o-practice-swipe-page2 1
check "左滑到第 2 段" "第 2 / 3 段"
adb shell input swipe 180 1100 900 1100 250
sleep 2
shot 20p-practice-swipe-back-page1 1
check "右滑回第 1 段" "第 1 / 3 段"
adb shell input keyevent 4
sleep 2
# 回到「今日」时列表停在刚才找《火烧云》滚到的位置（v1.12 记住位置），先滚回最上面
home_top

# 我的篇目的筛选弹窗：筛选图标 → 勾一个教材 →「查看 N 篇」→ 列表只剩那一册、摘要行出现 → 清除后恢复
shot 20w-today-filter-entry 2
tap_text "筛选" 1 2
shot 20x-today-filter-sheet 1
tap_text "小学·一年级上册 1" 1 1
shot 20y-today-filter-sheet-tag 1
tap_prefix "查看 "
sleep 2
shot 20z-today-filter-applied 1
check "按教材筛选后只剩这一册" "全部 1"
check "状态数字跟着教材变" "今日复习 1"
# 筛选条件一直保留（v1.12）：切到「复习本」再切回「今日」，筛选还在
tab_review
sleep 1
tab_today
sleep 1
shot 20z2-today-filter-kept 1
check "切走再切回来筛选条件还在" "全部 1"
tap_text "清除筛选" 1 2
shot 210-today-filter-cleared 1
check "清除筛选后恢复" "全部 6"

# 弹窗「排序」一节下面有「倒序」开关（v1.12）：往下滚到底看得到，打开后点「查看」摘要行写「倒序」；再清掉
tap_text "筛选" 1 2
sleep 1
adb shell input swipe 540 1900 540 800 500
sleep 1
shot 20x2-today-filter-sheet-sort 1
check "筛选弹窗「排序」下面有「倒序」开关" "倒序"
tap_text "倒序" 1 1
shot 20x3-today-filter-sheet-reverse 1
tap_prefix "查看 "
sleep 2
shot 20z3-today-filter-reverse 1
check "倒序生效后摘要行写「倒序」" "倒序"
tap_text "清除筛选" 1 2
sleep 1
check "清除倒序后恢复" "全部 6"

tap_text "《静夜思》·李白" 1 3
shot 21-practice-pending 2
tap_text "去练一句" 1 1
shot 22-result 2
adb shell input swipe 540 1700 540 900 400
shot 22b-result-errors
tap_text_scroll "展开" 1 3 && shot 23-result-details 2
adb shell input swipe 540 1300 540 400 400
shot 24-result-scrolled 1
tap_text "更多" && { tap_text "朗读记录" 1 1; shot 26-history 2; tap_prefix "第 1 段" || true; shot 27-history-detail 2; tap_text "关闭" || adb shell input keyevent 4; tap_text "关闭" || adb shell input keyevent 4; }
adb shell input keyevent 4
sleep 1
tab_review && shot 25-review-with-errors
tab_today
home_top

# 读得很准的篇目：先筛「今日复习」让到期的《悯农》出现在列表里，再从「更多」进结果态，看绿色结论卡
tap_prefix "今日复习"
# 列表上面多了搜索框和教材筛选，第二篇可能要往下滚才看得到
tap_text_scroll "《悯农》·李绅" 1 4 || true
tap_text "更多" && { tap_text "逐字对照" 1 1; shot 28-result-passed 2; }

# 我的篇目：批量删除（进入选择模式 → 选一篇 → 全选 → 确认 → 删光后的空态）
adb shell input keyevent 4
sleep 2
tab_today
home_top
# 筛选条件现在会一直保留（v1.12）：上一步为了看《悯农》点的「今日复习」还在，这一节要从「全部」的 6 篇开始
tap_prefix "全部 "
shot 20q-today-before-batch 2
tap_text "批量" 1 2
shot 20r-today-select-mode 1
tap_text_scroll "《静夜思》·李白" -1 1
shot 20s-today-select-one 1
check "选了一篇" "已选 1 篇"
tap_text "全选" 1 1
shot 20t-today-select-all 1
check "全选了 6 篇" "已选 6 篇"
tap_text "删除 6 篇" 1 2
shot 20u-today-batch-confirm 1
tap_text "删除" 1 2
shot 20v-today-after-batch 2
check "删光后显示空态" "还没有篇目"

# ---------- 8. 长标题、很多段、大字号：最容易挤在一起的情况 ----------
seed_db "$ROOT/tools/ui-check/seed-stress.json"
launch
shot 30-stress-long-title 2
tap_prefix "《"
shot 31-stress-practice 2
tap_text "下一段" 1 1
shot 32-stress-segment-switcher
tap_text "遮住原文" && shot 32b-stress-masked
adb shell input keyevent 4
adb shell settings put system font_scale 1.3
launch
shot 33-stress-large-font-today 2
tap_prefix "《"
shot 34-stress-large-font-practice
tap_text "更多" && { shot 35-stress-large-font-more; tap_text "关闭" || adb shell input keyevent 4; }
adb shell settings put system font_scale 1.0

rm -f "$TAP_PY"
log "done: $(ls "$OUT" | wc -l) screenshots, $FAILS check(s) failed"
ls -la "$OUT"
[ "$FAILS" -eq 0 ]
