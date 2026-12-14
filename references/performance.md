# 性能与稳定性护栏（performance.md）

darwin 在「性能无损」前提下提速、降卡顿、防 OOM。本文件是配套资源，不计入 SKILL.md 体积上限；darwin 自身优化时不因它触顶。SKILL.md 正文只放护栏原则，细节在此展开。

## §1 并发盲评（降卡顿主手段）
- 不同测试 prompt 的 `with_skill`+`baseline`+`judge` 三组子agent **并行起**，受「子agent 调用规格」并发上限约束（≤2；批量 >8 提到 ≤4；同机总 ≤6）。
- 评委（judge）之间互不相通，不串行等待；用 `Agent` 工具并发提交，主流程不阻塞。
- **缺省快照**：SKILL.md Phase 0 降级行的「默认阈值(≤2/总≤6/早退≥3)」与本节一致，改本节阈值须同步降级行（降级行是资源缺失时的兜底）。

## §2 清晰 blocker 早退
- 单轮维度 8 推演若命中 ≥3 个阻断性卡点（文档自相矛盾 / 关键步骤无法落地 / 两处冲突），本轮不进入复跑，省一轮子agent。
- **早退轮记 `status=error`、`eval_mode=dry_run`，`new_score` 留空，不计入 `fail_streak`、不进 Step 1 排除表**：早退是「没测」不是「测了没涨」，当 fail 计会把假连败灌进收敛计数、提前收工还冤枉一个好维度。
  - 为什么是 `error` 不是 `pending`：`pending`＝「已提交、等复评回填」，会被 Phase 0 门禁 `PENDING_N>0` 拦下要求补分；而早退恰恰是**补不出分**的，记 `pending` 会让门禁死循环。三态各司其职：`pending`＝等着测，`error`＝没能测，`revert`＝测了没涨。
  - **这里的 `error` 只作废本轮，循环继续**——`dimension` 列照填本轮那一维。主文件 `status` 枚举下的判别规则是「`dimension` 空＝整个 skill 中止，非空＝仅本轮跳过」，别只读本节就把早退当成中止收工。
- `fail_streak >= CONVERGE_N` 即收敛（Phase 2 Step 5）。**`CONVERGE_N` 由主 agent 现算**（`max(3,MAX_ROUNDS/5)`，见 SKILL.md 变量契约），**别在这儿或子agent 提示词里写死小常数**——用户要 30 轮时第 2 轮一撞壁就收工，等于没跑。

## §3 基线分缓存（跳过重复复跑）
- Phase 1 用 `awk` 查 `results.tsv`：同 skill + 同 commit 已有 `baseline` 行则复用 `old_score`，跳过子agent 复跑。
- 维度级缓存（更细）：每轮复评后，results.tsv 的 `dimension` 列记本轮改动的维度名；下一轮对比上轮同 commit 的 per-dimension 分，**只重跑被改动维度**，其余维度直接沿用上轮分，不全量重读。
  ```bash
  # 按表头名定位列（不硬编码列序，TSV 列顺序变动也不错位），取上轮同 skill 的改动维度
  # $SKILL_DIR / $DARWIN_DIR 来自 locate.sh（变量契约见 SKILL.md），本文件不自己定义；
  # 两个都判空再用——basename "" 返回空串，$h["skill"]=="" 永不匹配，缓存会**静默失效**，
  # 「省 60%+ 子agent 调用」变成一句空话且没有任何报错。
  # 两列都按表头解析。原写法真正的 bug 是 $SKILL 从未定义（不是 s= 的位置——
  # `awk 'prog' s=val file` 里 s=val 是操作数赋值，读 file 前就生效，那样写本身没错）。
  # 必须 if/else：写成 `A && B || { PREV_DIMS=; }` 的话下面的 awk 照样跑并覆盖回来，
  # 打印了「全量复评」却又用了缓存，提示与行为不一致。
  if [ -z "$SKILL_DIR" ] || [ ! -s "$DARWIN_DIR/results.tsv" ]; then
    PREV_DIMS=; echo "缓存不可用，本轮全量复评"
  else
    # 必须同时按 commit 过滤：只按 skill 过滤再 tail -3，取到的可能是几十轮前旧 commit 的维度，
    # 那些维度早被改过了，沿用旧分等于跳过该复评的复评。
    C=$(git -C "$SKILL_DIR" rev-parse --short HEAD)
    PREV_DIMS=$(awk -F'\t' -v s="$(basename "$SKILL_DIR")" -v c="$C" \
      'NR==1{for(i=1;i<=NF;i++)h[$i]=i; if(!h["dimension"]||!h["skill"]||!h["commit"]){print "表头缺列">"/dev/stderr"; exit 1} next}
       $h["skill"]==s && $h["commit"]==c{print $h["dimension"]}' "$DARWIN_DIR/results.tsv" | tail -3)
  fi
  ```
- 自优化（darwin 改自己）时尤其有效：每轮只复评「本轮改动涉及的维度」，未动维度沿用上轮分数，省 60%+ 子agent 调用。

## §4 子agent 输出上限（防内存挤占）
- 每个子agent 返回 JSON 限长：`output_summary` ≤200 字、`reason` ≤30 字、`blockers` ≤5 条；超长截断。
- 超时 300s 强制杀，不挂起主流程。

## §5 临时目录与 OOM 防护
- 截图 / 中间产物统一放 `$OUT_DIR`（darwin-out/），用后即弃，不堆在 skill 目录。
- 大文件（>5MB）不全量读入内存：用流 / 分块或只取头部；图表用 `matplotlib Agg` 后端避免 X 显示。
- 同机子agent 总并发 ≤6，防内存互相挤占触发 OOM。
- 截图进程限内存：`node --max-old-space-size=512 scripts/screenshot.mjs ...`，防大卡片撑爆堆。
- 单 skill 子agent 数封顶 9（3 prompt × 3 组），超出砍 prompt 数（见 SKILL.md 子agent调用规格）。

## §6 git / IO 浅操作
- 定位用 `find -maxdepth 4`（兜底 8），不递归全盘。
- 单提交 / 轮（`git commit -q`），不 `clone` 全量历史；`git revert --no-edit` 而非 `reset --hard`。
- 模板 / 截图脚本懒加载：仅 Phase 3 才读 `templates/`、跑 `screenshot.mjs`。

## §7 --fast 低风道路径（可选）
- 用户要更快且可接受略低置信：把 `full_test` 降级为 `dry_run`（干跑推演），跳过截图，只出 `report.md`。**同机总 ≤6 是 OOM 硬上限，`--fast` 也不许突破**——提速靠少起子agent（dry_run 本就不起实测组），不靠多起。
- 仅当明确说「快点 / 先出结果」时走；默认仍 `full_test`。

---

## §8 低频运维异常（从 SKILL.md 主干分流至此）

`SKILL.md`「异常与边界条件」只留高频项，下面这些低频运维异常照此处理：

| 场景 | 触发条件 | 处理动作 |
|---|---|---|
| results.tsv 缺失 | 文件不存在 | 新建并写 9 列表头（含 `eval_mode`） |
| results.tsv 损坏 | 列数不匹配 / 非 TSV | 备份为 `.bak.YYYYMMDD-HHMM` 后重建，并告知用户 |
| 分支已存在 | `git checkout -b` 失败 | 名末尾加 `-2` / `-3`；第 3 次仍冲突：autopilot 复用现有分支并在报告注明 |
| 磁盘满 / 追加失败 | `>> results.tsv` 非 0 退出 | 先 `df -h .`；改写到 `/tmp/results.tsv.part`，并在报告顶部标红「日志未落盘，路径见此」，**不吞错** |
| 测试集已存在 | `$DARWIN_DIR/tests/$SKILL_NAME.json` 已有 | interactive 问「复用 / 重写 / 追加」；autopilot 默认复用并在报告注明 |
| 测试集落错位置 | 旧版遗留 `$SKILL_DIR/test-prompts.json` | 迁到 `$DARWIN_DIR/tests/$SKILL_NAME.json`，原文件在报告「需人工确认」里列出待用户删，**别自己 rm**（安全边界 2） |
| 分数精度漂移 | 浮点比较 | 一律保留 1 位小数，改进须**严格 >** 旧分，不靠四舍五入凑 |
| 子agent 返回非法 JSON | 连续 3 次解析失败 | 停重试，该维按干跑自评并标 `dry_run`，报告注明可信度低 |
| 探索性重写反而更差 | Phase 2.5 复评分 ≤ 重写前 | `git checkout <snapshot> -- SKILL.md` 覆盖回滚，记 `status=revert` |
| 卡片字段替换无效 | sed 后 PNG 里仍是占位符 | 字段名不在模板中（静默失败）——回到「成果卡片生成」①先 grep 再 sed |

---

## §9 批量成本控制分档（从 SKILL.md 主干分流至此）

范围 > 8 个 skill 时强制启用。全套评估每个 skill 要 2–3 次子agent 调用，二十个即六十次。

| 范围 | 维度 1–7（结构 + 架构） | 维度 8（实测） | 进入优化循环的 |
|---|---|---|---|
| ≤ 8 个 | 全部 | 全部 `full_test` | 全部 |
| 9–20 个 | 全部（静态分析便宜） | 基线最低的 5 个跑 `full_test`，其余 `dry_run` | 最低的 5 个 |
| > 20 个 | 全部 | 只对最低的 5 个 `full_test` | 最低的 5 个，其余只出报告 |

被降级的 skill 在 `results.tsv` 记 `eval_mode=dry_run`，Phase 3 报告单列「未深度优化」一节。**宁可少改几个改到位。**

---

## §10 主干触顶时的精简顺序

**先算清上限**（约束 4 的 `CAP` 片段，每次开工现算，别沿用文档里写死的旧数）。**本算法现已落盘成 `scripts/capgate.sh`**：主干体积门禁直接 `sh "$CG" "$SKILL_DIR"` 按退出码分流（§19-b 同款外移），下面的片段是**口径说明**也是 capgate.sh 的对照基准——改一方必须同步另一方，否则门禁与文档再次分裂（§10 末）。

```bash
# ① `log` 与 `show` 的 path 口径**正好相反**（两边都实测过，写反了不报错、只给错数）：
#    `log` 的 pathspec 相对 **cwd**（已 -C 到 skill 目录）→ 写纯 `SKILL.md`；写 REL 恒匹配不到，
#      FIRST 取空 → 下一行 show 失败 → CAP 退地板，红线永不触发（无声失效）。
#    `show` 的 `rev:path` 相对 **仓库根** → 写 REL；写纯文件名在子目录必
#      `fatal: path 'x/y/SKILL.md' exists, but not 'SKILL.md'`。
# ② 基准是「SKILL.md **首次被加入**的那个 commit」（--diff-filter=A），不是仓库根提交——
#    根提交里往往还没有这个文件。
REL="$(git -C "$SKILL_DIR" rev-parse --show-prefix)SKILL.md"
FIRST=$(git -C "$SKILL_DIR" log --diff-filter=A --format=%H -- SKILL.md | tail -1)
O=$(git -C "$SKILL_DIR" show "$FIRST:$REL" 2>/dev/null | wc -c)
# ③ 取空必须 **fail-closed**：退成「当前大小当基准」会让 CAP 跟着当前体积一起涨，
#    红线永远追不上当前值，等于把护栏关掉还不告诉你。停下来人工确认基准才对。
[ "${O:-0}" -gt 0 ] || { echo "✗ 取不到首版字节数 → 本轮不提交，先人工确认基准（勿用当前大小顶替）"; O=0; }
# 系数分档不靠人肉记：LOCATE_SELF 由 locate.sh 导出，=1 即 darwin 改自己，走元 skill 档
if [ "${LOCATE_SELF:-0}" = 1 ]; then NUM=2; DEN=1; FLOOR=12288; else NUM=3; DEN=2; FLOOR=6144; fi
CAP=$(( O*NUM/DEN > FLOOR ? O*NUM/DEN : FLOOR ))
echo "原始 $O  档位 $NUM/$DEN(地板 $FLOOR)  上限 $CAP  红线 $((CAP*95/100))  当前 $(wc -c < "$SKILL_DIR/SKILL.md")"
```

`wc -c SKILL.md` 逼近上限时，按性价比从高到低动刀：

1. **查阅型细节外移**到资源文件、主干留一行指针（收益最大，通常单次 500–2000B）
2. **同一规则在多处复述的**，只留一处 + 交叉引用（顺带消除两处走样风险）
3. **长 bullet 列表改表格**（同样信息少 20–30% 字节，还更好扫）
4. **无消费方的死变量、无执行价值的 `echo` 块**直接删
5. **长句改紧凑句**（最后才用，收益小且伤可读性）

**不许动**：Phase 流程、rubric 口径、keep/revert 规则、并发派发规格、安全边界、异常表高频项。宁可外移十处，不许删一条判定规则。

## §11 资源缺失降级表（Phase 0 引导器 `LOCATE_MISS` 的处置）

Phase 0 的 `locate.sh --bootstrap` 会探活全部配套资源，把缺失项写进 `LOCATE_MISS`。**每个缺失项按下表当场降级，不硬跑、不静默引用不存在的路径。**

| 缺 | 降级动作 |
|---|---|
| `workbuddy-cookbook.md` | `INJECT_WB=0`，只查韧性四项 |
| `templates/` 或 `card.md` | 不出卡片，只出 `report.md` |
| `scripts/screenshot.mjs` | 留 `card.html`，报告注明「截图待手动执行」 |
| `node(runtime)` | 同上——脚本在位但没有 node 运行时，等价于没有截图能力；交付段改推 `card.html` 路径，别再等 `card.png` |
| `performance.md` | 用默认阈值：并发 ≤2 / 同机总 ≤6 / 早退 ≥3 |
| `scripts/locate.sh` | 手写 `find` 退路（**必须显式判空**）+ 手动建分支与 9 列表头 |
| `eval.md` | 维度 8 转 `dry_run`；追加 results.tsv 按 9 列顺序手写 |
| `playbook.md` | 只用 P0/P1 处方、禁 Phase 2.5；提案 JSON 按 `dim/loc/old/new/why/delta` 六字段构造，`delta` 取 1–3 |
| `parallel.md` | 强制串行，单 skill 上限 3 轮 |
| `resilience.md` | 口头自检四项，同分决胜序 ②→③→④→① |
| `assets/` | 纯文字讲解，不贴图 |
| `tests/$SKILL_NAME.json` | 现场设计 2–3 条，Phase 0.5 照常 |

---

### 「原始字节数」= 首版 commit，不是当前大小

「原始」指该 skill **首版 commit** 的 `wc -c`（约束 4 与元 skill 例外条款的共同基准）。算式与命令的**可执行真身在 `scripts/capgate.sh`**（主干只 `sh "$CG" …` 调用，不内联），本节的片段是它的口径对照——**两处必须同步**：改了 capgate.sh 的算法，这里的说明也要跟着改，反之亦然（曾因「主干内联一份 + §10 又一份」两处走样，门禁用的旧数、文档写的新数）。

> **踩过的坑**：曾有一组写死的固定值（原始 18429→红线 35015）留在正文里，而本仓首版实为 **34795 B**（真红线 66110）。于是在离真实上限一半的地方就触发了「拒绝提交、先精简」，连续多轮把本该讲清的内容压成电报体。**沿用旧数的代价不是超限，是无谓自残**——所以每次进 Phase 0 都现算，看到文档里任何写死的字节数都当过期数据。

## §12 results.tsv 三条硬性约束的成因（从 SKILL.md 主干分流至此）

主干只列约束，理由在这里。三条都不是洁癖，是**实测踩出来的静默失效**。

**① `flock` 与「锁旁挂文件」**：裸 `>>` 只对 ≤4KB 的写保证原子，长 `note` 一超就写出交错半行，
而这份账本是 `BEST_SCORE`／收敛计数／排除表的**唯一数据源**，坏一行就全线偏。锁必须加在
`.results.lock` 上而不是 tsv 自身：回填走 `awk > tmp && mv`，`mv` 会**换掉 inode**，
锁跟着旧 inode 走，等于没锁——两个子agent 会同时以为自己持锁。

**② 账本必须始终 untracked ＝ 棘轮的存活条件**：Step 6a 规定「提交后立刻写 pending 行」，
于是每次走到 Step 5 时账本**必然是脏的**。只要它是**已跟踪**文件，`git revert` 就会以
`error: Your local changes to the following files would be overwritten by merge: results.tsv`
中止（本仓实测复现）。后果不是报错退出，而是：`status` 已经写成 `revert`、改动却还留在 HEAD 上
——**账实不符，且从此每一轮 revert 都失败**，棘轮静默退化成「只进不退」，还会一路涨分给你看。
历史上被误 commit 过**一次**就永久落进这个状态，所以要在 Phase 0 主动探测纠正（`LEDGER_TRACKED`）。

**③ 为什么不用排除式 pathspec**：`git add -A ':!results.tsv' ':!.results.lock'` 有两个坑。
一是它按**仓库根**解析，skill 在子目录时 `':!results.tsv'` 匹配的是根下那个（通常不存在），
账本照样被提交——正好制造出 ② 的状态；二是它与「只 add 列出的文件」是两套心智模型，
同一份文档里并存，必然有一处被读错。`playbook.md` 的重写快照就曾用 `git add -A`，
本仓账本被跟踪的病根就是它。

---

## §13 表头断言为什么必须配一道独立前置门（四条铁律的实测成因）

主干 `§results.tsv 格式` 只列铁律，成因与反例在这里。四条都不是推演，是在本仓 shell 里跑出来的。

### 铁律③：管道会把 `exit 2` 吃干净

```bash
AWK_HDR='NR==1{for(i=1;i<=NF;i++)h[$i]=i
  if(!h["skill"]||!h["status"]||!h["dimension"]){print "FATAL">"/dev/stderr"; exit 2} next}'
PEND=$(awk -F'\t' "$AWK_HDR"'$h["status"]=="pending"' bad.tsv 2>/dev/null | grep -c . || true)
# 实测输出：PEND=0        ← 断言写了，但一次都没触发过
```

三层叠加，每层各吞一半：`2>/dev/null` 吞掉 FATAL 文本（人看不见）、`| grep -c .` 让 `$?`
变成 **grep** 的退出码（awk 的 2 传不出来）、`|| true` 再把万一漏网的非零抹平。结果是
「加了断言」纯属错觉，而它防的正是这种静默返零——防御措施自己变成了被防御的对象。

**正确写法**：让 awk 自己数，不接管道、不吞 stderr，用 `||` 接住退出码。

```bash
PEND=$(awk -F'\t' "$AWK_HDR"'$h["status"]=="pending"{c++} END{print c+0}' bad.tsv) || PEND=-1
case "$PEND" in ''|*[!0-9-]*) PEND=-1 ;; esac    # 多行/空/怪输出一律降级，不放能冒充 0 的值出去
```

`head -1 file | awk '…'` 这种**awk 站在管道最后一环**的形态是安全的：管道退出码取自最后一环。

### 铁律④：`|| echo 0` 会产生两行

`exit 2` 会**先跳进 END**，END 里的 `print c+0` 已经打了一个 `0`，`|| echo 0` 再补一个：

```bash
STREAK=$(awk … 'END{print c+0}' bad.tsv 2>/dev/null || echo 0)
printf 'FAIL_STREAK=%s\n' "$STREAK"
# 实测输出两行：  FAIL_STREAK=0
#                0
```

上层 `eval "$(bash locate.sh …)"` 执行到裸的第二行 → `0: command not found`，整个 bootstrap
炸在一个「兜底」上。所以失败要覆盖**变量**（`|| VAR=-1`），绝不能往 **stdout** 追加东西——
这个脚本的 stdout 是给 `eval` 吃的，不是给人看的。

### 铁律②：前置门校验的列集必须 ⊇ 后面要读的列

前置门写成 `head -1 … | grep -q '^timestamp\tcommit\tskill\t'`（只验前三列）时：

```
表头 = timestamp\tcommit\tskill\told_score\tnew_score      ← 被截断成 5 列
→ grep 前缀匹配成功 → LEDGER_OK=1 → 放行
→ 第 6 段 AWK_HDR 因缺 status/dimension 触发 exit 2 → 被铁律③那三层吞掉
→ 实测 PENDING_N=0    ← -1 机制在最像样的一类损坏面前原地退化
```

**但也别矫枉过正搞整行全等比对**：那会把列序钉死，将来加第 10 列直接把工具锁死
（fail-closed 到不可用同样是坏）。正解是**列名集合包含**——既允许列序变动和扩列，
又保证「后面 awk 要读的每一列都真的在」：

```bash
LEDGER_OK=1
head -1 "$LEDGER" | awk -F'\t' '{for(i=1;i<=NF;i++)h[$i]=1}
  END{n=split("timestamp commit skill old_score new_score status dimension note eval_mode",k," ")
      for(j=1;j<=n;j++) if(!h[k[j]]) exit 2}' || LEDGER_OK=0
```

四场景实测：截断 5 列→拦、无表头→拦、9 列**乱序**→放行且读数正确、扩到 10 列→放行。

### 铁律①：键集要按本段实际读的列取，不是抄一份固定三键

`AWK_HDR` 是三处扫描的公共前缀，断言取三处的**并集**；但 `playbook.md` 的 `BEST_SCORE`
只读 `skill/new_score`，照抄 `dimension` 会让一份合法的旧账本被误判为损坏。反过来，
Step 1 排除表读 `dimension` 却只断言 `skill/status`，缺列时静默给出空排除表，
已 revert 过的维度下一轮又被挑中——两个方向的错都发生过。

### 段序：注释约束不住重构，用语句锁

`LEDGER_OK`/`AWK_HDR` 必须物理位于使用它们的段之前。只写注释的话，一次重构就可能把
`LEDGER_OK` 挪到后面 → 未定义 → `[ "$LEDGER_OK" = 1 ]` 恒假 → 三个计数恒 `-1` →
工具被自己的门禁锁死，且报错信息指向「表头不对」这个错方向。用一行参数展开锁住：

```bash
: "${LEDGER_OK:?4a 表头前置门必须物理位于第 6 段之前}"
: "${AWK_HDR:?4b 公共前缀必须物理位于第 6 段之前}"
```

---

## §14 BASE_REF 兜底为什么必须是「分叉点」且要剔三类候选

`BASE_REF` 是「否决全部」的唯一还原点。它取错的表现极其隐蔽：`git checkout <ref> -- path`
永远成功，`commit` 也永远成功，于是**无论撤多了还是撤少了，你都会向用户报「已全部回滚」**。
这是本方法论里最坏的一类失败——错了还宣称成功。三个具体坑：

**坑一：退到「SKILL.md 首次加入的 commit」。** 曾经的兜底写法是
`git log --diff-filter=A --format=%H -- SKILL.md | tail -1`。那个 commit 是这个 skill **诞生**
的时刻，用户在 darwin 介入之前几个月的所有修改都排在它之后。拿它当还原点，「否决本次优化」
会把别人的全部工作一起抹掉。定义上也不成立：上表写的是「切分支之前的 HEAD」，不是「文件出生点」。

**坑二：候选里留着别的 auto-opt/ 分支。** darwin 每次跑都建一条 `auto-opt/<skill>/<时间戳>`。
如果兜底只排除**当前**分支（`grep -vx "$BRANCH"`），上几轮遗留的 auto-opt 分支就会被
`head -1` 选中，`merge-base HEAD <上一轮的 auto-opt>` 落在**那些 darwin commit 之后**，
于是「否决全部」只撤回到上一轮优化结束处，前面几轮的改动原样留着。

**坑三：只按前缀剔而不剔自己。** 改成 `grep -v '^auto-opt/'` 修好了坑二，却把「排除当前分支」
这道保险丢了。分支命名一旦不走 `auto-opt/` 约定（用户自定义前缀、脚本改名、续跑接的是旧命名），
`$BRANCH` 自己就留在候选里且很可能是 `head -1` → `merge-base HEAD HEAD` = HEAD →
`BASE_REF=HEAD` → 什么都没撤，报告写「已全部回滚」。两条 grep 串起来才是完整的：

```bash
CAND=$(git -C "$REPO_ROOT" for-each-ref --format='%(refname:short)' refs/heads/ \
       | grep -v '^auto-opt/' | grep -vFx "$BRANCH")
```

**取空之后。** 单分支仓、孤儿分支、无共同祖先时 `merge-base` 会失败，`rev-parse --short ""`
的报错被 `2>/dev/null` 吞掉，`BASE_REF` 停在空串。此时**必须停手改人工**，而这句话要落成
语句而不是注释——`[ -n "$BASE_REF" ] && git checkout …` 里的前半段才是真正在拦的那一半。

---

## §15 收敛阈值 `CONVERGE_N` 为什么要随轮数缩放、地板为什么是 3

`CONVERGE_N = max(3, MAX_ROUNDS/5)`（整数除；30 轮→6、10 轮→3、3 轮→3）。

**为什么缩放。** 阈值写死成常数（比如恒等于 2）时，用户说「优化 30 轮」，第 2 轮一撞壁
就判收敛收工——用户要的 30 轮里只跑了 2 轮，等于没跑。爬山本来就有平台期：连续两轮拿不
到分，可能只是这两次挑的维度不巧，不代表这座山到顶了。轮数预算越大，愿意付出的探索成本
就越高，容忍的连败长度也该同比放大。除以 5 是经验值：留出 80% 的预算给正常爬升，最后
20% 用来确认「真的到顶了」。

**为什么地板取 3 不取 2。** 取 2 的话，autopilot 的默认预算是 10 轮，`10/5=2`，阈值就是
2——两次失手立刻收工，正是上一段反对的那种早退，规则会自己打自己。取 3 之后：

| MAX_ROUNDS | MAX_ROUNDS/5 | CONVERGE_N | 含义 |
|---|---|---|---|
| 3（interactive 默认） | 0 | 3 | 阈值=总轮数＝全败才停，等价于耗尽轮数，不会早退 |
| 10（autopilot 默认） | 2 | 3 | 三次失手才停，给平台期留了一次翻盘 |
| 30（用户显式） | 6 | 6 | 连败 6 轮才停 |

3 轮模式下阈值等于总轮数看着像「这条规则失效了」，其实恰好合理：一共就 3 轮，任何小于 3
的阈值都会让它变成 1–2 轮的短跑。

**只有 `revert`/`user_revert` 计连败。** `error`（没能测）和 `pending`（还没测）都不计。
把它们算进去等于「测都没测就判到顶了」——子 agent 起不来、429 退避、配对材料超长降级失
败，这些是**评估通道**的故障，不是**改进空间**耗尽的证据。混淆这两者会让一次网络抖动直
接终结整轮优化。同理，连败计数在一次 `keep` 之后必须清零，不能累计到收工。

## §16 Phase 0 门禁与体积门禁的五处实测成因（从 SKILL.md 主干分流至此）

这五条都不是风格偏好，是本仓实测能复现的失效。主干只留一行指针，成因写在这里。

### §16-a 为什么 `-1` 哨兵不能用 `case "$A|$B|$C" in *-1*)` 判

子串通配匹配的是**字符**不是**数值**。`PENDING_N=21` 拼出来的串是 `21|3|0`，里面并没有
`-1`，看着安全；可 `ROUNDS_DONE=11 FAIL_STREAK=0 PENDING_N=-1` 之外，`31|-10|2` 这类根本
不存在的值一旦出现也会命中，而真正致命的是反向：locate.sh 若把某个计数导成空串，
`|| *-1*` 完全不命中，空值一路放行进 Phase 1，`round=""` 让 `while [ "$round" -lt ... ]`
直接语法错退出，看上去像「跑完了」。

正确写法是**逐个变量按非负整数校验**，把「空」「负」「非数字」一网打尽：

```bash
for v in "${PENDING_N:--1}" "${ROUNDS_DONE:--1}" "${FAIL_STREAK:--1}"; do
  case "$v" in ''|*[!0-9]*) BOOTSTRAP_OK=0 ;; esac
done
```

`${VAR:--1}` 的默认值把「变量压根没导出」也折进同一条判据。`*[!0-9]*` 一并拒掉 `-1`、
`abc`、`1.5`、` 3`（带空格）。注意 `-1` 的语义是「**没能查**」，与 `0`（「查过了，没有」）
是两回事：把 `-1` 当 `0` 用，门禁就从关卡变成通行证——账本表头一坏，`PENDING_N` 静默返
0，未回填的 pending 行被判为「没有待办」，上一轮的改动就此永久失去复评。

### §16-b 契约变量为空时为什么要整段跳过，而不是带着空值往下走

`.gitignore` 追加那段写的是 `>> "$DARWIN_DIR/.gitignore"`。`DARWIN_DIR` 为空时它展开成
`>> "/.gitignore"`——**真的会在根目录建文件并写入**，root 身份下不报任何错。同理
`git -C "$REPO_ROOT"` 在 `REPO_ROOT` 为空时 `-C ""` 被当作「不切目录」，于是所有 git 写
操作落到当前 cwd 所在的仓库上；cwd 若已漂到别的仓库，就是**对着无关仓库 commit**。

所以判空必须在**任何使用点之前**，而且是「跳过整段 + 置 `BOOTSTRAP_OK=0`」，不是「给个
默认值继续」。给默认值等于把定位失败伪装成定位成功。

### §16-c 门禁判定为什么必须落盘，且路径为什么写死 `$HOME`

**各 Phase 的代码块不在同一个 shell 会话里。** Phase 0 结束、Bash 调用返回，进程就没了，
`BOOTSTRAP_OK` 随之蒸发。只在 Phase 0 里算一遍而不落盘，这个变量**没有任何消费者**——写
了五条判据、拦截逻辑一应俱全，实际效果等于零。本仓 grep 全文确认过：曾经整整多轮，
`BOOTSTRAP_OK` 被赋值 8 次、被读取 0 次。有门禁不设防，比没门禁更坏，因为它会让人以为
这里已经安全了。

落盘 + 消费两端都要有：

```bash
# Phase 0 末行
printf '%s\n' "$BOOTSTRAP_OK" > "$HOME/.darwin-gate"
# Phase 1 首行
[ "$(cat "$HOME/.darwin-gate" 2>/dev/null)" = 1 ] \
  || { echo "✗ Phase 0 门禁未过（或没跑过）→ 回 Phase 0"; exit 1; }
```

路径**写死 `$HOME`，不能用 `$DARWIN_DIR`**：`DARWIN_DIR` 为空恰恰是这道门禁要拦的情形之
一（§16-b），拿它当门禁自己的存放路径，等于把锁挂在要锁的那扇门上。`cat` 读不到文件时
输出空串、比较不等于 `1`，天然 fail-closed——「没跑过 Phase 0」和「Phase 0 没过」处置相同。

### §16-d 体积门禁的 CAP 基准取空时为什么会「红线永远追不上」

CAP 以**首版**大小为基准。首版靠这句取：

```bash
FIRST=$(git -C "$SKILL_DIR" log --diff-filter=A --format=%H -- SKILL.md | tail -1)
```

浅克隆、文件被 `git mv` 过、或 `--show-prefix` 口径不对，都会让 `FIRST` 取空。而
`git show ":$REL"`（冒号后无 commit）**不报错**，它读的是**索引**里的版本——也就是当前
大小。于是 `O == N`，`CAP = O×2`，`RED = CAP×0.95 = N×1.9`，条件 `N >= RED` 永远为假：
**文件涨到多大都过门禁**，CAP 跟着体积同步膨胀，红线在前面匀速逃跑。这是典型的静默失效，
没有报错、没有告警，只有 skill 一路胖到 judge 读不完。

修法是判空 fail-closed，把 `O=0` 交给已有的 `-le 0` 分支拦住：

```bash
if [ -z "$FIRST" ]; then O=0; else O=$(git -C "$SKILL_DIR" show "$FIRST:$REL" | wc -c); fi
```

顺带删掉 `O=${O:-0}` 这类兜底——它在 `git show` 成功返回索引大小时压根不触发，是死代码，
只提供「已经处理过了」的错觉。

### §16-e 体积门禁「出路①就地精简」为什么必须落盘计数

出路①要求「最多精简 2 次，仍压不下来就走出路②放弃本轮」。这个 2 次的计数如果放在 shell
变量里，就永远数不到 2：精简动作本身是 **Edit 工具调用**，回到 Bash 重跑门禁块时已是**新
进程**，计数从 1 重新开始——`T` 恒等于 1，恒 `-le 2`，出路②永远走不到，agent 在「精简→
重算→还是超→精简」里无界空转，一轮跑到天荒地老。**这段计数逻辑现已随门禁整体外移进 `scripts/capgate.sh`**：计数落盘 `$HOME/.darwin-shrink.$SKILL_NAME`（按 skill 分文件，§18-f），过门禁即清、出路②也清，计数与分流全在脚本里按退出码（0 过／1 出路①／2 出路②）对外。主干只剩三行调用（详见 §19-b）。

```bash
# capgate.sh 内部等价片段（与主干调用一一对应，勿在主干另写第二份）：
T=$(cat "$HOME/.darwin-shrink.$SKILL_NAME" 2>/dev/null || echo 0); T=$((T+1))
printf '%s\n' "$T" > "$HOME/.darwin-shrink.$SKILL_NAME"
```

配套两条：**过了门禁要 `rm -f` 清掉计数**，否则上一轮的次数漏到下一轮，第一次精简就被判
超限；**走出路②时也要清**，否则下一轮开局即出路②。另外出路①**不能写 `continue`**——
`continue` 是出路②的专属出口（它要作废本轮、写 error 行）。两条出路共用一个出口的话，
①刚精简完就被 `continue` 弹出本轮，精简结果留在工作树里漂到下一轮，正是「一个 commit 装
两处改动」那个归因错乱的老问题。

最后，这类「写在注释里的处置」要特别警惕：出路①一度只以注释形式存在（`# ① 就地精简…`），
读起来一应俱全，执行时一行都不跑。**门禁的每条出路都必须是可执行语句**，注释只解释为什么。

## §17 Step 3「提交环节」四道门的失效样本（从 SKILL.md 主干分流至此）

主干只留可执行语句 + 一行指针，四道门为什么长这样写在这里。

### §17-a 资产集合：`ASSETS` 为什么不是单个 SKILL.md，又为什么不能 `add -A`

铁律「单一可编辑资产」的准确含义是**一次只动一处逻辑**，常被误读成「只准碰 SKILL.md」。
真实情况是：把长论证外移到 `performance.md`、把读账本的代码改进 `scripts/locate.sh`，都是
**同一处改动的组成部分**。它们必须与 SKILL.md 进同一个 commit——分开提交的话，Step 5 的
`git revert HEAD` 只撤回其中一半，主干里刚写下的 `见 performance.md §17` 指针当场悬空，
指向一个已被撤销的章节；而账本记录的是「这一轮 revert 了」，没人会再回头看另一半还留着。

反方向的错误是 `git add -A` / `git add .`：会把 `results.tsv`（账本）和 `darwin-out/`（报
告与卡片）一并提交。账本一旦进了版本控制，Step 5 的 revert 就会连同账本一起回滚——**棘轮
记录自己被棘轮撤销**，上一轮的评分历史凭空消失。自优化时尤其致命，因为那时账本记的正是
本次运行自己的成绩单。

所以写成显式集合：

```bash
ASSETS="$SKILL_DIR/SKILL.md"      # 本轮动过的资源文件在这里逐个追加绝对路径
git -C "$REPO_ROOT" add -- $ASSETS
```

`$ASSETS` 展开处**故意不加引号**——需要词分割成多个 pathspec。代价是路径里不能有空格；
darwin 的目录布局由 locate.sh 保证，这个代价可以接受，但改路径策略时要记得这条约束。
`--` 分隔符不能省：文件名以 `-` 开头时会被当成选项。

### §17-b 占位符自检：只列特征串一定漏，要补形态判据

第一版把「别留占位符」写成注释，然后自己留了一个真的占位符提交上去——注释约束不了执行。
第二版做成 `case` 自检，匹配模板里的特征串（`方案的一句话`、`改了什么＋为什么`）。看着够
用，实际一试就漏：agent 常常「改一半」，把模板文字换成 `<改了体积门禁>`——**特征串一个都
不命中，尖括号还在**，照样提交进 git log。

补两条**与具体文字无关的形态判据**：

```bash
[ "${#SUMMARY}" -ge 12 ] || BAD=1            # 真摘要「改了什么＋为什么」不可能短于 12 字符
case "$SUMMARY" in "<"*">") BAD=1 ;; esac    # 整串被尖括号包住＝仍是模板形态
```

反过来，匹配式**不能**用 `*"<"*|*"{"*` 这种宽字符类。本 skill 的真实摘要几乎必然写到
`${VAR:-}`、`<repo>`、`$(...)`，宽匹配会把合法摘要判成占位符——白扣一轮预算，还把改动晾
在工作树里等着被下一轮混提交。**误杀比漏杀贵**：漏杀只是 message 难看，误杀会破坏棘轮。

命中后**必须先 `git checkout -- $ASSETS` 清场再 `continue`**。理由与体积门禁出路②一字不
差：改动留在工作树里，下一轮 add 会把两处改动打进同一个 commit。新加的门自己制造它本要防
的那个坑，是这一带最容易犯的错。

### §17-c commit message 必须 `-F -` 走 stdin，不能 `-m "…$SUMMARY…"`

```bash
git commit -qm "optimize $SKILL_NAME: $SUMMARY"     # ✗
printf 'optimize %s: %s\n' "$SKILL_NAME" "$SUMMARY" | git commit -qF -   # ✓
```

双引号内的 `$(...)` 和反引号**会被 shell 真正执行**。摘要是 agent 自己生成的自然语言，写
出「改了 `$(date)` 那段的判据」这种句子完全正常——于是 `date` 被执行，输出嵌进 message；
换成更不巧的内容就是任意命令执行。同一个双引号还有第二个洞：摘要里出现 `"` 会提前闭合引
号，后半段被 shell 当成新命令解析。

`-F -` 把 message 当**字节流**读，两个问题一起消掉。`printf '%s'` 而非 `echo`：`echo` 对
`-n`、`-e` 和反斜杠的处理在不同 shell 下不一致。

### §17-d 提交必须有失败分支

`add && commit` 这条链断在任何一环都是静默的：pre-commit hook 拒绝、`nothing to commit`
（改动等价于空，比如只改了空白）、磁盘满、GPG 签名失败。链一断，**「本轮没有产生新
commit」这个事实就没有任何人知道**——Step 4 照常派 judge 评估（评的是 HEAD，也就是上一轮
的成果），Step 5 拿到一个虚假的 Δ，Step 6b 按一个不存在的 sha 回填账本，整轮账目错位，而
且错位会一直传递下去。

```bash
if git -C "$REPO_ROOT" add -- $ASSETS \
   && printf 'optimize %s: %s\n' "$SKILL_NAME" "$SUMMARY" | git -C "$REPO_ROOT" commit -qF -
then :; else
  echo "✗ 提交失败 → 撤回工作树、本轮记 status=error（commit 列填当前 HEAD 短 sha）"
  git -C "$REPO_ROOT" checkout -- $ASSETS; continue
fi
```

记 `error` 不记 `revert`：这是**提交通道**故障，不是改进方向错，不该计进连败（同 §15 的
「只有 revert/user_revert 计连败」）。

### §17-e 「否决全部」：`read </dev/tty` 在非交互下恒 EOF

确认闸的本意是「跨会话回滚太危险，autopilot 也必须人工点头」。实现成
`read -r a </dev/tty || a=""` 之后，效果变成了：autopilot、CI、管道执行下 `/dev/tty` 读不
到东西，`a` 恒空，`OK_ALL` 恒 0，**非交互模式下用户永远撤不掉**。一道闸退化成一堵墙。

正确做法是按模式分流：只有 `interactive` 真读；其余模式不替用户猜，判为未确认，同时**打印
可以直接复制执行的人工还原命令**，把决定权交回去，而不是假装问过了。

配套的 `else` 分支同样不能省。`checkout … && commit …` 这条链，路径不匹配或遇上
`nothing to commit` 都会静默断在中途，而流程照样往下走、报告照样写「已全部回滚」。**错了
还宣称成功**是这份 skill 里反复出现、也最该消灭的一类失败。所以还原后必须显式二分：成功
打印还原点，失败打印「未生效」并要求把实情写进账本 `note` 列。

## §18 R252-R261 修复的成因（从 SKILL.md 主干分流至此）

### §18-a `darwin-out/` 必须写进 **$SKILL_DIR** 的 .gitignore，不是 $DARWIN_DIR
产物落在 `$SKILL_DIR/darwin-out/`。只有当 `$SKILL_DIR` 是 `$DARWIN_DIR` 的祖先目录时，`$DARWIN_DIR/.gitignore` 里的 `darwin-out/` 才生效；两者不是祖孙关系（优化「别人家的 skill」时 `$SKILL_DIR` 在 `/workspace/xxx`、账本在 `~/.darwin`）那条 ignore 完全无效。后果：Phase 3 生成 `report.md`/`card.png` 后 `git status --porcelain` 永不为空 → Step 3 把「工作树脏」误判成「skill 污染了工作树」→ 触发还原/revert，把刚 keep 的成果撤掉。修法：命中 `$SKILL_DIR` 非空就往 `$SKILL_DIR/.gitignore` 追加 `darwin-out/`（与账本纠正分开写，互不连累）。

### §18-b 门禁与体积计数必须**按 skill 分文件**
`$HOME/.darwin-gate` / `$HOME/.darwin-shrink` 是全局单文件时是多 skill 批量并发的共享变量：skill A 算出门禁未过（写 `0`），skill B 跑完写 `1`，A 在 Phase 1 读到 `1` 照样放行——陈旧通行证比没有通行证危险。同理体积精简计数 `T` 被另一个 skill 的 `2` 冲掉 → 出路②永远不触发。修法：文件名带 `$SKILL_NAME`（`$HOME/.darwin-gate.$SKILL_NAME`），且每个块**开头先 `rm -f` 旧门禁再算新的**——否则本块崩在半路留个 `1`，下次 Phase 0 崩了仍被放行。

### §18-c 门禁判定不能和「合并判据」写进同一个分支
Phase 0 把若干判据用 `case … ;; *)` 合并，门禁的 `BOOTSTRAP_OK=0` 若只落在某个分支里、而「跳过门禁」走的是另一个分支，就出现「判定说没过、但没拿 CACHED 之类后续变量」——下一步自然无从起步、门禁形同虚设。每条判据都要**真的落成语句**收进 `BOOTSTRAP_OK`，正文不复述。

### §18-d 出路①的 `exit 1` 是命门
体积门禁现由 `scripts/capgate.sh` 按退出码分流：capgate 返回 `1` 即出路①。主干接到 `1` 必须 `exit 1` 拦住本次 Bash 调用，`fi` 之后紧接着就是 `ASSETS=` / `git add` / `commit`——只 `echo "去精简"` 不 `exit`，超限文件照样进仓，门禁在①这条路上完全不生效，正是最该反对的「echo 一句然后照常执行」。这个 `exit 1` 只结束**本次 Bash 调用**（改完重跑本块即恢复），不是放弃本轮，`N_FOCUS` 不退、不写账、不扣 round。

### §18-e `ASSETS` 必须是**数组**，不是靠无引号词分割的字符串
写成 `ASSETS="a b"` 再 `git add -- $ASSETS`：`①` 路径含空格被拆成两段不存在的 pathspec，每轮都 `fatal: pathspec ... did not match`，极难定位；`②` **zsh 默认不对未引号变量做词分割**（bash 才分），`git add -- $ASSETS` 把整个字符串当一个 pathspec → 当场 fatal（实测复现）。修法：`ASSETS=(...)` 数组，`git add -- "${ASSETS[@]}"` / `checkout -- "${ASSETS[@]}"` 显式展开。

### §18-f `SUMMARY` 用**单引号**赋值
双引号在**赋值那一刻**就执行 `$(…)` / 反引号——真摘要写「改了 `$(date)` 那段」会当场执行；`-F -` 走 stdin 只保护 commit message 那一步，堵不住上游这一刀。单引号让真值延迟到 `commit -F -` 才解释。

### §18-g 「否决全部」的还原范围**不能用 $ASSETS**
`$ASSETS` 只在 Step 3 那个块里赋值，而「否决全部」几乎总是另一次会话 / 另一次 Bash 调用 → 必空 → `git checkout <ref> --` 没有 pathspec，变成还原**整棵工作树**（连 locate.sh、playbook.md 一起撤）；即便侥幸有值也只含最后一轮动过的文件。修法：还原范围固定写 `"$SKILL_DIR"`（整个被优化 skill 目录），跨会话也稳定。

## §19 账本追加器为什么必须**落盘成脚本**（apx.sh），而不是 bash 函数

### §19-a 根因：bash 函数不跨代码块继承，"每块内联一遍"是伪解
SKILL.md 里的每个 ```bash 块，执行时都是**独立的一次 Bash 调用**，不共享函数表、不共享变量。R262-R271 那一批曾把 `apx()`/`HS()` 从靠后的「results.tsv 格式」段**内联到 Phase 1 块开头**，自认为"定义与调用同块、零断链"——但三个调用点（Step 1 表头坏 / 体积门禁出路② / 提交失败）其实都在 **Phase 2 的循环块**里，与 Phase 1 块隔着一次 Bash 调用。结果：定义搬了家，调用点照样 `apx: command not found`，账本照样零写入。该批双向盲评 Δ 只有 +3.25（门槛 5.0），被棘轮当场否决——**这是本 skill 自身第一次被自己的双条件规则拦下，值得留档**。

教训有两层：
1. **"内联到调用块"这条修法本身不成立**：调用点有 N 个、分散在 N 个块里，就得内联 N 遍；漏一个就等于没修，而且每多一遍就多一份体积和一处不同步风险。
2. **判定"同块"必须数 ```` ``` ```` 围栏，不能靠行号距离**。291 行的定义和 355 行的调用看着只隔 60 行，中间却夹着围栏——肉眼"看起来在一起"正是这个 bug 最能骗过复核的地方。

### §19-b 解法：`scripts/apx.sh` —— 随 skill 分发的真脚本，全流程 `sh "$AX" …` 调用
把追加器**落盘成一个真文件**，跨块、跨会话、跨子agent 全都在；只有一份定义，改一处即全局生效；调用处只剩一行 `sh "$AX" ...`，比每块内联省体积。

**它的最终归宿是 `scripts/apx.sh`，不是运行时生成的临时文件。** 这条口径经过两次修正：①最早 `AX` 在这里写成"由 locate.sh 契约导出"，主干却写"Phase 0 生成、各块自取"，两套说法并存，照哪套做都可能落空；②随后统一成"Phase 0 用加引号 heredoc 现生成"——能跑，但仍有三处不划算：那段 heredoc 占掉主干 2.4KB（元 skill 最紧张的资源）、脚本正文没法被 `sh -n` 直接检查、还得记住"heredoc 必须加引号，否则 `$1`/`$(date)` 在写文件那一刻就被展开成把时间戳写死的残废脚本"这种纯属自找的坑。

现在它和 `locate.sh` 并列躺在 `scripts/` 下：**资源文件不计入体积上限**，主干只剩两行（拼路径 + `[ -s "$AX" ]` 探活），静态检查与单测都天经地义。缺失即 `BOOTSTRAP_OK=0`，且**这段必须排在门禁落盘之前**——否则通行证已经写成 1，再置 0 没有任何消费者（这个顺序 bug 在改造过程中当场犯过一次，值得记住：凡是会改 `BOOTSTRAP_OK` 的判据，一律排在 `printf … > "$GATE"` 上面）。locate.sh 的资源探活清单同步加了 `scripts/apx.sh`，让"缺它"在 Phase 0 就以 `LOCATE_MISS` 报出来，而不是等第一次记账才炸。

**追加与回填同住一个脚本**：`sh "$AX" --fill <commit> <old> <new> <status> <note>` 走同一把 `flock`、同一套 `SKILL_NAME` 校验，按 `commit + skill + status==pending` 三条件定位、原地改写（`awk` 出 `.tmp` 再 `mv`，未命中即 `exit 3` → 报错退出且**账本原样不动、不留 `.tmp`**）。分成两个脚本、或让 6b 用手写 `sed -i`，都不行：锁不同源会在并发批量下互相覆盖；`sed -i` 则无法只改「本 skill 本 sha 的 pending 行」——同一 sha 下别的 skill 的 pending 会被一并误改（此条已用双 skill 同 commit 的用例实测拦住）。

### §19-c apx.sh 必须自带的四道校验
1. **`SKILL_NAME` 非空即 fatal**：为空会往 skill 列写空串，多个 skill 共用一本总账时，空 skill 行既不属于任何 skill、又会被 `$h["skill"]==s` 全部过滤掉——改动在 git 里、统计上查无此账，且**不报错**。
2. **`eval_mode` 必须落在 5 枚举内**：不在枚举内的行会被下游统计整行排除。此前的修法是在**调用处**兜底 `${EVAL_MODE:-batch_paired}`，那是**猜**——真实模式若是 `single`，这一猜就把它错归类进 batch。正确做法是在 apx.sh 里校验，不合法就 fatal，让调用者去把变量设对。
3. **追加前补行尾换行**：上一条记录若没有行尾换行（截断恢复、手工编辑、上次写盘中断都会留下这种文件），`>>` 会把新行**粘在上一行尾部**，拼成一条 NF=17 的畸形记录。下游 awk 按列取值时整行错列，`status` 列读到的是上一行的 note 尾巴。**这是实测踩到的**：R252-R261 回填后账本出现过一条 NF=17 行，两批记录粘连，直到全表 NF 扫描才发现。加一句 `[ "$(tail -c1 "$L" | wc -l)" -eq 0 ] && printf '\n' >> "$L"` 即根治。
4. **写失败即 `exit 1` 并报警**：磁盘满 / 只读挂载 / 锁不可用时静默返回，会让调用方以为已落账，继续往下跑——账实不符从这里开始向后传递。

### §19-d 连败链在 batch_paired 下**必须按 commit 去重计数**
`FAIL_STREAK` 的语义是"连续多少**次尝试**没能改进"，用来判收敛。batch_paired 一次提交会写 N 行（N＝本批焦点维度数），若从账本尾部**按行**倒数连续 revert，一次批量失败就直接记成 N 连败——N=10 而 `CONVERGE_N=6` 时，**第一次失败就误判收敛停机**，剩余轮次预算全部作废。正确读法：倒数时按 `commit` 列去重，同一 sha 的连续 revert 行只算 1。这条同样是实测踩出来的，静态审阅时两个 judge 都没看出来。


## §20 results.tsv 五列的取值语义与读法（从 SKILL.md 主干分流至此）

主干只保留「9 列定义 + `apx.sh` 用法 + 三条硬性约束 + 读账本四铁律」，每一列的**取值枚举、归一写法、三态区分、批量与连败链、pending 补不回来的出口**在此展开。

- `dimension` 只取 **`d1`–`d10`**（可带后缀如 `d3 边界条件覆盖`）。**读时必须归一**：`d=$h["dimension"]; if(match(d,/d[0-9]+/)) d=substr(d,RSTART,RLENGTH)`——只定值域不归一等于没定。这一列是排除表与「已尝试维度集合」的**唯一键**，写法一漂移同一维就被数成三个。`error` 行同样要填（空 `dimension` 另有含义，见下）。
- `status` 只取：`baseline`（Phase 1 首行）/`keep`/`revert`/`user_revert`（用户否决）/`error`（**未能评估**）/`pending`（已提交、等复评回填）。三态别混：`pending`＝等着测（被 `PENDING_N` 门禁催）、`error`＝没能测（不催、不计连败）、`revert`＝测了没涨（计连败、进排除表）。
  - `error` 有两种范围，**看同一行的 `dimension` 区分**：为空＝定位失败/资源不可用，**整个 skill 中止**跳下一个；非空＝仅**这一轮**没能测（如早退），**循环继续**。
- `eval_mode` 只取 5 个：`full_test`(子agent实测)/`paired_blind`(同次配对盲评)/`batch_paired`(多轮合一次配对)/`paired_diff`(超长降级，**两侧对称摘录**后配对，`eval.md` §七——别理解成"一侧给 diff")/`dry_run`(推演)。枚举外的值＝该行被下游统计整行排除，`apx.sh` 已当场拦（账本历史仍留着 34 行这样的孤儿，§19-c）。
  - `batch_paired`＝**一次改多轮、合并成一次复评**（自优化最常见）：该批**每一轮各记一行**，`old_score`/`new_score` 都填这次配对的同一对分数，`note` 注明批次。一批只记一行会丢维度归因。
  - **连败链在 `batch_paired` 下必须按 `commit` 去重数**：一批失败会写 N 行 revert，按行倒数就是「一次失败＝N 连败」，N≥`CONVERGE_N` 时**第一次失败就误判收敛停机**、余下轮预算全废（§19-d 实测）。同一 sha 的连续 revert 只算 1。
- `pending` 行**必须在本次收工前回填**分数与终态；`BEST_SCORE`/收敛计数一律跳过非数值行。
  - **补不回来时的出口**（否则 `PENDING_N>0` 门禁把整个 skill 卡死）：改前版还在（`commit^` 可取）就补跑配对；**已不可得**（分支被删、commit 被 gc、崩在提交前）→ 该行改 `status=error`、`dimension` 照填、`note` 写「基线不可得」，**不计连败、不进排除表**，照常开新轮。门禁问的是「有没有账没结」，`error` 即合法结账——**不许**为清门禁把没测过的行写成 `keep`/`revert`。


## §21 环境变量与"最后一公里"：改动落了地，账却没落地

§19 把追加器落成了脚本，但**脚本能被调用**和**脚本能跑通**是两回事。R272-R281 的双向盲评里，两个 judge 各自独立地把矛头指向同一处：apx.sh 写得再稳，主干**没把它跑得起来的前提交代清楚**。三条前提缺一，账本就是零写入。

### §21-a `export`：`sh "$AX"` 是子进程，只赋值它一个字都读不到
`DARWIN_DIR=xxx` 只写进当前 shell 的变量表；`sh "$AX" …` 起的是**子进程**，只继承 `export` 过的部分。apx.sh 开头 `: "${DARWIN_DIR:?…}"` 于是当场 `exit 2`——父块只看到一行 stderr，`sh` 的非零退出还常被 `||` 之外的写法吞掉，**账本零写入而流程照常往下走**，等到收工核账才发现这一整批改动查无此账。

根治点选在 **locate.sh 的输出**上：调用方一律 `eval "$(bash locate.sh …)"`，把 `printf 'DARWIN_DIR=%q\n…'` 改成 `printf 'export DARWIN_DIR=%q\n…'`，一处改、全流程受益。**不要**指望每个代码块自己记得补 `export`——那正是 §19-a "内联到调用块"的老毛病：调用点有 N 个，漏一个就退回原样。主干 Phase 1 仍留一行 `export DARWIN_DIR SKILL_NAME` 兜底，覆盖"手填了 SKILL_NAME 没走 eval"的场景。

### §19-e 体积门禁是 §19-a 教训的**延伸应用**：同样外移成 `scripts/capgate.sh`
R282-R291 之前，体积门禁是一段 ~30 行内联 bash（现算 `CAP/RED`、判 `N>=RED`、`$HOME/.darwin-shrink` 计数、两条出路分流），藏在 Phase 2 块里。它和 §19-a 的 apx 是**同一类病**：① 内联段大、占 SKILL.md 体积（触顶时反而更难压下来）；② 逻辑只此一份但调用现场跨块、漏 export 就静默跑偏；③ 没法独立 `sh -n` 与沙盒单测。修法完全对称——把整段门禁落盘成 `capgate.sh`，主干只留三行：`sh "$CG" "$SKILL_DIR"; CG_RC=$?` 按 `0/1/2` 分流（过／出路①`exit 1`／出路②`checkout`+记`error`+`continue`）。capgate 内部自己管 `CAP/RED/硬线` 现算、`SKILL_NAME` 分文件计数、`O` 取空 fail-closed、`flock` 不需要（只本进程写计数）。**关键修正**：capgate 的硬线不是裸红线 `RED`，而是 `红线×0.95=62804`（余量相对红线须 ≥5%），否则会像初版那样在 `N=64061` 误报 OK（§16-e/§21 的同类「沙盒掩盖真 bug」）；边界用含式 `<=`，余量正好 5%（N=62804）放行。

### §21-b Step 6b 只有散文，`pending` 就永远补不回来
Step 6 的两段式写入里，6a（追加 `pending`）早就有语句，6b（回填分数与终态）却只有一句"拿到分数后回填同一批行"。后果是一条闭合的死路：6a 每轮都写 `pending` → 6b 没有可执行语句、autopilot 下必被跳过 → `PENDING_N` 只增不减 → 下一轮开工门禁 `PENDING_N>0` 当场卡死，而改动**已经在 git 里**。散文和语句在这里的差别不是风格，是**能不能跑**。

修法不是在主干堆一段 `awk`（体积大、与 6a 不同锁），而是把回填做成 apx.sh 的 `--fill` 子命令，主干只留一行调用。**判据**：凡是"必须发生才能保持账实相符"的动作，一律落成可复制的语句；凡是"agent 需要自己判断"的部分，才写散文。

### §21-c `EVAL_MODE` 被四处引用、零处赋值
`grep -n EVAL_MODE SKILL.md` 曾经的结果是：apx.sh 的枚举校验用它、三处 `error` 记账传它——**没有任何一行给它赋过值**。空串必然落在 5 枚举之外，apx.sh 当场 fatal，于是那三处"本轮作废"的记账一条也写不进：账本上看不到失败，只看到一段莫名的空白。

这暴露出上一批的一个连带错误：R262-R271 曾在调用处兜底 `${EVAL_MODE:-batch_paired}`，被 R272-R281 以"别在调用处猜"为由删掉——删得对，但**只删不补**，把一个"猜错的值"换成了"没有值"。正确做法是两件事一起做：apx.sh 里校验（不合法就 fatal），**同时**把变量写进全局契约表并在每个记账块开头显式赋值。删掉一个坏兜底而不给出好来源，是纯粹的退步。

### §21-d 元教训：沙盒实测**必须复现调用现场**，否则测得越顺越危险
R272-R281 曾把 apx.sh 的 6 个场景全部沙盒实跑通过，还因此认定"这次不是静态检查、可靠"。但那次测试是这么起的：`export DARWIN_DIR=… SKILL_NAME=…` 然后直接 `sh apx.sh …`——**测试环境自己把 `export` 和合法 `eval_mode` 都补齐了**，恰好绕开主干真正缺的三样东西。脚本本身没问题，问题在主干；而测试只测了脚本。

所以实测的边界要划在**调用现场**而不是被调用者身上：验 apx.sh 时，环境必须**照 SKILL.md 正文的原样**准备（正文没写 `export` 就别 `export`，正文没给 `EVAL_MODE` 就传空），让缺失当场暴露。本批新增的用例 T6 正是 `env -u DARWIN_DIR sh apx.sh …`，一跑就复现了 `exit 2`。测试的价值不在于跑绿，在于**能不能红**。
