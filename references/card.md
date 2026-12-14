# 成果卡片生成细则（Result Card）

> 本文件是 `SKILL.md` 的资源文件，**按需读取**。主干只保留三步摘要，字段表与转义细节在这里。
> 何时生成：单 skill 优化完成出**单卡**；Phase 3 全量收尾出**总览卡**。

## 第 0 步：固化路径

文档里所有 `templates/`、`scripts/` 都相对 **darwin-skill 自身目录**，不是当前工作目录。

```bash
DARWIN_DIR="$(dirname "$(find ~ /workspace -path '*darwin*skill*/SKILL.md' 2>/dev/null | head -1)")"
OUT_DIR="$SKILL_DIR/darwin-out"; mkdir -p "$OUT_DIR"      # 与 SKILL.md 变量契约表一致
```

## 第 1 步：选模板（三选一，随机）

3 个独立 HTML 文件，**不是 CSS 类也不是 URL hash 切换**，直接选文件：

| 模板文件 | 视觉 | 支持字段 |
|---|---|---|
| `templates/result-card.html` | 暖白底 + 赤陶橙，信息量最全 | 全部（含 top2-*、improve-1/2/3） |
| `templates/result-card-dark.html` | 深色底，适合单 skill 战绩 | 无 top2-*，多一个 score-after-2 |
| `templates/result-card-white.html` | 极简白，只讲一个亮点 | 仅 date/skill-name/score-*/top1-* |

```bash
TPL=$(ls "$DARWIN_DIR"/templates/result-card*.html | shuf -n1)
cp "$TPL" "$OUT_DIR/card.html"
```

## 第 2 步：替换占位字段

模板里的占位符形如 `<span data-field="score-after">87</span>`。**下表是模板中真实存在的全部字段**（三模板并集 20 个：主模板 19 / dark 15 / white 10），不在表里的不要替换（改了也不生效）。字段数会随模板改版变化，**以 `grep -o 'data-field="[^"]*"' <模板> | sort -u` 实测为准**：

| 字段 | 含义 | 示例 |
|---|---|---|
| `date` | 生成日期 | `2026.08.09` |
| `skill-name` / `skill-id` | 卡片主标题 / 副标识 | `weekly-report` |
| `score-before` / `score-after` / `score-delta` | 优化前 / 后 / 增量 | `51.6` / `87.0` / `+35.4` |
| `top1-name` `top1-from` `top1-to` `top1-pct` `top1-story` | 头号改进维度：名称、前分、后分、涨幅%、一句话说明 | `指令具体性` `5` `9` `80` `补齐子agent调用规格` |
| `top2-*` | 次要改进维度，同上五件套（仅主模板有） | — |
| `improve-1/2/3` | 三条改进摘要，每条 ≤24 字（主模板与 dark 有） | `修复模板字段错配` |
| `score-after-2` | dark 模板中重复展示的终分 | `87.0` |

逐字段替换（`&` 与 `/` 需转义）：

```bash
sed -i 's|\(data-field="score-after"[^>]*>\)[^<]*|\187.0|' "$OUT_DIR/card.html"
```

替换完用 `grep -o 'data-field="[^"]*"' "$OUT_DIR/card.html" | sort -u` 复核。模板改版后本表可能过期，**以 grep 实测结果为准**。

## 第 3 步：截图

```bash
node --max-old-space-size=512 "$DARWIN_DIR/scripts/screenshot.mjs" "$OUT_DIR/card.html" "$OUT_DIR/card.png"
```

脚本行为（WorkBuddy 友好）：**优先用系统 Chromium 无头截图**（零依赖，沙箱自带 `/usr/bin/chromium`），2x 高清、整卡片；仅当系统 Chromium 不可用时才回退到 playwright/playwright-core 的元素级 `.card` 截图。加 `--open` 才尝试打开图片（Linux `xdg-open` / macOS `open` / Windows `start`，失败不中断）。**绝不要求本地 `npm i playwright`**——autopilot 下不会因缺 playwright 卡住；缺浏览器时留下 `card.html` 并在报告注明「截图待手动执行」。

## 品牌元素

卡片自带：顶部 Darwin.skill 标识 + 日期，底部「Train your Skills like you train your models」+ github.com/alchaincyf/darwin-skill。

## §assets：`assets/` 讲解用图（与卡片同属"可视化产物"，统一在此说明）

`assets/` 下有 `chart-rubric` / `chart-loop` / `chart-ratchet` / `chart-phases` 四张 `.html`，外加 `banner.svg`；每张各有 `-en` 英文版（文件名后缀 `-en.html`）。

**用法按客户端分流**：

| CLIENT | 怎么用 |
|---|---|
| `workbuddy` | 用 `show_widget` **内联渲染**（比截图快、无浏览器依赖）：读 html 文本传入 `widget_code`，`title` 用图名 |
| 其他 | 直接给文件绝对路径 `$DARWIN_DIR/assets/xxx.html`，让用户自己打开 |

**什么时候贴**：

- 用户问「rubric 怎么算 / 10 个维度是什么」→ `chart-rubric`
- 用户问「优化循环怎么转 / 每轮干什么」→ `chart-loop`
- 用户问「棘轮是什么 / 为什么退步要回滚」→ `chart-ratchet`
- Phase 3 报告开头 → `chart-phases`（一图讲清 Phase 0→3）
- 英文语境 → 一律换 `-en` 版

**缺失降级**：`assets/` 不存在或读取失败时，改用纯文字说明对应概念，报告不贴图、不报错中断（见 SKILL.md Phase 0 步骤 5 降级规则）。
