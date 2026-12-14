# 持久知识层（wiki.md）— 优化任何 skill 的理论根基之一
（借鉴 WikiSkill, arXiv:2608.27454, Google：经验 → 知识 → 技能三层）

**适用：darwin 优化的任何目标 skill（自优化只是目标之一）**。
核心不对称（论文最精妙一笔）：**技能是易错的假设（可回滚），知识是沉淀的资产（永不回滚）**——
revert 撤掉的是改动，不是教训。失败提案的记录也必须留下，防止下一轮重蹈覆辙。

## 理论根基：论文四角色 ↔ darwin 工序映射（对任何目标成立）

| WikiSkill 角色 | 论文职责 | darwin 落点 |
|---|---|---|
| Inference Agent | 按技能＋wiki 执行任务 | Phase 1/2 改稿与评审循环 |
| Skill Proposer | 查 wiki 后提改进案 | Step 2 提案（先读三页，禁无差异重提） |
| Wiki Maintainer | 执行后把经验沉淀回 wiki | Step 5.5 沉淀；>30 节时的压缩子agent |
| Gating & Rollback | 验证提案、回滚坏案，wiki 不回滚 | Step 5 棘轮（keep/revert）＋Step 6 记账 |

换目标 skill 只换执行对象，四角色结构不变——这就是「优化任何 skill」的理论操作系统。

## 三页结构（`$DARWIN_DIR/wiki/<skill>/`，与 results.tsv 同规**必须 untracked**）

| 页 | 内容 | 谁写 | 谁读 |
|---|---|---|---|
| `patterns.md` | 失败模式页：踩过的坑＋根因＋规避规则，一模式一节 | Step 5.5（revert/error 后） | Step 2 提案前 |
| `strategies.md` | 成功策略页：哪类改动稳定涨分、涨在哪维、涨了多少 | Step 5.5（keep 后） | Step 2 提案前 |
| `impact.md` | 提案审计轨迹：每条提案（**含被拒的**）一行＝轮次/焦点维/一句话/结论/原因 | Step 5.5（全部） | Step 2 提案前 |

## 初始化（Phase 1 基线块内执行，任何目标都做）

```bash
mkdir -p "$DARWIN_DIR/wiki/$SKILL_NAME" && touch "$DARWIN_DIR/wiki/$SKILL_NAME/"{patterns,strategies,impact}.md
```

空骨架即可，页随用随长。配套的 `state-<skill>.json` 由 Phase 1 同一步 `sh "$ST" init` 建（见 `state.md`）。

三页与 state 文件均 untracked，已由仓库 `.gitignore` 机械兜底（`wiki/`、`state-*.json`），不只靠口头声明。

## 接入四点（缺一即退化回「散落洞察」）

1. **Step 2 提案前必读**：`impact.md` 末 10 行＋`patterns.md` 节标题索引；提案须写明
   「与已否决提案 N 同方向，但差异在…」或「全新方向」。**同方向无差异重提＝禁止**
   （论文 §2.7 案例闭环：第 0 轮被拒的抽象提案，正是靠拒绝记录才让第 1 轮提案变得可执行）
2. **Step 5.5 维基沉淀（主 agent 直接写，不派子agent——知识沉淀不是评分，无独立性要求）**：
   keep → `strategies.md` 追加一节；revert → `patterns.md` 追加一节（**必须含根因**：
   judge 为什么不买账，引用 blockers 具体项）；error/pending → 只记 `impact.md` 一行
3. **Phase 2.5 探索性重写前必读**：`patterns.md` 就是局部最优陷阱地图，重写方案须逐节对答
   （每条陷阱写一句「本次如何避开」）
4. **续跑免疫**：wiki 不依赖会话上下文，重启天然免恢复；账本管分数链，wiki 管为什么

## 跨 skill 复用（优化 B 时可引 A 的 wiki）

优化目标 B 前，可检索其他 skill wiki 的 `[通用]` 条目择优引用——**只引 `[通用]`，禁引 `[特异]`**；
引前核对 B 的环境是否满足条目前提。darwin-skill 自身的 wiki 是最常被引的通用策略源。

## 可迁移性警告（论文 Table 2 结论：通用程序性知识可转移，特异 workaround 负迁移）

策略页每节带标签：`[通用]`＝程序性知识（可跨 skill/客户端复用）／`[特异]`＝环境绑定 workaround
（只对本 skill 当前环境有效）。**只有 `[通用]` 条目允许被别处引用**；把 `[特异]` 条目
（如「必须单行命令」「必须某客户端专有工具」）搬进更强的执行环境＝论文实测负迁移
（SpreadSheet 50.5%→18.1%）。维度 9 的「孤立片段」负向档同样适用于把通用能力写死成特异 workaround。

## 压缩维护（任一页 >30 节时；Phase 3 收工前检查一次）

派子agent做 Wiki Maintainer：合并重复模式、`[特异]` 降权归档、提炼 ≤10 行索引置顶。
压缩只动 wiki、不动技能与账本；压缩前后各在 `impact.md` 记一行（前/后节计数），可审计可回查。
Phase 3 报告第 3 段列本次新增的 `[通用]` 条目清单，供后续目标 skill 复用。
