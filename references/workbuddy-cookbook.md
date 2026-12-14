# WorkBuddy 能力注入目录（workbuddy-cookbook.md）

本文件是 darwin-skill 的**配套资源**，用于「把别的 skill 针对 WorkBuddy 适配」。当被优化 skill 的目标客户端是 WorkBuddy 时，按下面的分类把对应专有特性注入该 skill 的 SKILL.md。

> 原则：**只在目标客户端确为 WorkBuddy 时注入**（**仅适用类 1–7**；类 8–11 是客户端无关的韧性能力，`INJECT_WB=0` 也照查照注，规格在 `resilience.md`），不假设未知环境；注入的是「可调用能力 + 具体片段」，不是背景知识。

## WorkBuddy 沙箱能力清单（darwin 自身也直接用）

| 能力 | 事实 / 路径 | 用途 |
|---|---|---|
| Shell | `zsh`（默认），Ubuntu 22.04，可联网 | 文件/ git / 进程操作；数组遍历避免 `$VAR` 不分词 |
| Python | 3.11，已预装 `matplotlib plotly seaborn pandas numpy openpyxl reportlab weasyprint xhtml2pdf pdf2image PIL markdown beautifulsoup4 requests tabulate` | 图表、数据处理、PDF 生成，无需 pip install |
| Node | 22.x，`pnpm`/`yarn` 可用 | 前端/脚本 |
| 浏览器 | 系统 `chromium` `/usr/bin/chromium`（及 `google-chrome`） | 截图、网页渲染、自动化；优先用系统浏览器而非本地 playwright |
| 子agent | `Agent` 工具（general-purpose / Explore / Plan），可并发 | 并行盲评、批量实测 |
| 结果呈现 | `open_result_view`（打开本地文件/报告）、`show_widget`（内联 SVG/HTML 可视化） | 交付成果给用户 |
| 移动端交付 | `mobile_*`：分享文件/图片/文本、写剪贴板、存备忘录 | 把产物推给用户 |
| 知识存档 | `mobile_ima_saveContent`（IMA 知识库）、`mobile_tencentDocs_saveContent`（腾讯文档） | 持久化报告/数据 |
| 技能库 | `pdf` `docx` `xlsx` `pptx` `browser-automation` `playwright-cli` `computer-use` | 文档/网页类任务直接调用 |

## 预装库优先（零安装原则，R20）

优化后的 skill 在 WorkBuddy 沙箱里**直接 import 已预装库**，不要写 `pip install` / `npm i`——沙箱已预装且联网，安装反而慢、还可能因权限失败。darwin 注入片段时把下表「片段」列作为可复制起点，并加 `目标客户端=WorkBuddy 时生效` 声明。

| 想做的事 | 直接用（已预装） | 片段 |
|---|---|---|
| 画图 | `matplotlib`(Agg) / `plotly` / `seaborn` | `import matplotlib; matplotlib.use("Agg")` |
| 表格 / Excel | `pandas` / `openpyxl` / `numpy` | `import pandas as pd` |
| 生成 PDF | `reportlab` / `weasyprint` / `xhtml2pdf` | `from reportlab.pdfgen import canvas` |
| 解析网页 / 文本 | `beautifulsoup4` / `markdown` / `requests` | `from bs4 import BeautifulSoup` |
| 截图 / 渲染 | 系统 `/usr/bin/chromium` + `screenshot.mjs` | 见「网络调研类」 |
| 排版报告 | `reportlab` + `weasyprint` | 见「文档生成类」 |

## 分类注入指引

### 1. 文档生成类（docx / xlsx / pptx / pdf）
- **注入**：调用 WorkBuddy 预装技能 `docx` / `xlsx` / `pptx` / `pdf`；纯 Python 场景用 `reportlab`/`weasyprint`（已预装，零安装）。
- **片段**：
  ```python
  from reportlab.lib.pagesizes import A4
  from reportlab.pdfgen import canvas
  # 已预装，直接 import，无需 pip install
  ```
- **交付**：生成后 `open_result_view` 打开，必要时 `mobile_*` 分享。

### 2. 网络调研类（搜索 / 抓站 / 比对）
- **注入**：优先 `browser-automation` / `playwright-cli`（系统 chromium）；结构化信息用 `WebFetch`/`WebSearch`。
- **片段**：截图用系统浏览器——
  ```bash
  node "$DARWIN_DIR/scripts/screenshot.mjs" "$HTML" "$PNG"   # 内部已改用 /usr/bin/chromium
  ```
- **注意**：不要写 macOS 专属的 `open` 或本地 `playwright` 安装命令；让脚本自动探测系统 chromium。

### 3. 数据可视化类（图表 / 仪表盘）
- **注入**：`matplotlib`/`plotly`/`seaborn` 已预装；成果用 `show_widget` 内联展示（SVG 或 HTML），大图存 PNG 后用 `open_result_view`。
- **片段**：
  ```python
  import matplotlib
  matplotlib.use("Agg")          # 无头环境必须
  import matplotlib.pyplot as plt
  fig, ax = plt.subplots(); ax.plot(x, y); fig.savefig("chart.png", dpi=150)
  ```
- **交付**：`show_widget` 直接渲染 chart；或 `open_result_view` 打开 PNG。

### 4. 自动化 / 脚本类（批处理 / 定时）
- **注入**：沙箱 shell + Python/Node；定时可用 WorkBuddy 闹钟/日历 MCP（`create_alarm`/`create_calendar_event`）。
- **注意**：长任务标注 `run_in_background`，不阻塞主流程。

### 5. 记忆 / 知识管理类
- **注入**：`mobile_ima_saveContent` 存知识库、`mobile_tencentDocs_saveContent` 存腾讯文档、`mobile_create_note` 存备忘录。
- **片段**：
  ```text
  把总结交给用户时，同时 mobile_ima_saveContent(content=总结, filename=xxx.md)
  ```

### 6. 交付 / 分享类（任何 skill 的收尾）
- **注入**：产物就绪后——`open_result_view` 打开主交付物；`mobile_share_*` / `mobile_clipboard_write` 推给用户；重要报告 `mobile_ima_saveContent` 存档。
- **不要**：只把产物写进磁盘就结束——WorkBuddy 用户期望「直接看到 / 可分享」。

### 7. 并发 / 子agent 利用类（工作量可拆分时）
- **判定**：skill 的 workload 由**彼此独立的单元**组成——多个待处理项 / 多个信息源 / 多个文件 / 多个子任务——就应改用**并发子 agent** 而非串行 for 循环。这是让优化后的 skill 自己用上多线程的关键。
- **注入**：用 `Agent` 工具，把独立单元一次性**并发派发**给多个子 agent（同消息多个 Agent 调用），各自返回结果，主 agent 聚合；不串行逐个处理。
- **片段**：
  ```python
  # 仅 WorkBuddy：识别独立单元 → 单消息并发派 N 个子 agent → 聚合
  tasks = ["item1", "item2", "item3"]   # 彼此独立、无依赖
  for t in tasks:                        # 同一消息内发起，tool 层并发
      Agent(subagent_type="general-purpose",
            prompt=f"独立处理 {t}，返回结构化结果（≤200字），不要读其他任务")
  # 主 agent 等全部返回后聚合，不串行等待
  ```
- **护栏**：同机总并发子 agent ≤6（见 darwin `performance.md` §1/§5）；单元间有依赖则先拓扑排序再分批；子 agent 返回限长（防内存挤占）；超时/报错单元单独降级，不阻塞整体。
- **不要**：把本可并行的列表项用 `for` 循环一个一个跑——那等于放弃多线程。

## 韧性能力注入（类 8–11，客户端无关，任何目标都查）

四项韧性能力（运行流畅度无损 / 最低中断率 / 打断续跑 / 输出前自检门）**不限 WB**——darwin 优化任何 skill 时，Step 3 都先按 `resilience.md` §一–§四 的 (b) 判定是否缺失，缺哪项注入对应片段（完整片段+护栏见 `resilience.md`，评分标尺见 §五）。

| 类 | 触发判定（skill 有…） | 注入（见 resilience.md） |
|---|---|---|
| 8 流畅度无损 | 可缓存/并发的中间产物，或单步很重（大文件/多源/长推理） | §一(b) 无损缓存 / 无损并发片段 |
| 9 最低中断 | 任何外部依赖（网络/文件IO/第三方/长推理） | §二(b) graceful degradation |
| 10 打断续跑 | 多步/长时/用户可能中途介入（写长文/调研/管线） | §三(b) 可恢复状态机 |
| 11 自检门 | 产出重要不可逆内容（论文/方案/代码/报告） | §四(b) 核心需求自检循环 |

> 类 8–11 与 WB 专属类 1–7 **正交**：WB skill 可同时注入两者；非 WB skill 只注入 8–11（韧性是通用能力）。每轮 Step 3 仍只落一处改动——挑当前最弱的那一项注入。

## 分类决策树（R22）

darwin 判完 `TARGET_CLIENT=workbuddy` 后，按被优化 skill 的**主类别**走对应分支挑特性注入；不确定类别时按「主产出形态」判断：

```
skill 主产出是……
├─ 文档/文件 (docx/xlsx/pptx/pdf) → 文档生成类：reportlab/weasyprint + docx/xlsx/pptx 技能 + open_result_view
├─ 网页/外部信息                → 网络调研类：browser-automation / 系统 chromium + WebFetch/WebSearch
├─ 图表/可视化                  → 数据可视化类：matplotlib(Agg)/plotly + show_widget 内联
├─ 批处理/定时                  → 自动化类：沙箱 shell/Python + run_in_background + 闹钟/日历 MCP
├─ 知识/笔记                    → 记忆类：mobile_ima_saveContent / mobile_tencentDocs_saveContent / mobile_create_note
├─ 多独立单元待处理(多项/多源/多文件) → 并发类：Agent 工具单消息并发派子agent + 聚合（见第7类）
└─ 任何 skill 的收尾            → 交付类：open_result_view + mobile_* + 存档

> **主类判完后，再逐条过这 4 问（正交、可多选、客户端无关，任何目标都查）：**
> - 类8 流畅度无损：skill 有可缓存/并发的中间产物，或单步很重（大文件/多源/长推理）→ 注入见 `resilience.md` §一(b)
> - 类9 最低中断：有外部依赖（网络/文件IO/第三方/长推理）→ `resilience.md` §二(b)
> - 类10 打断续跑：多步/长时/用户可能中途介入 → `resilience.md` §三(b)
> - 类11 自检门：产出重要不可逆内容（论文/方案/代码/报告）→ `resilience.md` §四(b)
```

示例：「周报生成」→ 主产出文档 → 文档生成类 + 交付类；「竞品监控」→ 主产出网页信息 → 网络调研类 + 记忆类（存 IMA）。

## 注入前后对照（示例）

| 原写法（通用） | 注入 WorkBuddy 后 |
|---|---|
| 「生成 PDF 报告」 | 「用 reportlab（已预装）生成 PDF，再用 `open_result_view` 打开，并 `mobile_ima_saveContent` 存档」 |
| 「截图网页」 | 「用系统 `/usr/bin/chromium` + `screenshot.mjs` 截图，不本地装 playwright」 |
| 「展示评分」 | 「用 `show_widget` 内联渲染 8 维评分卡（HTML/SVG）」 |
| 「保存结果」 | 「`mobile_tencentDocs_saveContent` 存腾讯文档 + 剪贴板备用」 |
| 「逐个处理列表项」 | 「仅 WorkBuddy：识别独立单元，用 Agent 工具单消息并发派子agent处理，主agent聚合（同机≤6）」 |

## 交付改写模板（R21）

把被优化 skill 的「交付 / 输出」段落从「落盘」改写为 WorkBuddy 原生呈现。darwin 在 Phase 2 Step 3 套用下面四步（详见 SKILL.md 结果交付段）：

1. **打开主交付物**：`open_result_view(target_file="产物路径")` —— 必做终步，让用户直接在 UI 看到。
2. **内联可视化**：图表 / 评分卡用 `show_widget(widget_code=..., title=...)` 渲染（SVG/HTML），大图才存 PNG。
3. **推送分享**：`mobile_share_image` / `mobile_clipboard_write(text=摘要)` / `mobile_share_text` 把产物推给用户。
4. **持久化**：重要报告 `mobile_ima_saveContent` / `mobile_tencentDocs_saveContent` 存档。

| 原（通用） | 改写后（WorkBuddy） |
|---|---|
| 把报告写到 `report.md` | `open_result_view(target_file="report.md")`（并 `show_widget` 给概览） |
| 生成图片就结束 | `mobile_share_image(path="chart.png")` 推给用户 |
| 存本地备份 | `mobile_ima_saveContent(content=全文, filename="...")` 进知识库 |

## 自检清单（注入后）
- [ ] 是否仍假设了非 WorkBuddy 环境（如本地 playwright、`open` 命令、未知 Python 库）？
- [ ] 是否给了可复制的调用片段（工具名 / 路径 / 导入）？
- [ ] 交付步骤是否用了 `open_result_view` / `show_widget` / `mobile_*` 而非仅落盘？
- [ ] 是否声明「仅在目标客户端为 WorkBuddy 时注入」？
- [ ] 若 workload 可拆独立单元，是否注入了「Agent 工具并发派子agent + 聚合」而非串行 for 循环？
- [ ] 韧性类 8–11：是否缺流畅度无损/最低中断/打断续跑/输出前自检门？缺哪项已按 `resilience.md` (b) 注入（客户端无关，不限 WB）？

## 注入片段库（带 WorkBuddy 生效守卫）

每个片段都带 `目标客户端=WorkBuddy 时生效` 声明，darwin 在 Phase 0.6 判定 `INJECT_WB=1` 后按类别选用。

### 文档生成类
```python
# 仅当目标客户端 = WorkBuddy 时生效（沙箱已预装 reportlab，无需 pip install）
from reportlab.lib.pagesizes import A4
from reportlab.pdfgen import canvas
c = canvas.Canvas("report.pdf", pagesize=A4)
c.drawString(80, 760, "标题"); c.save()
# 交付：open_result_view(target_file="report.pdf")
```

### 网络调研类
```bash
# 仅 WorkBuddy：用系统 Chromium 无头截图，零依赖
node "$DARWIN_DIR/scripts/screenshot.mjs" page.html shot.png
# 或用 browser-automation / playwright-cli 技能；不要写 macOS `open`
```

### 数据可视化类
```python
import matplotlib
matplotlib.use("Agg")          # 无头必须
import matplotlib.pyplot as plt
plt.plot(x, y); plt.savefig("chart.png", dpi=150)
# 交付：show_widget(widget_code=...) 内联，或 open_result_view("chart.png")
```

### 交付 / 分享类（任何 skill 收尾）
```text
# 仅 WorkBuddy
open_result_view(target_file="产物路径")
mobile_share_image(path="产物.png")          # 或 mobile_clipboard_write(text=摘要)
mobile_ima_saveContent(content=全文, filename="xxx.md")   # 持久化
```

### 记忆 / 知识类
```text
# 仅 WorkBuddy
mobile_ima_saveContent(content=总结, filename="memo.md")        # IMA 知识库
mobile_tencentDocs_saveContent(content=总结, filename="doc")    # 腾讯文档
```

### 并发 / 子agent 利用类（workload 可拆独立单元时）
```python
# 仅 WorkBuddy：识别独立单元 → 单消息并发派 N 个子 agent → 聚合（同机总 ≤6）
tasks = ["src_A", "src_B", "src_C"]          # 彼此独立、无依赖
for t in tasks:
    Agent(subagent_type="general-purpose",
          prompt=f"独立处理 {t}，返回≤200字结构化结果，不要读其他任务")
# 主 agent 等全部返回后聚合；单个超时/报错单独降级，不阻塞整体
```

## darwin 自动调用约定
- darwin 在 **Phase 0.6** 判定 `TARGET_CLIENT`；若为 `workbuddy` 则 `INJECT_WB=1`。
- **Phase 2 Step 3** 改稿时，darwin 读本文，按被优化 skill 的类别挑上面片段，改写其「输出/交付/依赖」段落，并加「仅 WorkBuddy 生效」声明（**类 8–11 除外：客户端无关，不加守卫**，见 `resilience.md`）。
- 评委（judge）在 WB 目标时也会拿到本文作为上下文，以便对维度 9 打出有依据的评分。
- 本文是**资源文件**，不计入 SKILL.md 体积上限；darwin 自身优化时不会因它触顶。
