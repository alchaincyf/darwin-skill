# 并行批量优化（多线程 / 子 agent 调度细则）

主文件 `SKILL.md` 只写「范围 >1 就并发派发」这条决策。**真要派发之前，读这份。**

分两件事，别混：

| | darwin **自己**用多线程 | 让**被优化的 skill** 用多线程 |
|---|---|---|
| 场景 | 批量优化多个 skill、Step 1.5 并发诊断、盲评三组并行 | 该 skill 的 workload 可拆独立单元时 |
| 怎么做 | 本文件 §一–§三 | `workbuddy-cookbook.md` 第 7 类「并发/子agent 利用类」注入片段 |

---

## 一、批量派发（范围 >1 个 skill 时首选）

批量时**不要串行 for 循环**——把每个 skill 的完整优化循环（Phase 0.5→2，含自身 git 分支与 results.tsv 落盘）派发给独立子 agent 并发跑，主 agent 只做调度与汇总。

下面是**调度伪码，不是 shell 脚本**：`Agent(...)` 表示在**同一条消息里并列发起 N 个 Agent 工具调用**（这才是真并发），`&` / `wait` 只借用来表达「并发起、等全部返回」，**切勿粘进终端执行**。

```text
# ⓪ 先把待办 skill 装进**数组**，别用空格串：默认 shell 是 zsh，`for X in $STR` 在 zsh 下
#    不做分词，整串会当成一个元素，循环只跑一次且路径全连在一起。
SKILL_LIST=( /path/a /path/b ... )                  # 或 mapfile -t SKILL_LIST < <(bash "$LS" --all)
LS=$(find ~ /workspace -maxdepth 6 -path '*darwin*skill*/scripts/locate.sh' 2>/dev/null | head -1)

# ① 定位与分支一律交给 locate.sh，**主 agent 先跑一遍拿 DARWIN_DIR**。
#    别在这儿另写 find|head -1 重算——主文件明令「两处必然走样」，多副本共存时
#    会把账本记进另一份 darwin（locate.sh 用 BASH_SOURCE 定位就是为了堵这个）。
eval "$(bash "$LS" "$(basename "${SKILL_LIST[0]}")")"      # 只为取 DARWIN_DIR

# ② 按 REPO_ROOT 分组：同仓库的不能真并发（§二「隔离」），必须串行或各开 worktree。
#    非 git 目录 toplevel 为空，不兜底的话该行首字段塌陷、skill 被静默丢弃还派出一个空任务，
#    所以空值一律兜成 NOGIT，并用 **tab** 分隔（路径可能带空格）。
for SK in "${SKILL_LIST[@]}"; do
  R=$(git -C "$SK" rev-parse --show-toplevel 2>/dev/null); printf '%s\t%s\n' "${R:-NOGIT}" "$SK"
done | sort | awk -F'\t' '{g[$1]=g[$1]"\t"$2} END{for(k in g) print substr(g[k],2)}'   # 每行 = 一个可串行组
# NOGIT 组里的 skill 各自独立（没有共享 HEAD），可以并发，但都没有 git 棘轮 →
# 按主文件「不在 git 仓库」异常行处置：引导器就地 git init，不可写才降级 .bak 备份代 revert。

# ③ 组间并发、组内串行；CONVERGE_N 由主 agent 按 MAX_ROUNDS 算好再传进去，
#    **不要在子 agent 提示词里写死「连续2轮」**——用户要 30 轮时第 2 轮一撞壁就收工，等于没跑。
CONVERGE_N=$(( MAX_ROUNDS/5 > 3 ? MAX_ROUNDS/5 : 3 ))   # 地板 3，与 SKILL.md「停止条件」同口径
for GROUP in 上一步的每一行; do
  Agent(subagent_type="general-purpose",
    prompt="你是 darwin-skill 的子优化器，**按顺序**优化这一组 skill：$GROUP（同一 git 仓库，
      必须串行；要并发就先各自 git worktree add，见 parallel.md §二）。对每个 SK：
      1) 建分支只用 eval \"\$(bash $LS \"\$(basename \$SK)\" --bootstrap autopilot)\"；
         **拿到 BOOTSTRAP_OK=1 才继续**，为 0 就记 status=error 跳过——自己 checkout -b 会绕过门禁；
      2) 严格按 darwin-skill 的 Phase 0.5→2 执行：设计测试prompt → 基线评分 →
         逐轮 hill-climbing（每轮只改最弱一维、独立子agent复评、keep 需同次配对 Δ≥MIN_DELTA
         且该维不降，否则 git revert）→ 连续 $CONVERGE_N 轮不涨即收敛；
      3) 每轮结果按 eval.md §五 的 **flock 模板**追加到 $DARWIN_DIR/results.tsv（9 列，eval_mode 据实填）；
      4) 返回：skill名 / Before / After / 关键改进 / 是否收敛。
      安全：不得 git push、不得改 skill 核心用途、不得碰其他 skill 目录、不装系统级依赖。") &
done
wait   # 全部返回后主 agent 再汇总
```

## 二、护栏

| 护栏 | 规则 |
|---|---|
| **隔离** | **按 `REPO_ROOT` 分组**：不同仓库的 skill 才能真并发；**同一仓库内的多个 skill 必须串行，或各开 `git worktree`**——`git checkout -b` 换的是整个工作树的 HEAD，同 repo 里两个子 agent 各建各的分支会互相顶掉，A 的改动会 commit 到 B 的分支上。「每人一条分支就互不干扰」只在**一 skill 一 repo** 时成立（`~/.codebuddy/skills/*` 常同属一个 repo，别想当然） |
| **同 repo 要并发** | `TMP=$(mktemp -d)`（**先建，别让 `$TMP` 空着落到 `/<skill>`**）→ `git worktree add "$TMP/<skill>" -b "auto-opt/<skill>/<ts>"`，子 agent 的 `SKILL_DIR` 指向该 worktree。**收尾顺序不能反**：worktree 里的 `darwin-out/`（报告+成果卡）是未跟踪文件，`git worktree remove` 会连它一起删（不加 `--force` 还会因未跟踪文件直接失败）——必须先 `cp -r "$TMP/<skill>/darwin-out/." "$DARWIN_DIR/darwin-out/<skill>/"` 搬出产物，再 `git worktree remove --force`。**改动本身安全**（已 commit 在分支上，跟着 repo 走），丢的是产物。代价是每份 worktree 一份工作副本，>3 个别硬上，直接串行 |
| **账本写入** | 共享 `results.tsv` 的追加**不是**天然安全的：`>>` 只对单次 ≤PIPE_BUF(4096B) 的写有原子性保证，9 列长 `note` 很容易越线，并发下写出交错半行；而 tsv 是 `BEST_SCORE`／收敛计数／排除表的唯一数据源，一行坏全盘错。统一走 `flock`（模板见 `eval.md` §五） |
| **并发上限** | 同机总子 agent **≤6**（见 `performance.md` §1/§5）。skill 数 >6 时分批派发，每批 ≤6，前批 `wait` 后再派下批 |
| **失败兜底** | 某子 agent 超时/报错 → 主 agent 在 `results.tsv` 记 `status=error` 并继续其余，不阻塞整体；autopilot 下整体照常收工 |
| **汇总** | 全部返回后主 agent 读 `results.tsv` 拼 Phase 3 总览表与成果卡 |

## 三、单 skill 与自优化也吃多线程

- **范围 = 1**：不并发跑多个 skill，但 Phase 2 **Step 1.5** 仍把「诊断 + 改稿提案」委托给子 agent（可并发 2–3 个取共识），主 agent 只做拍板与落盘。
- **自优化**（目标 = darwin 自身 SKILL.md）：每轮走 Step 1.5 并发诊断；目标含自身在内的多 skill 时，自身也作为其中一个子 agent 任务派发。
- **盲评**：不同测试 prompt 的 `with_skill` / `baseline` / `judge` 三组并行起，不串行（见 `eval.md` §二参数表）。

> 优化器自己先吃透多线程，再教被优化的 skill 用多线程——否则「注入并发能力」这条 rubric 就是空话。
