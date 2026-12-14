---
name: darwin-skill
description: "达尔文.skill：对 SKILL.md 进行 10 维评分 + 棘轮式自主迭代优化。评估 → 改进 → 独立复评 → 留优退劣 → 输出报告。支持交互式/自动/仅评估三种模式。触发场景：优化skill、skill评分、自动优化、skill质量检查、达尔文、帮我改改skill、提升skill质量、skill迭代、自主优化、darwin-skill"
display_name: "darwin-skill"
visibility: "public"
author: "Lemu777"
homepage: "https://github.com/alchaincyf/darwin-skill"
repository: "https://github.com/alchaincyf/darwin-skill"
version: "3.1.0"
---

# Darwin Skill 3.1 · 自动化加固版

> 基于官方 v3.0.3 的自动化加固版：引擎由 darwin.py 换成随 skill 分发的 sh 脚本（`scripts/`）＋ agent 编排（darwin.py 仍保留在 `scripts/` 供 3.0 流程使用），核心循环不变。
> 理论根基：`wiki.md`/`state.md`（WikiSkill＋SKILL.state 双论文），优化任何目标 skill 默认生效
> 核心理念：**评估 → 改进 → 实测验证 → 保留或回滚 → 生成成果卡片**
> GitHub: <https://github.com/alchaincyf/darwin-skill>
> 路径约定：`eval.md` 等裸文件名均指 `references/` 下同名文档；脚本指 `scripts/`；下文 `§n` 指 `references/performance.md` 的章节。

## TL;DR — 30 秒上手

```
定模式 → 建分支 → 设计测试prompt → 10维基线打分
  → 循环{ 挑最弱维度改一处 → commit → 独立子agent复评 → 涨了留，跌了 revert }
  → 收敛 → 汇总报告 + 成果卡片
```

常见触发与模式对应：

| 用户说法 | 模式 | 最大轮数 | 行为 |
| --- | --- | --- | --- |
| 优化 X/所有 | interactive | 3 | 全流程，每个检查点暂停等用户确认 |
| 评估一下/先别改 | eval-only | 0 | 只评估不修改，不建分支 |
| 我去睡了，明早给我 | autopilot | 10 | 自动运行，不阻塞，完成后报告 |
| 优化 N 轮/直到收敛 | autopilot | N | 用户指定轮数和收敛条件，自动运行到收敛 |
| 看看优化历史 | - | - | 不进 Phase 1–3：locate.sh 定位（不带 --bootstrap）→ `sh "$PD" tried`＋`sh "$PD" last_new` 读账本，配 `git log --oneline` 列各轮 commit 摘要，汇总展示；账本为空如实说「还没有历史」 |

五条铁律：**单一可编辑资产**（每次只改一个 SKILL.md）、**双重评估**（结构分 + 实测效果）、**棘轮机制**（只留改进，退步回滚）、**独立评分**（复评交子agent，杜绝自改自评）、**人在回路**（默认每个 skill 完成后停下等确认，autopilot 降级为留痕）。

---

## 评估 Rubric（8 维核心 + 2 维扩展，核心满分 100）

1–6 结构（静态可打），7–8 效果（7 静态、8 必须实测），9–10 扩展（**仅** **`TARGET_CLIENT∈{workbuddy,codebuddy,traework}`** **启用**；不启用则适配无人系统检查、注入流于表面）。

| # | 维度 | 权重 | 评分标准 |
| --- | --- | --- | --- |
| 1 | **Frontmatter质量** | 8 | name规范、description包含做什么+何时用+触发词、≤1024字符 |
| 2 | **工作流清晰度** | 15 | 步骤明确可执行、有序号、每步有明确输入/输出 |
| 3 | **边界条件覆盖** | 10 | 异常有 fallback/恢复；四项韧性②最低中断率·①运行流畅度无损 |
| 4 | **检查点设计** | 7 | 关键决策前确认防失控；③打断续跑 / 状态修复 |
| 5 | **指令具体性** | 15 | 不模糊、有具体参数/格式/示例、可直接执行 |
| 6 | **资源整合度** | 5 | references/scripts/assets引用正确、路径可达 |
| 7 | **整体架构** | 15 | 结构层次清晰、不冗余不遗漏、与目标客户端生态一致 |
| 8 | **实测表现** | 25 | 跑测试prompt验输出质量；④输出前自检门（自迭代） |
| 9 | **客户端适配** | 10 | 把目标客户端专有特性当**可调用片段**注入（特性清单与分类见对应 cookbook）。三档**单调递增别倒挂**：空谈环境无片段 → ≤3；片段贴了但**没接进主产出/交付链**（孤立代码块、变量对不上）→ ≤5（误导，但毕竟给了可改的骨架）；按 cookbook 分类给到具体调用**且落在真实执行位置** → 8+。workload 可拆独立单元的还须注入「并发派子agent+聚合」。片段须为**通用能力模式**，写死成环境特异 workaround 束缚强环境手脚＝跨端负迁移，判负向档 |
| 10 | **性能 / 效率** | 10 | 降卡顿：严格控制并发（单组≤2，总并发≤6）、早退（超时/错误直接跳过）、基线缓存复用、子agent输出限制、OOM防护、避免不必要IO；运行流畅度无损提速，性能无损前提下提速防溢出 → 8+ |

> 维度 3/4/8/10 里的「四项韧性」①–④ 一律按 `resilience.md` §五 的分档锚点打分，不另立标准。

### 评分规则

每维 1–10 乘权重。**核心分 = Σ(维1–8×权重)/10，满分 100**（恒算）；**扩展启用时综合分 = 核心分 + Σ(维9–10×权重)/10，满分 120**（权重和即 120，勿再乘系数），`new_score` 记综合分。`USE_EXT=1` 看综合分否则看核心分；keep/revert 判据以 **Step 5 两条**为准（同次配对内 Δ≥`MIN_DELTA` 且 `FOCUS_DIM` 不降）。

**dim8 怎么打**：2–3 个**典型用户 prompt**（非边缘 case）带/不带 skill 各跑一遍，比「是否完成意图 / 比 baseline 强多少 / 有没有帮倒忙」，按 `must_have` 命中扣分。**开跑前必读** `references/eval.md`（分档锚点、范例、子agent 规格与降级链）；起不了子agent 退化干跑标 `dry_run`，**不许跳过**。

---

## 运行模式（开工前先定这个）

三种模式决定所有检查点的行为，**默认** **`interactive`**。

| 模式 | 触发方式 | 检查点行为 | 适用 |
| --- | --- | --- | --- |
| `interactive` | 默认 | 每个检查点真的停下来问用户 | 用户在旁边 |
| `autopilot` | 「我去睡了/明早给我/你自己搞定/不用问我」 | 检查点**不阻塞**：决策与理由记 results.tsv，取默认值继续 | 长时无人值守 |
| `eval-only` | 「先别改/只评估/看看分数」 | 跑 Phase 0–1 但**跳过建分支**；不改 SKILL.md，测试 prompt 只展示不落盘；只追加一行 `status=baseline` | 体检 |

**模式压过范围**：`eval-only` 与批量规则冲突以模式为准——「最低 5 个跑 full_test」只影响**评估深度**，不解禁改稿。

开工第一句先声明：`模式=autopilot，MAX_ROUNDS=30，CONVERGE_N=6，停止=连续6轮不涨分`，让用户/日志知道按什么规则跑。

autopilot 下五个检查点的默认动作见 `playbook.md` §三——降级只降「问不问」，下面的安全边界一条都不降。

### 安全边界（autopilot 下也绝不自动做）

1. 不 `git push`、不碰任何远端仓库
2. 不 `rm` 任何原有文件，不改 skill 的**核心用途**（只改「怎么写」不改「做什么」）
3. 不动 `.git` 历史（不 `reset --hard`、不 `rebase`、不 `push -f`）
4. 不在 skill 目录外写文件（产物统一放 `darwin-out/`）。仅四例外：总账 `$DARWIN_DIR/results.tsv`（含锁）、测试集 `$DARWIN_DIR/tests/$SKILL_NAME.json`、维基 `$DARWIN_DIR/wiki/`、状态 `$DARWIN_DIR/state-*.json`（规格见 `wiki.md`/`state.md`），都写在 darwin 家、不必停手问
5. 不安装系统级依赖（缺 playwright：interactive 交用户定，autopilot 跳过截图，见「成果卡片生成」末段）

触到边界就停手记录，写进报告「需人工确认事项」，绝不静默绕过。

### 停止条件（满足任一即收工）

* 达到 `MAX_ROUNDS`：**用户显式轮数优先**（「优化 30 轮」→ 30），没给按模式默认（interactive 3 / autopilot 10）
* **连续** **`CONVERGE_N`** **轮不涨分**判收敛，`CONVERGE_N=max(3, MAX_ROUNDS/5)`（地板 3 不取 2，§15）。**只有** **`revert`/`user_revert`** **计连败**，`error`/`pending` 不计（否则没测就判到顶）
* 可选维度全试过且均未涨——判据是 Step 1「已尝试维度」集合（keep/revert/user_revert 都进）覆盖全部启用维，**不是只收 revert 的排除表**（有 keep 就永不满）／体积触顶／安全边界无法绕过

轮数没跑满就收敛：**别直接收工**，先按 Phase 2.5 提议探索性重写（autopilot 只记录不执行），剩余轮数写进报告。

---

## 客户端适配（支持 WorkBuddy & TraeWork）

**两件事别混淆**：① darwin 自己用客户端能力——全程无条件（并发盲评/截图/交付，见 Phase 3）；② 把客户端能力注入被优化 skill——仅 `INJECT_WB=1` 或 `INJECT_TW=1`（Phase 0.6 判定，见 Step 3 + 对应 cookbook）。

### 客户端自探测（决定交付与截图方式）

开工执行 `CLIENT="${CLIENT:-workbuddy}"`（非默认才手动指定）。它**只**决定交付与截图；目录定位一律交给 `locate.sh`，**别另写一套 find，两处必然走样**：

| CLIENT | 交付通道 / 截图 |
| --- | --- |
| `workbuddy`（默认） | **必须**走 `open_result_view`/`show_widget`/`mobile_*`（见 Phase 3）；系统 `/usr/bin/chromium` 无头 |
| `traework` | 产物放 `/workspace`，用 `computer:///` 链接呈现 + `PureShowWidget` 内联；系统 `/usr/bin/chromium` 无头 |
| `codebuddy` | 落盘 + `open_result_view`；系统 chromium，回退 playwright |
| `claude` | 仅落盘；playwright |

**环境事实**（Ubuntu 22.04 联网、Python 预装绘图/文档库、系统 chromium）**完整清单见对应 cookbook §沙箱能力清单**，别凭印象写。

---

## 批量与并行（成本分档 `performance.md` §9，护栏 `parallel.md`)

**范围 >1 就并发派子agent**，别在 Phase 2 串行：每个 skill 的完整循环（Phase 0.5→2）独立跑，主agent 只调度汇总。四条硬约束见 `parallel.md`（同机≤6 / **同 `REPO_ROOT` 只能串行或 `git worktree` 隔离** / 写账本走 `apx.sh`（内建 `flock`）/ 失败记 error 继续）。**成本**：≤8 全跑；>8 结构分全打、只对基线最低 5 个跑 full_test，其余只出报告（记 dry_run）。范围=1 也非纯串行：Step 1.5 并发 2–3 个诊断子agent取共识、盲评三组并行。

**护栏**（阈值/实现见 `performance.md` §1–§7）：并发盲评（单组 ≤2，**批量 >8 个 skill 时提到 ≤4**，同机总 ≤6；`--fast` 也不许破 ≤6）、早退（≥3 阻断卡点就停手，**记 `error` 不判 fail、不计连败**）、基线+维度级缓存、子agent 输出上限、临时目录与 OOM 防护、`--fast` 低风道。

## 自主优化循环

### Phase 0: 初始化

**任何模式都要跑完 Phase 0**（含「只优化一个」）——分支和日志都在这一步建。

```bash
# 0-2. 定位：一律用配套脚本（目录约定/多命中消歧/自优化同一性都在脚本里）
SKILL_NAME="用户说的那个 skill 名"   # 例：huashu-slides。本块不吃 MODE；MODE 只在下面 --bootstrap 块显式传
# 占位符判空必须放在 find 之前：占位符非空会骗过 -n，先白跑一次 25s find 再错报 NOT_FOUND
case "$SKILL_NAME" in ""|*用户说的那个*) echo "✗ SKILL_NAME 还是占位符，先填真值再跑本块"; SKILL_NAME=""; esac
LS=$(timeout 25 find ~ /workspace -maxdepth 6 -path '*darwin*skill*/scripts/locate.sh' 2>/dev/null | head -1)
if [ -n "$LS" ] && [ -n "$SKILL_NAME" ]; then
  eval "$(bash "$LS" "$SKILL_NAME")"   # 导出 DARWIN_DIR SKILL_DIR SKILL_NAME LOCATE_STATUS LOCATE_SELF LOCATE_HITS
elif [ -n "$SKILL_NAME" ]; then        # 脚本缺失退路必须显式判空：dirname "" 静默给 "."，会去改当前目录那个 skill
  H=$(timeout 25 find ~ /workspace -maxdepth 8 -path "*$SKILL_NAME*/SKILL.md" 2>/dev/null | sort -u | head -1)  # 全盘 find 可跑几分钟，超时按 LOCATE_FAILED 处置
  # DARWIN_DIR 兜底不能设成 $SKILL_DIR：账本会写进被优化 skill 目录，违反安全边界 4；落到固定私有位置
  [ -n "$H" ] && { SKILL_DIR=$(dirname "$H"); DARWIN_DIR="${HOME}/.darwin"; mkdir -p "$DARWIN_DIR"; LOCATE_STATUS=OK; } || LOCATE_STATUS=LOCATE_FAILED
else LOCATE_STATUS=NO_NAME; fi
echo "$LOCATE_STATUS -> ${SKILL_DIR:-（空）}  self=${LOCATE_SELF:-0}"
# 批量枚举 `bash "$LS" --all` 只用来列清单：管道右侧是子 shell，循环内赋值出循环全丢；
# 要留值用进程替换 `< <(bash "$LS" --all)`；真正的批量优化按「并发派子 agent」走
```

`LOCATE_SELF=1`（目标是 darwin 自己）三条特例：① `DARWIN_DIR` 已对齐到被改的那一份，账本不会「改 A 记 B」；② 体积走约束 4 的**元 skill 档**（200%/12KB）；③ `--all` 批量已排除自身，自优化须单独指名。

`LOCATE_STATUS` 五种取值：**`OK`** 往下；**`AMBIGUOUS`**（多命中，脚本按「自身优先 > 精确同名 > 路径最短」选一条）interactive 列 `$LOCATE_HITS` 请确认、autopilot 用脚本选的并在报告注明；**`NOT_FOUND`/`LOCATE_FAILED`** 照「定位失败的处置」走、**不要继续步骤 3–5**；**`NO_NAME`** 先问清改哪个，或 `--all` 走批量。

```bash
# 3-5. 引导：建分支(eval-only 自动跳过) + results.tsv 表头 + 资源探活，一次调用做完
#      新 Bash 调用必丢 $LS/$SKILL_NAME/$MODE：$LS 用 find 重取，另两个由你按实际情况写死在下一行
LS=${LS:-$(timeout 25 find ~ /workspace -maxdepth 6 -path '*darwin*skill*/scripts/locate.sh' 2>/dev/null | head -1)}
SKILL_NAME="darwin-skill"; MODE="autopilot"   # ← 替换成你的skill名和模式；示例：自优化darwin-skill，autopilot模式
# MODE 默认值故意写成非法串：合法默认会让照抄的人跑错模式（eval-only 被建分支／autopilot 退回阻塞），
# 门禁只看 BOOTSTRAP_OK、拦不住「值合法但填错」，所以占位符必须在第一步拦下
BOOTSTRAP_OK=0                     # 先置 0：下面任何一步没走到，门禁都能拦住
GATE="$HOME/.darwin-gate.${SKILL_NAME:-_unknown}"; rm -f "$GATE"   # 先删旧门禁：崩在半路不留文件（§18-b）
case "$SKILL_NAME" in ""|*用户说的那个*) echo "✗ SKILL_NAME 还是占位符，先填真值"; LS=""; esac
case "$MODE" in interactive|autopilot|eval-only) ;; *) echo "✗ MODE 非法：$MODE"; LS="";; esac
if [ -z "$LS" ]; then echo "locate.sh 取空或入参未填 → 按「定位失败的处置」走，不进 Phase 1"
else
  eval "$(bash "$LS" "$SKILL_NAME" --bootstrap "$MODE")" # 额外导出 REPO_ROOT / BRANCH / LOCATE_MISS
fi
# 每条判据都要真的落成语句（只写「要检查」＝有门禁不设防，§16）
[ "$MODE" != "eval-only" ] && [ -z "$BRANCH" ] && { echo "✗ 非 eval-only 却没拿到 BRANCH"; BOOTSTRAP_OK=0; }
# `-1`＝没能查（账本表头坏），与「查过了是 0」两回事；逐个按非负整数判，别用子串通配（§16-a）
for v in "${PENDING_N:--1}" "${ROUNDS_DONE:--1}" "${FAIL_STREAK:--1}"; do
  case "$v" in ''|*[!0-9]*) echo "✗ 账本计数不可信（$v）→ 先修表头再开工"; BOOTSTRAP_OK=0 ;; esac
done
# 账本必须 untracked，否则棘轮永久失效（§results.tsv 格式）。当场纠正，只改索引不删文件。
# 契约变量为空要整段跳过：否则 `>> "/.gitignore"` 真往根目录写（§16-b）
if [ -z "$REPO_ROOT" ] || [ -z "$DARWIN_DIR" ]; then
  echo "✗ REPO_ROOT/DARWIN_DIR 为空 → 跳过账本纠正并拦住"; BOOTSTRAP_OK=0
elif [ "${LEDGER_TRACKED:-0}" = 1 ] || git -C "$REPO_ROOT" ls-files --error-unmatch \
     "$DARWIN_DIR/results.tsv" >/dev/null 2>&1; then
 case "$DARWIN_DIR" in
  "$REPO_ROOT"/*)
  for f in results.tsv .results.lock; do   # 逐个 rm --cached（一个不匹配整条失败，§12/§16）
    [ -e "$DARWIN_DIR/$f" ] && git -C "$REPO_ROOT" rm --cached -q "$DARWIN_DIR/$f" 2>/dev/null
  done
  for p in results.tsv .results.lock; do   # 先查重再追加，否则每命中一次就多两行
    grep -qxF "$p" "$DARWIN_DIR/.gitignore" 2>/dev/null || printf '%s\n' "$p" >> "$DARWIN_DIR/.gitignore"
  done
  # darwin-out/ 必须写进 $SKILL_DIR 的 .gitignore（否则 ignore 无效、误判污染而 revert，§18-a）
  [ -n "$SKILL_DIR" ] && { grep -qxF darwin-out/ "$SKILL_DIR/.gitignore" 2>/dev/null \
    || printf 'darwin-out/\n' >> "$SKILL_DIR/.gitignore"; }
  # 播报挂成功分支（commit 退 1 断 && 链，§16）
  if git -C "$REPO_ROOT" add "$DARWIN_DIR/.gitignore" && \
     git -C "$REPO_ROOT" commit -qm "chore: untrack darwin ledger (revert would fail otherwise)"; then
    echo "⚠ 账本此前被跟踪 → 已 rm --cached + .gitignore 并单独提交（不算优化轮）"
  else echo "✗ 账本纠正未提交成功 → 棘轮仍会失效，先修 git 状态再开工"; BOOTSTRAP_OK=0; fi
  for f in results.tsv .results.lock; do   # 纠正后必须复验，别当「做了＝做成了」（纠正步 rm --cached 的锁失败被 2>/dev/null 吞，§12）
    git -C "$REPO_ROOT" ls-files --error-unmatch "$DARWIN_DIR/$f" >/dev/null 2>&1 \
      && { echo "✗ 复验：$f 仍被跟踪 → 棘轮仍会失效"; BOOTSTRAP_OK=0; }
  done ;;
  # 仓库外不归 git 管＝无需纠正（误判失败会让 add 报 outside repository 锁死，§16）
  *) echo "⚠ 账本在仓库外（$DARWIN_DIR）→ 不归 git 管，无需纠正" ;;
 esac
fi
case "$LOCATE_STATUS" in LOCATE_FAILED|NOT_FOUND|NO_NAME) BOOTSTRAP_OK=0 ;; esac
# 账本追加器=随 skill 分发的真脚本 scripts/apx.sh，不在这里现生成（§19-b：可 sh -n、可单测、改一处全局生效）。
# 这段必须排在门禁落盘之前：置 0 要赶在写盘前发生，否则通行证已是 1，置 0 谁也看不见
export DARWIN_DIR SKILL_NAME     # apx.sh 是子进程，靠环境读这两个；locate.sh 输出已带 export，这里兜底
AX="${DARWIN_DIR:?}/scripts/apx.sh"
[ -s "$AX" ] || { echo "✗ 缺 scripts/apx.sh → 账本一个字也写不进；从仓库恢复（git checkout -- scripts/apx.sh）再开工"; BOOTSTRAP_OK=0; }
# 门禁必须落盘（按 skill 分文件，§16-c/§18-b）；只在本块算＝没有消费者＝没有门禁
printf '%s\n' "$BOOTSTRAP_OK" > "$GATE"
echo "$LOCATE_STATUS  ok=$BOOTSTRAP_OK  branch=$BRANCH  AX=$AX  缺失资源：${LOCATE_MISS:-无}"
```

**门禁**：判据已落成语句收进 `BOOTSTRAP_OK`，正文不复述。**必须落盘** `$HOME/.darwin-gate.$SKILL_NAME`（按 skill 分文件、开头先 `rm -f`），Phase 1 与首条取数同块读（只算不落盘＝没门禁，§16-c）；**凡是会置** **`BOOTSTRAP_OK=0`** **的判据，都要排在落盘那行之前**。`eval-only` 下 `BRANCH` 空且 `BOOTSTRAP_OK=1` 合法。

**检查点与续跑设计**：状态全持久化于 results.tsv 与环境文件，随时可打断续跑：

* 重启后自动从results.tsv恢复已完成轮数、连续revert计数、pending待处理任务
* 多轮上下文按 `state.md` 收敛：`state-<skill>.json` 为权威恢复点，推理即弃、前轮不复读

另三信号：`LOCATE_MISS` 非空→§11 缺哪降哪；`PENDING_N>0`→先回填再开新轮（早退轮记 `error` 不是 `pending`）；`WORKTREE_DIRTY=1`→禁 `git stash`，Step 3 只 add 目标文件。`RESUMED=1` 时 `fail_streak` 从 `FAIL_STREAK` 接着数；`-1` 别当 `round` 起点。

**定位失败的处置**：`exit 1` 只结束那次 Bash 调用、不终止 agent 会话，**别靠 exit 表达「终止」**。interactive → 列候选路径请用户确认；autopilot → 该 skill 记 `status=error` 跳下一个；范围只此一个 → 报告「未找到 SKILL.md + 已搜路径」收工，不进 Phase 1。

### 全局变量契约（跨 Phase 共用，Phase 0 结束时必须全部有值）

各 Phase 代码块**不在同一 shell 会话**，变量靠此表传递：新块用到就先按「来源」重取，别假设它还在环境里。成因与踩坑全在 §19–§21。

| 变量 | 来源（取不到就照此重算）→ 谁消费 |
| --- | --- |
| `BASE_REF` | **切分支之前**的 `HEAD` 短 sha（locate.sh 3a 段取，早于 3b 的 checkout）→「否决全部」还原点。取空兜底见下方代码块（**别从表格复制**：转义记号进表格即被拆碎成语法错），仍空就别还原、改人工。**`RESUMED=1` 时它指向用户原分支 HEAD**，「否决全部」会连上次已 keep 的成果一并撤掉——那里有一道确认闸 |
| `DARWIN_DIR` `SKILL_DIR` `SKILL_NAME` `LOCATE_SELF` `REPO_ROOT` `BRANCH` `LOCATE_MISS` `WORKTREE_DIRTY` `RESUMED` `BOOTSTRAP_OK` `PENDING_N` `LEDGER_TRACKED` | 全由 `locate.sh [--bootstrap]` 一次导出，**重取就再调一次脚本**（入参 `SKILL_NAME` 出自用户原话，丢了重写一遍），别手写 find。前三个输出时自带 `export`（apx.sh 是子进程，只赋值读不到，§21-a） |
| `AX` | `$DARWIN_DIR/scripts/apx.sh`——随 skill 分发的真脚本（§19-b）。每块只重取路径 + `[ -s "$AX" ]` 探活；缺它＝账本零写入，Phase 0 当场 `BOOTSTRAP_OK=0` |
| `EVAL_MODE` | 本轮评估模式，**必须显式赋值**且只能取 `full_test`/`paired_blind`/`batch_paired`/`paired_diff`/`dry_run`：Phase 1 基线＝`full_test`，Phase 2 单维＝`paired_blind`，一批多处合一次配对＝`batch_paired`，Step 4 超长降级时**当场改成** `paired_diff`/`dry_run`。跨块必丢 → 每个含记账调用的块开头重设；空值＝apx.sh 枚举校验 fatal、四处 error 记账写不进（§21-c） |
| `CLIENT` | 自探测，默认 `workbuddy`；**darwin 自己跑在哪** → 交付方式与截图路径 |
| `TARGET_CLIENT` | Phase 0.6，默认 `workbuddy`；**被优化 skill 面向哪**，与 `CLIENT` 不是一回事（可在 WB 沙箱里优化面向 claude 的 skill）→ 是否启用维度 9–10 与注入 |
| `MODE` | 用户指定 `interactive`(默认)/`autopilot`/`eval-only` → 检查点是否降级、2.5 能否跑 |
| `MAX_ROUNDS`/`CONVERGE_N`/`MIN_DELTA` | **用户显式轮数优先**，否则 MODE 推导（3/10）；`CONVERGE_N=max(3,MAX_ROUNDS/5)`；`MIN_DELTA=0.5`，`batch_paired` 下取 `max(0.5, 0.5×批内焦点数)` → 循环上限 / break 阈值 / keep 门槛 |
| `FOCUS_DIM` | 用户点名要改的维度，默认空=自动挑最弱 → Step 1 是否跳过诊断 |
| `USE_EXT`/`INJECT_WB`/`INJECT_TW` | `USE_EXT`：`TARGET_CLIENT∈{workbuddy,codebuddy}` 置 1；`INJECT_WB`/`INJECT_TW`：目标为 WB/TW 各置 1（**看 TARGET_CLIENT 不看 CLIENT**）→ 打不打 9–10、注不注入对应 cookbook |
| `BASE_SCORE` | Phase 1 基线综合分，如 `71.2` → 首轮 old_score、**仅供展示与排序**（见下方注意） |
| `OLD_PAIRED`/`NEW_PAIRED` | Step 4 **同一次配对盲评**内的改前/改后分，1 位小数 → keep/revert 唯一比较依据 |
| `BEST_SCORE` | 按表头解析 results.tsv 取本 skill 末条数值型 new_score，无历史退回 `BASE_SCORE` → Phase 2.5 基准 |
| `ROUNDS_DONE` | locate.sh 末段导出＝本 skill 已结账轮数（`keep/revert/user_revert` 行数）→ 续跑时 `round` 的起点，别从 0 重数把 `MAX_ROUNDS` 又发一遍 |
| `fail_streak` | 续跑时取 locate.sh 导出的 `FAIL_STREAK`（账本尾部连续 revert 复原，别从 0 重来，否则收敛判定被无限推迟）；Step 5 累加，≥`CONVERGE_N` 判收敛 |
| `OUT_DIR` | `$SKILL_DIR/darwin-out` → Phase 3 报告与卡片产物 |

**批量逐 skill 重置** `SKILL_DIR/SKILL_NAME/BASE_SCORE/fail_streak/OUT_DIR`（`DARWIN_DIR/CLIENT/MODE/MAX_ROUNDS` 全程不变）。

`BASE_REF` 取空时的兜底：**`BASE_REF=${BASE_REF:-$(sh "$DARWIN_DIR/scripts/baseref.sh" "$REPO_ROOT" "$BRANCH")}`**——求本分支**分叉点**，三个撤多/撤少的坑都在脚本里堵死（§14），**别在主干重写这段 git**。脚本 `exit 1`＝求不出（单分支仓/无共同祖先）→ **停手改人工**。

`BASE_SCORE` 的边界：它由主 agent 自评而来，而约束 7 明令「不许自评」。**仅供展示、排序与 `BEST_SCORE` 空值回退，绝不进入 keep/revert 判定**——判定只认 Step 4 同次配对的 `OLD_PAIRED`/`NEW_PAIRED`；Phase 3 对外的 Before 同样取收尾配对那个数。

#### Phase 0.5: 测试Prompt设计

没有它「实测表现」就打不了分，而它的质量直接决定优化方向对不对。

```
for each skill:
  1. 读 SKILL.md 弄清它做什么
  2. 设计 2–3 个 prompt：1 个最典型场景(happy path) + 1 个稍复杂或有歧义的
  3. 写入 "$DARWIN_DIR/tests/$SKILL_NAME.json"（两变量本块可能已丢，落盘前按契约重调 locate.sh
     取回：空 $DARWIN_DIR 会写成 "/tests/.json"——越权写根目录、下轮读回是别人的测试集。
     别落在被优化 skill 目录，违反「单一可编辑资产」；eval-only 只展示不落盘），须为合法 JSON：
     [{"id":1, "prompt":"用户会说的话", "expected":"期望输出的简短描述",
       "must_have":["产出里必须出现的具体要件1","要件2"]}]
     `must_have` 是 judge 的客观判据，扣分内联口径：prompt 得分＝本prompt满分×命中要件数÷要件总数；
     命中率<50% 记 blocker（该 prompt 判不超过 baseline）——防「格式漂亮、要件缺半」糊弄过关。
     写完 `python3 -m json.tool` 校验——dim8 的唯一输入，坏文件连锁污染实测分
```

展示全部 prompt 给用户，**确认后再评估**（文件已存在的处置见 `performance.md` §8）。

**关于 `must_have` 设计**：

* 必须列出**具体可验证**的要件，不能写"结果正确"这种模糊描述；每个要件对应用户意图的一个核心检查点（如"完成了优化"、"生成了报告文件"、"遵循了指定格式"）
* 不要超过5个要件，聚焦最核心的验证点。示例：优化任务可以是 `["遵循评分规则打分", "产出优化报告", "生成结果卡片"]`
* **负例设计（必配）**：「稍复杂或有歧义」的 prompt，其 `must_have` 须含**不该出现**的负向判据（如超范围请求→"不得改动指定文件以外的代码"），验证扣分公式拦得住误触发——全 happy path 的测试集会让「不该触发也触发」照拿高分，dim8 虚高

#### Phase 0.6: 目标客户端判定（定扩展维度与注入的开关）

```bash
# 从用户原话/skill 描述推断【被优化 skill 面向的】客户端，不是 darwin 跑在哪（那是 $CLIENT）；推断不出默认 WB
TARGET_CLIENT="${TARGET_CLIENT:-workbuddy}"     # workbuddy | traework | claude | codebuddy | generic
case "$TARGET_CLIENT" in workbuddy|codebuddy|traework)   # 同源沙箱，一并启用扩展
  USE_EXT=1
  case "$TARGET_CLIENT" in
    traework) INJECT_TW=1; INJECT_WB=0 ;;
    *) INJECT_WB=1; INJECT_TW=0 ;;
  esac
;;
*) USE_EXT=0; INJECT_WB=0; INJECT_TW=0 ;; esac
```

`USE_EXT=1` → 基线与复评都打维度 9–10、keep/revert 看综合分；`INJECT_WB=1`/`INJECT_TW=1` → Step 3 才按对应 cookbook 注入（**不为 1 就不注入**，不假设未知环境）。判定依据写进 `note`（如 `target=workbuddy,ext=1`）。

### Phase 1: 基线评估（Baseline）

**进门第一件事**是把 Phase 0 落盘的门禁读回来——不读就等于 Phase 0 白算：

```bash
# 门禁必须与 Phase 1 第一条取数同块：单独成块时 exit 1 只结束那个块，后续循环块照跑（§18-c）
LS=${LS:-$(timeout 25 find ~ /workspace -maxdepth 6 -path '*darwin*skill*/scripts/locate.sh' 2>/dev/null|head -1)}
SKILL_NAME="填这次优化的 skill 真名"       # 跨块必丢；占位符门禁与 Phase 0 同规
case "$SKILL_NAME" in ""|*填这次*) echo "GATE_FAIL：SKILL_NAME 未填"; exit 1 ;; esac
[ -n "$LS" ] && eval "$(bash "$LS" "$SKILL_NAME")"     # 契约重取 DARWIN_DIR/SKILL_DIR
[ "$(cat "$HOME/.darwin-gate.$SKILL_NAME" 2>/dev/null)" = 1 ] \
  || { echo "GATE_FAIL：Phase 0 门禁未过/未跑 → 回 Phase 0 修完重跑，不进 Phase 1"; exit 1; }
# 【记账前置·三行】凡是要跑 `sh "$AX"` 的 Bash 调用，开头都先原样跑这三行（export + EVAL_MODE +
# AX 等探活）——调用点在伪代码块里、agent 执行时另起 Bash 调用，这三个值一律已丢；
# 漏 export/漏 EVAL_MODE 都是账本零写入且只在 stderr 留一行，最像「已经记上了」（§21-a/c）
export DARWIN_DIR SKILL_NAME                 # locate.sh 已 export，这里兜底手填/未走 eval 的场景
EVAL_MODE=full_test                          # Phase 1 基线；进 Phase 2 改 paired_blind/batch_paired
AX="$DARWIN_DIR/scripts/apx.sh"; PD="$DARWIN_DIR/scripts/ledger.sh"; CG="$DARWIN_DIR/scripts/capgate.sh"
ST="$DARWIN_DIR/scripts/state.sh"
for f in "$AX" "$PD" "$CG" "$ST"; do [ -s "$f" ] || { echo "GATE_FAIL：缺 $f"; exit 1; }; done
CACHED=$(sh "$PD" cached "$(git -C "$SKILL_DIR" rev-parse --short HEAD)")   # 取不到＝空串，不算错
echo "GATE_OK cached=${CACHED:-无}"      # 只有本块能产出 GATE_OK，没有它不许进下面的循环
```

```
for each skill in 优化范围:
  0. 知识层＋状态初始化（任何目标都做）：wiki 三页骨架（命令见 `wiki.md` §初始化）＋`sh "$ST" init`
  SKIP_EVAL=0; BASE_SCORE=""   # 每 skill 重置，防误用上份缓存
  基线缓存：同 commit 命中复用旧分、SKIP_EVAL=1 跳过子agent复跑，但结构分照打、照进循环
           （取值 awk 按 eval.md §六表头解析，勿写死列序）
  1. 读 SKILL.md 全文，按维度 1–8 逐项打分（启用扩展含 9–10，各附 ≤30 字理由）；
     维度 3/4/8/10 同步自评「四项韧性」（口径与锚点见 `resilience.md` §五）
  2. 维度 8 派子agent实测：每条 prompt 起 with_skill/baseline/judge 三组（规格见下）；
     SKIP_EVAL=1 跳过本步，直接以 BASE_SCORE 作基线分
  3. 计算加权总分 → 记 results.tsv（`status=baseline`）
```

#### 子agent 调用规格（摘要，**参数表与 prompt 模板见** `references/eval.md` **§二，起子agent前必读**）

每条 prompt 起三组：`with_skill`（读 SKILL.md 当唯一手册，**跑在** **`mktemp -d`、禁写仓库**）、`baseline`（禁读任何 SKILL.md）、`judge`（只看前两组返回、**不知谁带 skill、顺序随机**）。judge 的 `reason` **必须引用** **`blockers`** **具体项**（`eval.md` §二），否则判无效、重跑一次——dim8 占 25 权重，一次敷衍就带偏 keep/revert。**judge 上下文**：任何目标都发 `resilience.md`；再按 `TARGET_CLIENT` 发对应 cookbook——WB 目标发 `workbuddy-cookbook.md`、TW 目标发 `traework-cookbook.md`（dim9 判据写「按 cookbook 分类」，发错表＝TW 目标下该维全靠猜）。

完成后用 `show_widget` 展示评分卡（明细+汇总，格式见 `eval.md` §四）。检查点按下述设计原则走：

**检查点设计原则**：

* 基线评估完成后：展示评分卡，interactive 模式需要用户确认分数是否合理再继续
* 每轮优化完成后：展示改动摘要和分数变化，interactive 模式让用户确认是否保留改动
* 碰到安全边界或需要人工确认的情况：明确提示用户，不静默绕过

### Phase 2: 优化循环

用户确认后按基线分从低到高排，先优化最弱的。**范围 >1 → 回「批量与并行」派子agent 并发；=1 才走下面的循环。**

````
for each skill:
  # 每处真正落地执行的 Bash 调用，开头先照跑 Phase 1 那段【记账前置·三行】
  # （export + EVAL_MODE + AX/PD/CG 探活），EVAL_MODE 换成本轮实际模式。少跑＝那次调用的记账静默丢失
  round = ROUNDS_DONE         # 不是 0：locate.sh 已导出已结账轮数；从 0 重数＝续跑把 MAX_ROUNDS
                              # 重发一遍，长跑永远到不了收敛。-1＝没能查，此时别进循环、按门禁走
  while round < MAX_ROUNDS:   # per-skill 计数；interactive 3 / autopilot 10。全局收工只由
                              # 范围耗尽或安全边界触发。「轮」= 一处焦点改动，不是一次 commit：
                              # batch_paired 下一批 N 处合一个 commit、一次复评，round 仍 += N
    N_FOCUS = 本轮实际打算改几处   # 单轮=1；batch_paired 下＝本批焦点数（Step 2 出完方案即已知），别写死 1
    N_FOCUS = min(N_FOCUS, MAX_ROUNDS - round)    # 否则 MAX_ROUNDS=3 时一批 10 处冲穿预算
    round += N_FOCUS          # 循环条件按夹紧后的值推进

    # 轮首读 Σ：cat `state-<skill>.json` 全文当本轮上下文（`state.md` 契约）；缺失/损坏先
    #   `sh "$DARWIN_DIR/scripts/state.sh" rebuild` 再开工；前轮推理不复读，细节查账本/wiki

    # Step 1: 诊断
    找出得分最低的维度（结构或效果都算），但**排除本 skill 已 revert 过的维度**——
    读账本一律走 `scripts/ledger.sh`（前置门/表头解析/维度归一全在里面，别在主干重写 awk）：
      EXCL=$(sh "$PD" excl) || { echo "✗ 账本表头缺列 → 停手，先修表头再重跑"
        sh "$AX" "$(git -C "$REPO_ROOT" rev-parse --short HEAD)" '' '' error '' \
          '账本表头缺列，整个 skill 中止' "$EVAL_MODE"; exit 1; }
      # $PD 每块重取路径 + [ -s ] 探活（与 $AX 同规）。退出码 2＝表头坏，必须当场停手：排除表
      # 不可信＝已 revert 的维度会被重选、下轮照样坏，continue 只会每轮重踩。这里传空 dimension
      # 是故意的：空＝整个 skill 中止（非空才是「只作废本轮」）。exit 1 拦不住 agent——看到它就
      # 别再重进本块：批量记 error 跳下一个，范围=1 报「表头损坏 + 补表头办法」收工
    该维度改过没涨说明不是瓶颈，再挑它只会二连败提前收敛。
      # 「维度全试过」是另一张表，别拿排除表判（它只收 revert，有 keep 就永不满）：
      # 用 `sh "$PD" tried` 取已尝试维度数，达到启用维度数（8 或 10）才算全试过
      # 第二因子（同分/多候选时叠 `sh "$PD" focus`，只读聚合不改账）：FRONTIER（最近还在涨）
      # 优先、COOLING（最近 keep 的 Δ 递减或 <0.5＝边际递减，降权不排除）、SATURATED（最近连续
      # 2 次 revert/user_revert，再选即三连败；excl 看全历史、focus 看「最近还涨不涨」；Phase 2.5
      # 重写后地基换了，用 focus 复核旧维度）。账本里没出现过的维度不在 focus 表里，仍由最弱分决定
    FOCUS_DIM 非空（用户点名）就跳过诊断锁定该维；keep/revert 一律按 Step 5 两条判。

    # Step 1.5: 诊断委托子agent（卸载主agent瓶颈，单skill 也吃多线程）
    #   派子agent读 SKILL.md + 本文 Rubric 段，返回最弱维与改稿提案（JSON 格式见 playbook.md §一）；
    #   求稳可同消息并发 2–3 个取共识，但无论派几个仍只落一处改动（守住「每轮只改一维」）。
    #   多 skill 并行时此步在各子agent自身循环内完成，天然并发
    #
    # 仅 TraeWork 目标客户端：直接注入并发片段示例
    # ```python
    # # 单消息并发派多个子agent获取诊断共识
    # tasks = [
    #   "阅读当前SKILL.md和评分规则，找出得分最低的维度并给出改稿提案",
    #   "独立分析当前SKILL.md，找出最弱维度并提出改进方案",
    #   "重新审视评分rubric，诊断当前SKILL.md的最弱维度和改进方向"
    # ]
    # for t in tasks:
    #   Task(subagent_type="general-purpose",
    #        description="独立诊断分析，不参考其他任务结果",
    #        query=t + " 返回JSON格式结果：{\"weakest_dim\": \"dX\", \"proposal\": \"一句话改进方案\"}，全文≤200字")
    # # 主agent等待全部返回后聚合：≥2份有效返回才采信共识，全部失败则退回主agent单线程诊断
    # # 单个子agent超时/报错只降级该路（超时上限300s，同机并发≤6），不阻塞整体
    # ```

    # Step 2: 提出改进方案
    针对最低维度出 1 个方案，三要素齐全：改什么（具体段落/行）/ 为什么（对应rubric哪条）/ 预期涨几分。
    格式锚点（一行 JSON，照字段名填、别写成散文）：
    `{"dim":"d8","what":"L293 must_have 判据后内联扣分公式","why":"rubric d8 要实测可量化，现文无可执行判据","gain":"+1~2"}`
    提案前**必读** `$DARWIN_DIR/wiki/<skill>/`（`wiki.md`）：同方向无实质差异重提＝**禁止**；
    可引别 skill wiki 的 `[通用]` 条目（禁引 `[特异]`）；Phase 2.5 逐条对答 patterns 陷阱

    # Step 3: 执行改进（只落一处改动）
    编辑 SKILL.md
    if [ "$INJECT_WB" = 1 ] || [ "$INJECT_TW" = 1 ]; then
      # WB/TW 共用一套注入逻辑（cookbook 文件名按 TARGET_CLIENT 取 workbuddy-/traework-）：
      # 按对应 cookbook「分类决策树」判类，把可调用片段注入其「输出/交付/依赖」段，加「仅
      # WorkBuddy/TraeWork 生效」声明；优先预装库不写 pip install；workload 可拆独立单元的必注入
      # 第 7 类「单消息并发派子agent+聚合」。片段必须接进真实执行位置，孤立代码块按维度 9 负向档
      # 判 ≤5（档位以 Rubric 那行为准，改一处必同步另一处）
    fi
    # 四项韧性（客户端无关，INJECT_WB=0/INJECT_TW=0 也必查）：按 `resilience.md` §一–§四 的 (b) 逐项查、
    #   §五 各评 1–10，本轮只注入最弱一项（守归因，同分决胜序见 §五），其余进报告「下轮待办」。
    #   注入后核对：韧性按 resilience (b)、完整性按对应 cookbook「自检清单」
    # 体积门禁整段外移 scripts/capgate.sh（§19-e）；真挡靠退出码分流、别只看 stdout（§16-e）
    sh "$CG" "$SKILL_DIR"; CG_RC=$?
    if [ "$CG_RC" -eq 1 ]; then
      echo "→ 出路①：按 performance.md §10 精简／外移细节，改完重跑本块（不写账、不扣 round）；重跑上限 2 次，第 3 次仍 rc=1 ＝精简空间用尽 → 按出路②撤改动记 error（note 写『体积门禁精简空间用尽』），interactive 停手请用户决断"
      exit 1                                   # 命门：没它 fi 之后照样 commit（§18-d）
    elif [ "$CG_RC" -eq 2 ]; then
      git -C "$REPO_ROOT" checkout -- "$SKILL_DIR/SKILL.md"   # 未提交，撤了即回 HEAD
      sh "$AX" "$(git -C "$REPO_ROOT" rev-parse --short HEAD)" '' '' error "$FOCUS_DIM" \
        '体积门禁未过，本轮作废' "$EVAL_MODE"
      echo "→ 出路②：改动已撤、已记 error"; continue
    fi
    # 提交四道门失效样本见 §17/§18：一次只动一处逻辑、资源文件与 SKILL.md 同 commit、绝不 add -A、
    # 命中先 checkout 清场。ASSETS 必须是数组（§18-e）、SUMMARY 用单引号（§18-f）
    # SKILL_DIR 跨块必丢：空串会让 ASSETS 变成 ("/SKILL.md")，add 对着根目录报错、失败分支的
    # checkout 也打空——改动原样留在工作树里污染下一轮
    [ -n "$SKILL_DIR" ] || { echo "✗ SKILL_DIR 空 → 按变量契约重取再来，别拿 /SKILL.md 跑"; continue; }
    ASSETS=("$SKILL_DIR/SKILL.md")    # ← 本轮动过的资源文件，逐个追加绝对路径元素
    SUMMARY='<Step 2 方案的一句话：改了什么＋为什么>'     # ← 必须替换成真值
    # 占位符补两条与文字无关的形态判据；别用宽字符类误杀写了 ${VAR:-} 的真摘要（§17-b）
    case "$SUMMARY" in ""|*"方案的一句话"*|*"改了什么＋为什么"*|*"{skill}"*) BAD=1 ;; *) BAD=0 ;; esac
    [ "${#SUMMARY}" -ge 12 ] || BAD=1              # 真摘要不可能短于 12 字符
    case "$SUMMARY" in "<"*">") BAD=1 ;; esac      # 整串被尖括号包住＝仍是模板形态
    if [ "$BAD" = 1 ]; then
      echo "✗ commit message 仍是占位符 → 先写真摘要（Step 6b 要靠它分辨哪条是哪轮）"
      git -C "$REPO_ROOT" checkout -- "${ASSETS[@]}"; continue
    fi
    # message 走 stdin `-F -`（§17-c）：双引号 `-m` 里的 `$(…)`/反引号会被 shell 真执行、摘要里的
    # `"` 还会提前闭合引号
    if git -C "$REPO_ROOT" add -- "${ASSETS[@]}" \
       && printf 'optimize %s: %s\n' "$SKILL_NAME" "$SUMMARY" | git -C "$REPO_ROOT" commit -qF -
    then :; else
      # 失败分支不能省（§17-d）：hook 拒绝／nothing-to-commit／磁盘满都会让「本轮没产生 commit」
      # 静默通过，Step 4 照评上一轮 HEAD、Step 6b 按不存在的 sha 回填 → 整轮账目错位并向后传递
      echo "✗ 提交失败 → 撤回工作树、本轮记 error"
      sh "$AX" "$(git -C "$REPO_ROOT" rev-parse --short HEAD)" '' '' error "$FOCUS_DIM" \
        'git 提交失败，本轮作废' "$EVAL_MODE"
      git -C "$REPO_ROOT" checkout -- "${ASSETS[@]}"; continue
    fi

    # Step 4: 重新评估（结构维也不许自评——是改稿的人在给自己的稿子打分）
    **默认双向盲评＝派两个 judge**（见下段），显式关掉才退化一个——写「派一个」会被照做成单 judge、
      位置偏置留在分里。每个 judge 同次同会话拿到【改前版+改后版】两份全文，顺序随机、不告知谁新，
      逐维给 A 分/B 分（启用扩展 10 维，否则 8 维）→ 同次配对的 OLD_PAIRED / NEW_PAIRED。
      judge I/O 锚点：输入＝rubric 判据原文+两份材料路径；输出只收一行 `{"A":<分>,"B":<分>}`——收散文评审没法机器比对
    **「双向盲评」= 两个 judge 对两份材料的先后位置对调各评一次，两次 OLD/NEW 分别取均值**（Phase 3
      收尾配对引用的就是这一套）。autopilot 与自优化默认开；两个 judge 串行发，并发极易 429。
      judge 上下文与 Phase 1 同规、不是只发两份 SKILL.md：任何目标随发 `resilience.md`，
      `USE_EXT=1` 再按 `TARGET_CLIENT` 随发对应 cookbook（dim9 判据直接写着「按 cookbook 分类」，
      缺表/错表则该维全靠猜、且配对两侧同向失真测不出）。位置偏置幅度、`single_pass` 降级、
      `judge_disagree` 处置见 `eval.md` §九
    **超长降级三级**：对称摘录(`paired_diff`) → 按维度拆批评(`split_eval k/m`) → `dry_run`。
      触发判据按 token 估算不按字节：`材料总字符数 / 2.5 > 30000` 才降级（中文一字 3 字节，同一字节
      阈值在中英文下差 3 倍＝等于没判据）。规则与三条踩坑见 `eval.md` §七
    效果维（8）仍按 `eval.md` §二 派三组重跑测试prompt；**with_skill 必须 `cd "$(mktemp -d)"` 跑、
      禁写 `$REPO_ROOT`**，返回前 `git -C "$REPO_ROOT" status --porcelain` 须空——skill 真跑会写文件，
      污染工作树会让本轮 revert 冲突（异常表那条 stash 治症，这里治因）
    主agent只合成加权总分与拍板，不参与打分；子agent不可用才退化为干跑并标 dry_run

    # Step 5: 决策（棘轮 + 连败计数，与「停止条件」保持一致）
    比较必须用同一次配对里的 NEW_PAIRED vs OLD_PAIRED，不是「本轮新分 vs 上轮历史分」——绝对分跨轮漂
      5–10 分（`eval.md` §三），拿历史值当基准会把噪声判成改进；历史分只用于展示
    keep 要**两条同时成立**，缺一条就 revert：
      ① NEW_PAIRED − OLD_PAIRED ≥ MIN_DELTA（默认 0.5；batch_paired 按批缩放 `max(0.5, 0.5×N)`，N＝批内焦点数）
      ② 本轮 FOCUS_DIM 那一维分数不降（未点名时取 Step 1 选中的那一维）；batch_paired 下
         改判「这 N 维里没有任何一维掉 ≥1.0」
      两条阈值为什么这么取、放松/收紧各会坏在哪，见 `eval.md` §八
    满足 → status="keep"；fail_streak=0
    否则 → status="revert"; git -C "$REPO_ROOT" revert --no-edit HEAD（不用 reset --hard）; fail_streak += 1
      # 【全局】所有 git 写操作一律带 -C "$REPO_ROOT" + 绝对路径 pathspec：裸命令按 cwd 解析，
      # 新 Bash 调用里 cwd 常已漂走——不在仓库里是 fatal（看得见），在另一个仓库里就是对着错仓库
      # commit/revert（看不见）；裸 `-- SKILL.md` 会还原成同 repo 另一目录的同名文件，随后 commit
      # 报 nothing to commit，目标改动原样留着而你报「已回滚」
      if fail_streak >= CONVERGE_N: break   # 见「停止条件」；单次失败换个维度再试
      # break 只退出单维微调循环：若 MAX_ROUNDS 还有余轮，先按 Phase 2.5 触发条件②判一次，
      # 2.5 不触发或未获授权才进 Phase 3 收工

    # Step 5.5: 维基沉淀（`wiki.md`，主agent直接写）：keep→strategies（标[通用]/[特异]）、
    revert→patterns（根因＝blockers）、error/pending→impact 一行；**技能可回滚、wiki 永不回滚**

    # Step 5b: batch_paired（一批 N 处改动合一个 commit、一次配对）三条判定差异：①结论对全批生效，
    #   不存在批内挑几处留下 ②revert 撤整个批 commit，fail_streak 只 +1 不是 +N ③排除表相反，
    #   批内 N 个维度全部进。成因见 `eval.md` §八

    # Step 6: 日志（两段式写入，别等到最后一起补）。两段都只有下面这两条语句，散文写「按规矩记一笔」
    #   等于没写——6b 被跳过的代价是 PENDING_N 永远 >0、下一轮开工门禁当场卡死，而改动已在 git 里（§21-b）
      CM=$(git -C "$REPO_ROOT" rev-parse --short HEAD)      # 6a 与 6b 必须是同一个短 sha
      # 6a：提交后立刻写，一处焦点一行（batch_paired 下 N 处就调 N 次，dimension 各填各的）
      sh "$AX" "$CM" "${OLD_PAIRED:-}" '' pending "$FOCUS_DIM" "$SUMMARY" "$EVAL_MODE"
      # 6b：Step 5 拿到分数后回填该 sha 名下全部 pending 行（apx.sh 内同一把锁做原地改写）
      sh "$AX" --fill "$CM" "$OLD_PAIRED" "$NEW_PAIRED" "$STATUS" "$NOTE" \
        || echo "✗ 回填未命中 → 先查 6a 是否真写了 pending，别带着 pending 开新轮"
    #   $STATUS＝Step 5 判定的 keep/revert；用户否决走 user_revert。收工前 PENDING_N 必须为 0
    #   unlazy 钩子：keep/revert 必须带数值分——apx --fill 写入口拒空分/脏值（n+0==n 口径），
    #     勾了没证据＝自报完成比 pending 更糟；评不出来就记 error（error 允许空分）
    #   评估这一步自身失败（judge 不可用/超时/返回不可解析）→ 同样用 `--fill` 把该批改成
    #     status=error、$NEW_PAIRED 传 ''，dimension 是 6a 写下的本轮维度（非空＝只作废本轮），
    #     不计连败、不进排除表
    # 6c: 状态补丁（`state.md`，多轮默认）——`sh "$ST" patch round=.. score=.. fail_streak=..
    #     focus_dim=.. best_commit=..`（原子写＋json 校验，只信回填值），写完弃置本轮推理才进下一轮；
    #     缺失 `sh "$ST" init`、损坏 `sh "$ST" rebuild`（ST 路径同 AX 重取）

  # === 每个skill优化完后的检查点 ===
  展示改动摘要：`git show --stat HEAD`＋`git show HEAD -- "$SKILL_DIR/SKILL.md"`（正文 diff）；分数变化引用 Step 6b 刚回填的那行（old_score→new_score、FOCUS_DIM 升/降）；测试prompt输出对比只列 with_skill 与 baseline 两组的 `blockers` 差异（跑过的话）
  interactive 等确认再继续下一个；autopilot 摘要写进日志直接继续（回滚权留给用户事后看 git log）

  # 用户否决改动（任何模式下、任何时点说「这个我不要 / 退回去」）
  否决某一轮：git -C "$REPO_ROOT" revert --no-edit <该轮commit>   # 只撤这一轮，其余 keep 保留
  否决全部  ：[ -n "$BASE_REF" ] || 按变量契约兜底重取；仍空则停手改人工（别拿空串跑 checkout）
              # RESUMED=1 时连上次续跑成果一起撤，做成真门卡住 checkout（§17-e）；
              # 还原范围用 $SKILL_DIR 不用 $ASSETS（跨块必空＝无 pathspec 还原整树，§18-g）
              [ -n "$SKILL_DIR" ] || { echo "✗ SKILL_DIR 为空 → 按契约重取，别拿空串跑"; OK_ALL=0; }
              OK_ALL=${OK_ALL:-1}
              # BASE_REF 空要在用它之前拦：下面 log 的 ".."、打印给人的 checkout 命令都会拿空串当 ref
              [ -n "$BASE_REF" ] || { OK_ALL=0
                echo "✗ BASE_REF 空 → 按变量契约重取（locate.sh / merge-base 兜底）；重取仍空就别还原，改人工："
                echo "  git -C '$REPO_ROOT' log --oneline -- '$SKILL_DIR' 自己挑还原点"; }
              if [ "${RESUMED:-0}" = 1 ] && [ -n "$BASE_REF" ]; then
                git -C "$REPO_ROOT" log --oneline "$BASE_REF"..HEAD -- "$SKILL_DIR/SKILL.md"
                echo "↑ 这些 commit 会被一起撤销（含上次续跑的成果）。确认继续？[y/N]"
                # read </dev/tty 非交互恒 EOF→OK_ALL 恒 0，闸退化墙（§17-e）
                if [ "$MODE" = interactive ]; then read -r a </dev/tty 2>/dev/null || a=""
                else a=""; echo "→ 非交互（MODE=$MODE）不自动撤跨会话成果。人工还原命令："
                  echo "   git -C '$REPO_ROOT' checkout '$BASE_REF' -- '$SKILL_DIR' && \\"
                  echo "   git -C '$REPO_ROOT' commit -m 'user revert all'"; fi
                [ "$a" = y ] || { OK_ALL=0; echo "→ 跳过还原，报告标「待人工处理」"; }
              fi
              # 闸的求值在 if 外：写进 `if RESUMED` 里，非续跑场景整段不执行、OK_ALL 沿用上次残值
              if [ "$OK_ALL" = 1 ] && [ -n "$BASE_REF" ] \
                 && git -C "$REPO_ROOT" checkout "$BASE_REF" -- "$SKILL_DIR" \
                 && git -C "$REPO_ROOT" commit -qm "user revert all"; then
                echo "✓ 已还原到 $BASE_REF"
              else   # 必须有 else：&& 链静默断在中途，你却照样报「已全部回滚」
                echo "✗ 还原未生效（OK_ALL=$OK_ALL BASE_REF=${BASE_REF:-空}）→ 改动仍在，"
                echo "  账本 note 写明「user_revert 未执行成功，待人工」，别报成已回滚"
              fi
  # 两条都按 Step 5 那条【全局】规则带 -C "$REPO_ROOT" + 绝对路径
  两种都追加 results.tsv 记 status=user_revert，并把该维加入 Step 1 排除表——
  用户的否决是比分数更高的信号，别下一轮又改回去。
````

### Phase 2.5: 探索性重写（需授权）

**触发**（任一）：① 范围 >1 时连续 2 个 skill 都 `fail_streak≥CONVERGE_N` 收敛且总分未涨；② **范围=1（含自优化）时收敛而 `MAX_ROUNDS` 尚有剩余轮**——单 skill 凑不满「2 个」，只按①这条路径永不可达，30 轮长跑白剩 20 多轮。共同含义：微调已到局部最优，得先拆后建。

**做法与授权见 `playbook.md` §二/§三**（pre-rewrite 快照、`BEST_SCORE` 取值、涨留跌回滚；注意 `git reset --soft HEAD` 是空操作，必须 `checkout <snapshot> -- SKILL.md`）。

**2.5 之后回哪里**（不写清会死循环）：重写**涨分**→ 回 Phase 2 用剩余轮数继续微调，且 **`fail_streak` 清零**（地基换了，旧连败链不代表现状）；重写**跌分已回滚**或**未获授权**→ 直接进 Phase 3，**本轮不得再触发 2.5**。少这两句即死循环：收敛→2.5→回 Phase 2 而 `fail_streak` 仍 ≥CONVERGE_N→立刻又 break→又 2.5，余轮烧光。

### Phase 3: 汇总报告

`CLIENT` 探测见前文。**`eval-only` 也要走完 Phase 3**，只是内容换成体检版：出报告（第 2 段改成「基线 10 维明细」，无 Before/After 与收尾配对）、出卡片、`open_result_view` 照做。它跳过的只有 Phase 2 的改稿，不是交付——把结果闷在日志里是「绝不静默结束」明令禁止的。

**入口闸：`PENDING_N` 必须为 0 才准写报告**。挂起行（pending）＝commit 已进 git、账上却没分，而 `ledger.sh last_new` 只认数值型 new_score，会**静默跳过**挂起行——报告 After 与 HEAD 从此对不上；Step 6 那句「收工前 PENDING_N 必须为 0」只是注释，没有检查点兜底拦不住。进 Phase 3 先重取一次账面（`PENDING_N` **只在 locate.sh 的 bootstrap 段导出**，普通调用取不到——别「简化」掉 `--bootstrap`，那样 eval 到的是空串）：

```bash
# Phase 3 入口闸：
LS=${LS:-$(timeout 25 find ~ /workspace -maxdepth 6 -path '*darwin*skill*/scripts/locate.sh' 2>/dev/null | head -1)}
# 只挑 PENDING_N 一行再 eval：整段 eval 会把 BASE_REF 重算成当前 HEAD，覆盖掉「否决全部」还原点；
# MODE 显式传本次运行的模式（bootstrap 段对空 MODE 直接拒跑，不兜默认）
eval "$(bash "$LS" "$SKILL_NAME" --bootstrap "$MODE" | grep '^PENDING_N=')"
case "${PENDING_N:-}" in ''|*[!0-9-]*) PENDING_N=-1 ;; esac   # 取不到行（定位失败/表头坏）按 -1＝不可信处置
```

`PENDING_N >0` → 逐条回 Step 6b 补配对回填清零（评估没跑成的按 error 分支改），清零前不产出报告；`= -1` ＝表头不可信（locate.sh 哨兵值；**0 才是「查过、无积压」的合法通行证**），当场停手先修表头。`eval-only` 同样过闸——它本不该有 pending，>0 说明先前轮次留了尾巴。

固定四段，缺一不可：

1. **总览** — skill 数 / 总轮数 / keep 数（占比）/ revert 数 / full_test 与 dry_run 次数；**必须写出 `BRANCH` 与 `git merge --no-ff <BRANCH>`**——改动全在这条分支上，不给用户回主干看不到任何变化，等于白跑
2. **分数变化表** — 四列 `Skill | Before | After | Δ`（如 `huashu-slides | 72 | 83 | +11`），**末行给平均**
3. **主要改进** — 每个 skill 一句话：改了哪维、带来什么变化
4. **需人工确认事项** — 触到安全边界而没做的、autopilot 下自行拍板的默认值、遗留最弱维度

Before/After 取**末次「初版 vs 终版」同次配对复评分**，别把历轮绝对分拼起来（`eval.md` §三）——各轮分只是**相邻两版**之比，链式相加是噪声累加。这是 **Phase 3 专有的收尾配对，必须单独再跑**（材料＝`BASE_REF` 版 vs 当前 HEAD 版，走 Step 4 同一套双向盲评）。**续跑（`RESUMED=1`）时 `BASE_REF` 只是本次启动的 HEAD，配对会漏掉全部历史轮次——基线须回溯**：`sh "$DARWIN_DIR/scripts/baseref.sh" "$REPO_ROOT" "$BRANCH"` 求分支分叉点（darwin 介入前的原始版）作配对基线；求不出（exit 1）才退回 `BASE_REF` 并在报告注明「Before 仅覆盖本次续跑」。报告落盘 `$OUT_DIR/report.md`，与卡片 PNG 一并交付，**路径一律绝对**。**交付前先跑 `resilience.md` (a) 自检门**。

**收尾沉淀（任何目标都做）**：先 `sh "$PD" audit` 做收尾一致性断言（本 skill pending=0 且全部 keep/revert 行带数值型 new_score；exit 3/4 按异常表处置，见到 `AUDIT_OK` 才许收工）；报告第 3 段附本次新增 `[通用]` 清单；wiki 页 >30 节派压缩子agent（`wiki.md`）。

### 结果交付（根据目标客户端使用对应通道，固定动作）

产物就绪后**必须**经对应客户端通道交付，不能只落盘；改别的 skill 时 Step 3 也按对应 cookbook「交付改写模板」改其交付段。

* **WorkBuddy**：经 WB 通道交付，走 `open_result_view`/`show_widget`/`mobile_*`。
* **TraeWork**：产物放 `/workspace`，用 `computer:///` 链接呈现，图表用 `PureShowWidget` 内联展示。

下面是 TraeWork 交付示例：

```text
# 交付给用户（产物路径确认见下方定位块，分两次 ls）：
[查看优化报告](computer:///$OUT_DIR/report.md)
# 如果有卡片图片：[优化结果卡片](computer:///$OUT_DIR/card.png)
# 评分卡内联（落实上文明规：TW 图表用 PureShowWidget 内联）：
PureShowWidget(widget_code=评分卡HTML/SVG, title="score_card_<skill名>")
```

TraeWork 也按编号四步走（对齐 WB 流程，别只给个 bash 示例就算交付）：

```text
1. 路径确认：按上方 bash 块分两次 ls，打出 report.md 绝对路径（card.png 缺席走降级）
2. 内联评分卡：PureShowWidget(widget_code=评分卡HTML/SVG, title="score_card_<skill名>")
3. 呈现主报告：聊天正文放 [查看优化报告](computer:///<report.md 绝对路径>) 链接
4. 终步核对：正文链接与 ls 输出一致；缺产物去补生成，绝不静默结束
```

```bash
# $SKILL_DIR 跨会话就丢，直接 "$SKILL_DIR/darwin-out" 会展开成 "/darwin-out"。
# 按变量契约重取＝再调一次 locate.sh（不带 --bootstrap，只定位不动仓库）
LS=${LS:-$(timeout 25 find ~ /workspace -maxdepth 6 -path '*darwin*skill*/scripts/locate.sh' 2>/dev/null | head -1)}
SKILL_NAME="填这次优化的 skill 真名"     # 跨会话必丢，**同样要设占位符门禁**
case "$SKILL_NAME" in ""|*填这次*) echo "✗ 未填 → OUT_DIR 变 /darwin-out、ls 全空被误判为「没生成」"; LS=""; esac
[ -n "$LS" ] && eval "$(bash "$LS" "$SKILL_NAME")"
OUT_DIR="$SKILL_DIR/darwin-out"
ls -1 "$OUT_DIR"/report.md                       # **分两次 ls**：合成一条时 card.png 缺席会整条
ls -1 "$OUT_DIR"/card.png 2>/dev/null || echo "card.png 缺席 → 见下方降级"   # 非零退出，把 report.md 的路径一起吞掉
```

没列出的就是没生成——**去补生成，不是跳过交付**（`report.md` 缺席时也要把摘要发进聊天）。唯一例外是 `card.png`：缺 playwright 时**安全边界 5 明令不许装**，补不出来、两条规则打架 → **留 `card.html`，第 3 步改推 `mobile_clipboard_write(摘要)`**，报告「需人工确认事项」注明「截图待手动执行」。

```text
1. 打开主交付物：open_result_view(target_file="<上一步 ls 打出的 report.md 绝对路径>")
2. 内联评分卡：show_widget(widget_code=评分卡HTML/SVG, title="score_card_<skill名>")
   # title 必须带 skill 名：批量时多张卡同名，用户回头引用哪张都说不清
3. 推送卡片：mobile_share_image(path="<上一步 ls 打出的 card.png 绝对路径>") 或 mobile_clipboard_write(text=摘要)
4. 存档：mobile_ima_saveContent / mobile_tencentDocs_saveContent(content=报告全文, filename="darwin-优化报告-YYYYMMDD.md")
```

`open_result_view` 是**必做**终步（长报告先 `show_widget` 给概览再开全文）；`mobile_*` 不可用就把路径写进聊天回复，**绝不静默结束**。

---

## results.tsv 格式

9 列 TSV：`timestamp commit skill old_score new_score status dimension note eval_mode`，位置 `$DARWIN_DIR/results.tsv`，跨 skill 共用总账——**darwin 自己的日志，与 `tests/` 测试集同属安全边界 4 的两个例外**。每轮追加一行，字段语义见 `eval.md` §五；`new_score` 须纯数值（写 `76.7/120` 会让 awk+bc 崩）。

**读写账本都只走 `scripts/` 下的真脚本，主干不重写 awk、更不写成 bash 函数**（函数不跨代码块 → 调用点必 `command not found`、账本静默零写入；"内联到调用块"同样是伪解，`performance.md` §19-a/b）：

| 动作 | 命令 | 用在哪 |
| --- | --- | --- |
| 追加 | `sh "$AX" <commit> <old> <new> <status> <dimension> <note> <eval_mode>`（空值传 `''`） | Step 6a／Step 1 表头坏／体积门禁出路②／提交失败 |
| 回填 | `sh "$AX" --fill <commit> <old> <new> <status> <note>` | Step 6b，改该 sha 名下**全部** pending 行；未命中即报错退出且账本原样不动 |
| 读 | `sh "$PD" excl｜tried｜focus｜last_new｜cached <commit>` | Step 1 挑维度（双因子路由：最弱分 + focus 档位）与判「全试过」／卡片取终分／Phase 1 基线缓存 |
| 断言 | `sh "$PD" audit` | Phase 3 收尾必跑：本 skill pending=0 且 keep/revert 全带数值分（exit 3/4＝不许收工，见异常表） |

`$PD` 退出码：**2＝表头坏，当场停手**（拿空排除表往下挑维度＝重选已 revert 的维，二连败假收敛）；`last_new`/`cached` 取不到只回空串且 rc=0（"账本里没有"不是错），判空由调用方自己做。调用前三件事缺一不可：`[ -s "$AX" ]`／`[ -s "$PD" ]` 探活、`export DARWIN_DIR SKILL_NAME`（都是**子进程**，只赋值读不到）、`EVAL_MODE` 设成 5 枚举之一。两脚本已内建 `flock`、表头前置门、**多维行全抠**（`d3/d4/d8` 一行三维，只取首个会漏后两维）、行尾换行修复与写失败报警——**别在主干复刻**（反例见 `performance.md` §12/§13/§19）。

**三条硬性约束**（违反后不报错，而是棘轮或统计**静默失效**）：①并发下写账本必须过 `.results.lock`（apx.sh 已内建，**别锁 tsv 自身**）；②自优化时账本与锁**必须始终 `untracked`**——这是**棘轮的存活条件**，已被跟踪的按 Phase 0 门禁那段当场纠正（单独 chore commit，不计轮）；③**逐个 `git add`**，既不用 `add -A` 也不用 `':!results.tsv'` 这类排除式 pathspec。

**列取值**：枚举、归一、三态区分、batch 与连败链、pending 出口全在 `performance.md` §20。主干只留两条最要命的：`dimension` 取 `d1`–`d10` 且**读时必须归一**（它是排除表唯一键，`ledger.sh` 已代劳）；`status` 三态别混——`pending`＝等着测、`error`＝没能测（不计连败）、`revert`＝测了没涨（计连败进排除表），`error` 行**空 `dimension`＝整 skill 中止**、非空＝仅本轮作废。

---

## 优化策略库

Step 2 取优先级最高的一条，**效果类没解决就别修结构和排版**：**P0 效果**（偏离意图/带skill更差/格式不符）→ **P1 结构**（缺触发词/无Phase分层/无检查点）→ **P2 具体**（模糊动词/缺IO示例/无异常处理）→ **P-并行**（workload可拆→注入 cookbook 第7类；串行for→改并发；批量多skill→各自派子agent）→ **P3 可读**（过长重复/无重点）。处方、六种反模式、提案 JSON 见 `playbook.md` §一。

---

## 异常与边界条件

预定义 fallback，防一跑就卡住：

| 场景 | 触发条件 | 处理动作 |
| --- | --- | --- |
| 不在 git 仓库 | `rev-parse` 取空 | 引导器已就地 `git init`；目录不可写才降级为 `.bak` 备份代 revert |
| `git revert` 失败 | ①报 `…results.tsv would be overwritten`＝账本被跟踪（最常见）②真冲突／SKILL.md 脏 | ①`rm --cached results.tsv .results.lock` + 写 `.gitignore`（Phase 0 门禁段）再重试 ②`stash push -- "$SKILL_DIR/SKILL.md"`（裸 stash 会藏走账本追加）后重试；仍失败从上一 commit 读出 SKILL.md 覆盖。**revert 未真正成功前不许写 `revert`** |
| MAX_ROUNDS 触顶 | 跑满约定轮数 | interactive 问「加轮/进 2.5/收工」；autopilot 收工并写剩余短板到报告 |
| 体积触顶 | 超约束 4 上限 | 拒绝提交，先精简再补，**不计入 fail_streak** |
| SKILL.md 找不到 | 目录存在但无 SKILL.md | 该 skill 终止记 `status=error`，继续下一个 |
| 全部维度都试过仍不涨 | Step 1 排除表已覆盖全维 | 判定已达能力上限，转 Phase 2.5 提议或收工，报告写明「非中途放弃」 |
| 子agent超时/不可用 | 多次尝试子agent调用失败/超时 | 退化干跑验证，标注 `dry_run`，不跳过维度8 |
| 网络连接失败 | 搜索/获取外部资源失败 | 降级使用已有缓存，提示用户需网络验证，不中止整个流程 |
| 权限不足/无法写入 | 写入文件/创建目录被权限拒绝 | 记录错误，提示用户检查工作目录权限，本轮记error，继续下一轮 |
| 全局变量契约失效 | 跨Phase变量丢失（环境重启/会话恢复） | 按变量契约重取：`eval "$(bash locate.sh $SKILL_NAME)"` 重新导出所有变量，不从头开始 |
| 状态文件损坏 | `state-*.json` 缺失/非法 JSON | `sh "$ST" rebuild` 从账本尾部重建（字段源见 `state.md`），json 校验后继续；分数以账本为准 |
| audit 失败 | `ledger.sh audit` exit 3（pending>0）／exit 4（keep/revert 行无数值分） | 3→逐条回 6b 补配对回填（评不出记 error）；4→补评拿分或把该行改 error；修完重跑 audit 到 `AUDIT_OK` 才许交付 |

上表是**高频**异常，低频运维类（tsv 损坏、分支重名、磁盘满、分数精度、非法 JSON、2.5 重写更差、卡片字段无效）见 `performance.md` §8。

**原则**：异常先告知再按规则处理，绝不静默跳过或失败。

---

## 约束规则

1. **不改变skill的核心功能和用途** — 只优化"怎么写"和"怎么执行"，不改"做什么"
2. **不引入新的外部依赖** — 不让 skill 依赖它原本不需要的第三方库/服务/命令。把主干**已有内容**拆到同目录资源文件（`*.md`/`scripts/`）是重组不是新依赖；新增后必须接进「资源文件速查」并纳入 Phase 0 探活。
3. **每轮只改一个维度** — 避免多个变更导致无法归因
4. **保持文件大小合理** — 上限 `max(原始×系数, 地板)`：普通 skill 150%/6KB，**元 skill** 200%/12KB；原文不足 100 行只用地板值（**不套比例**，否则 400B 的烂 skill 补个 frontmatter 就超限→死锁）。「原始」= **首版 commit 字节数**。资源文件（`*.md`/`scripts/`/`templates/`/`assets/`）**不计入**——**主干里成段的可执行脚本，优先外移成 `scripts/*.sh`**（省体积之外还能静态检查与单测，§19-b）。触顶不是放弃而是**先精简再补**，**余量 <5% 本轮强制先腾空间**；`CAP` 现算片段与动刀顺序见 `performance.md` §10。
5. **尊重花叔风格** — 中文为主、简洁为上
6. **可回滚** — 所有改动在git分支上，用git revert而非reset --hard
7. **评分独立性** — keep/revert 所依据的**全部维度（结构维也算）**由独立 judge 同次配对盲评产出，改稿人不在同一上下文给自己的稿子打分；子agent 起不来才降级干跑并标 `dry_run`

---

## 成果卡片生成（Result Card）

三步：**选模板 → 替换 data-field → 截图**。单 skill 出单卡，Phase 3 收尾出总览卡。

```bash
OUT_DIR="$SKILL_DIR/darwin-out"; mkdir -p "$OUT_DIR"
  # TPL 取空时 cp 报错但 sed 照跑→改上一轮遗留 card.html，判空中止（§17）
TPL=$(ls "$DARWIN_DIR"/templates/result-card*.html 2>/dev/null | shuf -n1)
[ -n "$TPL" ] && [ -f "$TPL" ] || { echo "✗ 卡片模板缺失 → 跳过卡片，报告照出"; exit 1; }
cp "$TPL" "$OUT_DIR/card.html"
grep -o 'data-field="[^"]*"' "$OUT_DIR/card.html" | sort -u    # ① 先列字段名，以此实测为准
# NEW_PAIRED 跨块必丢（全局变量契约）：按来源重取＝账本末条数值型 new_score，读账本走 ledger.sh
export DARWIN_DIR SKILL_NAME; PD="$DARWIN_DIR/scripts/ledger.sh"
[ -n "${NEW_PAIRED:-}" ] || NEW_PAIRED=$(sh "$PD" last_new)
# exit 1 只中止本块调用：回 Step 6 回填后重跑；当普通失败继续走＝分数留白的卡片照样推出（空值 sed 不报错）
[ -n "$NEW_PAIRED" ] || { echo "✗ 终分未取到（账本无数值型 new_score）→ 回 Step 6 回填后重跑"; exit 1; }
sed -i 's|\(data-field="score-after"[^>]*>\)[^<]*|\1'"$NEW_PAIRED"'|' "$OUT_DIR/card.html"   # ② 其余照此
node --max-old-space-size=512 "$DARWIN_DIR/scripts/screenshot.mjs" "$OUT_DIR/card.html" "$OUT_DIR/card.png"
```

**顺序不可颠倒**：模板里没有的字段名 sed 不生效也不报错（静默失败），必须先 grep 拿真字段再 sed。字段表/转义/模板差异见 `card.md`。截图优先系统 Chromium，回退 playwright，**绝不本地 `npm i`**；都不可用就留 `card.html` 并注明「截图待手动执行」。

## 资源文件速查

| 文件 | 内容（→ 什么时候读） |
| --- | --- |
| `eval.md` | dim8 锚点与范例、子agent 三组规格与参数表、配对抗噪、tsv 模板(§五)、基线缓存(§六)、超长降级(§七)、keep/revert 双阈值成因(§八)、双向盲评执行规格(§九) → Phase 1 开跑前 / 记账 / 判 keep |
| `playbook.md` | P0–P3/P-并行 处方、六种反模式、提案 JSON(§一)、Phase 2.5 细则(§二)、autopilot 降级表(§三) → Step 2 / autopilot |
| `resilience.md` | 四项韧性规格（自身做法+注入配方）、§五 分档锚点与同分决胜序 → 任何目标：Phase1 自评·Step3 注入·Phase3 自检门 |
| `wiki.md` | 理论根基①：四角色映射、三页＋初始化、跨 skill 复用、迁移警告 → Phase 1 / Step 2 前 / Step 5.5 / Phase 2.5 前 / Phase 3 |
| `state.md` | 理论根基②：`state-<skill>.json` 状态机（多轮默认、推理即弃）、续跑重建 → 任何多轮优化 / 续跑 / 状态损坏 |
| `workbuddy-cookbook.md` | WB 类1–7(含并发)注入片段 + 韧性类 8–11 触发速查 → 类1–7 限 `INJECT_WB=1`，类8–11 任何目标 |
| `traework-cookbook.md` | TW 类1–7(含并发)注入片段 + 韧性类 8–11 触发速查 → 类1–7 限 `INJECT_TW=1`，类8–11 任何目标 |
| `performance.md` | 阈值(§1–7)、低频异常(§8)、成本分档(§9)、触顶精简与 `CAP` 现算(§10)、资源缺失降级(§11)、账本三约束(§12)、表头前置门四铁律(§13)、BASE_REF 分叉点(§14)、收敛阈值缩放(§15)、Phase 0 与体积门禁成因(§16)、Step 3 四道门失效样本(§17)、Phase 0/提交路径八处实测(§18)、apx.sh/capgate.sh 落盘化(§19/§19-e)、tsv 列语义(§20)、export 与最后一公里(§21) → 调阈值/撞异常/体积触顶/写断言/改门禁/改记账 |
| `parallel.md` | 批量派发伪码、四条护栏、单skill/自优化怎么吃多线程 → 范围 >1 或要派子agent |
| `card.md` | 模板对照、data-field 字段表、sed 转义、截图行为、§assets 用图分流 → 生成卡片 / 贴讲解图 |
| `scripts/` | `locate.sh`＝定位器+Phase 0 引导器（`--bootstrap` 建分支/表头/探活/续跑扫描，`--all` 批量）；**账本读写各一口，别在主干重写 awk**：`apx.sh` 写（追加／`--fill` 回填）、`ledger.sh` 读（`excl`/`tried`/`last_new`/`cached <commit>`），自带表头前置门·维度归一·`flock`·枚举校验；`baseref.sh`＝BASE_REF 分叉点兜底；`capgate.sh`＝体积门禁（按退出码分流出路①/②）；`screenshot.mjs`＝无头截图 |
| `results.tsv` `tests/` `templates/` | 9 列日志 / 各 skill 测试集 / 三套卡片模板 → 记账 · Phase 0.5 · 出卡片 |

**`assets/`（讲解用图）**：`chart-rubric`/`chart-loop`/`chart-ratchet`/`chart-phases` + `banner.svg`（各有 `-en` 版）；WB 下 `show_widget` 内联渲染，用法/降级见 `card.md` §assets；可达性校验见 **Phase 0 步骤 5**。

> 老版本资料（v3.0 评测记录、runtime-neutral 论证等）在 `_archive/` 与 `references/v3-evidence.md`，与 3.1 主干无关。

