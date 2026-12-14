# 改进手册（策略库 + 探索性重写）

`SKILL.md` 主干只写「挑最弱维度、改一处、复评、涨留跌退」。**具体改什么、怎么改**看这里。

---

## 一、优化策略库（Step 2 挑方案时读）

每轮只做优先级最高的一条。上面的优先级压过下面的——效果类问题没解决之前，不要去修结构和排版。

| 优先级 | 症状 → 处方 |
|---|---|
| **P0 效果** | 偏离用户意图 → 删掉误导性指令；带 skill 反而比不带差 → 做减法（砍步骤而不是加说明）；输出格式不符 → 补输出模板 |
| **P1 结构** | frontmatter 缺触发词 → 中英文各补一组；没有 Phase/Step 分层 → 重组为线性流程；关键决策无确认 → 插检查点 |
| **P2 具体** | 模糊动词（"合理地""适当地"）→ 换成具体操作与参数；步骤缺输入/输出 → 补格式与路径示例；没有异常处理 → 补「X 失败则 Y」 |
| **P-并行** | workload 可拆独立单元（多待处理项/多源/多文件）→ 注入「Agent 工具单消息并发派子agent + 聚合」（cookbook 第 7 类）；写死串行 for 循环 → 改并发；批量多 skill → 各自派子agent 并发优化 |
| **P3 可读** | 过长/重复 → 拆分、表格化、去重；没有重点 → 加 TL;DR 或决策树 |

### 诊断子agent 提案 JSON 格式（Step 1.5 用）

派子agent诊断时，要求其按此 JSON 返回最弱维与改稿提案（Step 1.5 主干只留指针，格式在此单点维护）：

```json
{"dim":"维度名","loc":"行号/段落","old":"原句","new":"新句","why":"对应rubric哪条","delta":1-3}
```

- `dim`：Rubric 维度名（如「边界条件覆盖」「实测表现」）
- `loc`：行号或段落定位，必须能精确落到文件
- `old`/`new`：原文与改后文，`new` 必须可执行、不引入占位符
- `why`：对应 rubric 哪条评分标准
- `delta`：预期涨分 1–3（整数，别虚报）

### 常见反模式（看到就直接判低分并改掉）

| 反模式 | 为什么坏 | 改成 |
|---|---|---|
| 只有 `echo` 的 shell 块 | 无执行价值，纯占篇幅 | 删掉，或改成祈使句指令 |
| 占位符写成 `VAR=<某某>` | 粘进 shell 会被当重定向报错 | 给可执行的默认值或取值命令 |
| 同一规则在三处复述 | 改一处忘两处，必然走样 | 留一处 + 交叉引用 |
| 声明「开工先做 X」但 X 写在文末 | agent 顺序读，到时候看不到 | 把 X 挪到声明它的位置 |
| 引用了目录里不存在的文件 | 静默失败 | `test -f` 探活 + 明确降级 |
| 目录里有文件但全文零引用 | 死资源 | 要么接线，要么删 |

---

## 二、Phase 2.5：探索性重写（需授权）

**触发**：连续 2 个 skill 都因 `fail_streak≥2` 收敛，且总分未见提升——说明微调已到局部最优，得「先拆后建」。

```bash
# 快照只 add 目标文件：`git add -A` 会把 results.tsv 一并跟踪，此后每次 revert 都因
# 「账本是已跟踪的脏文件」而中止（SKILL.md §results.tsv 格式，实测），棘轮当场报废
git -C "$REPO_ROOT" add "$SKILL_DIR/SKILL.md" \
  && git -C "$REPO_ROOT" commit -qm "pre-rewrite snapshot" 2>/dev/null   # 先落快照，否则无处可回
BEST=$(git -C "$REPO_ROOT" rev-parse HEAD)
# 重写前分数 = results.tsv 里【本 skill】最后一条数值型 new_score。别直接取末行：
# 末行可能是表头、或并发下属于别的 skill，取到 "new_score" 字面量喂 bc 会崩。
# 按表头解析（全仓统一口径）：写死 $3/$5 在列序变动后只会静默取空，而不报错
BEST_SCORE=$(awk -F'\t' -v s="$SKILL_NAME" \
  'NR==1{for(i=1;i<=NF;i++)h[$i]=i
        if(!h["skill"]||!h["new_score"]){print "FATAL: results.tsv 缺表头行">"/dev/stderr"; exit 2} next}
   $h["skill"]==s && $h["new_score"]!="" && $h["new_score"]+0==$h["new_score"] {v=$h["new_score"]}
   END{print v}' "$DARWIN_DIR/results.tsv")   # 断言不可省：无表头时 h[] 用数据行建索引，
#   过滤恒假 → BEST_SCORE 静默退回 BASE_SCORE，重写判定拿一个偏低的基准去比，必然误判「涨了」
BEST_SCORE=${BEST_SCORE:-$BASE_SCORE}    # 还没有历史行就退回基线分
# 从头重写 SKILL.md（重组结构与表达，不是微调），跑复评得 NEW_SCORE
if [ "$(echo "$NEW_SCORE > $BEST_SCORE" | bc -l)" = 1 ]; then
  git -C "$REPO_ROOT" add "$SKILL_DIR/SKILL.md" \
    && git -C "$REPO_ROOT" commit -qm "rewrite: $BEST_SCORE→$NEW_SCORE"   # 涨分才保留（-qam 会带上账本，别用）
else
  git -C "$REPO_ROOT" checkout "$BEST" -- "$SKILL_DIR/SKILL.md" \
    && git -C "$REPO_ROOT" commit -qm "revert rewrite ($NEW_SCORE≤$BEST_SCORE)"
fi
```

`git reset --soft $(git rev-parse HEAD)` 是**空操作**、回不到重写前，务必用上面的 `checkout <snapshot> -- SKILL.md`。

**授权**：interactive 须先征得用户同意；autopilot **默认不执行**，列入报告的「建议下次人工确认后再做」。

**重写不是重来**：核心用途、Phase 骨架、rubric 口径必须保留，动的是组织方式与表达密度。重写后若三轮内仍不涨分，回滚并判定该 skill 已到能力上限。

---

## 三、autopilot 检查点降级对照

`MODE=autopilot` 时检查点不阻塞，按下表取默认动作，并把「原本要问什么、选了什么、为什么」记进 results.tsv 的 note 与最终报告：

| 原检查点 | autopilot 下的默认动作 |
|---|---|
| Phase 0.5 测试 prompt 确认 | 自己设计，直接写入 test-prompts.json，报告里附全文 |
| Phase 1 基线评分确认 | 直接进入优化循环，评分卡写进报告 |
| 每个 skill 优化完的确认 | 记录 diff 摘要，继续下一个 |
| Phase 2.5 探索性重写授权 | **仍需授权 → autopilot 下默认不执行**，改为在报告里列为「建议下次人工确认后再做」 |
| 不在 git 仓库时的 git init | 直接 `git init` 并说明；目录不可写才降级为 `.bak` 文件备份 |

降级只降「问不问」，不降「做不做对」：安全边界五条在 autopilot 下同样不可绕过。
