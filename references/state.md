# 执行状态机（state.md）— 优化任何 skill 的理论根基之二
（借鉴 SKILL.state, arXiv:2608.26263：每步只喂 P＋Σ＋o）

**适用：任何目标、任何模式的多轮优化（≥2 轮即算，interactive 短跑同样默认强制）**。
长程优化若把逐轮推理全文留在会话里：上下文线性膨胀、累计 token O(T²)，
过期推理赖着不走＝上下文中毒。论文方案：**每步只喂三样**——`P`（不可变技能说明书）＋
`Σ`（结构化当前状态）＋ `o`（最新一条观察）；推理轨迹在状态补丁验证合并后**立即丢弃**。
论文实测：16.2× 省 token 且**更准**（0.94 vs 0.91）；抗噪 ≥0.97、静默漂移零恢复步。
关键不是「短」而是「结构化」——同预算控制实验：滑窗 0.18 / 压缩 0.22 / 结构化状态 0.94。

## 状态文件 `$DARWIN_DIR/state-<skill>.json`（与 results.tsv 同规**必须 untracked**，已由 `.gitignore` 兜底）

字段名跨目标不变，值随目标而变。**读写都走脚本**（`scripts/state.sh`，可 `sh -n`、原子写＋写后 `json.tool` 校验）：
轮首读＝直接 `cat`（Phase 2 轮首加载点）；轮末写＝`sh "$ST" patch k=v …`；初始化＝`sh "$ST" init`；
损坏/缺失重建＝`sh "$ST" rebuild`（退出码 3＝损坏待 rebuild）。不手写 JSON、不靠散文自觉。

```json
{
  "skill": "<目标skill真名>", "phase": "2", "round": 3, "score": 78.5,
  "focus_dim": "d4", "tried": ["d9"], "fail_streak": 1, "pending": 0,
  "mode": "interactive", "max_rounds": 3, "converge_n": 3,
  "best_commit": "a1b2c3d", "updated_at": "2026-09-05T04:05:08Z"
}
```

## 轮次上下文契约（**任何目标、任何模式的多轮优化默认强制**，不再限 autopilot 长跑）

- **每轮开工上下文**＝`P`（SKILL.md 的循环段＋Rubric 行）＋`Σ`（**轮首 `cat state-<skill>.json` 全文**，
  Phase 2 循环里有显式加载点）＋ `o`（results.tsv 末行＋最新 judge 返回摘要）。**前轮推理全文不复读**——
  要历史细节查账本或 wiki，不靠会话记忆。多轮叠加的会话只保留「状态补丁＋账本行」级别的事实
- **每轮收工**＝Step 6 账本两段写完后，调 `sh "$ST" patch …` 把 state.json 当**补丁**重写
  （只写变化字段，脚本原子落盘＋校验），随即弃置本轮推理；写完才准进下一轮
- **只信状态**：`score`/`best_commit` 只取 judge 回填后的数值；pending/error 轮**不改** `score`

## 续跑与重建（补强「检查点与续跑设计」）

- `RESUMED=1` 时以 state.json 为**权威恢复点**：round/fail_streak/tried/phase 直接取用；
  账本管分数链，state 管控制流
- state.json 缺失或非法 JSON → **`sh "$ST" rebuild` 从 results.tsv 尾部重建**（论文式「只信当前状态」）：
  `tried` 走账本 dimension 归一、`fail_streak` 走 `FAIL_STREAK`、`round` 走 `ROUNDS_DONE`、
  `score` 走 `ledger.sh last_new`——全部有账本源，脚本重建后自带 `json.tool` 校验。
  **首轮账本尚薄**：Phase 1 第 0 步已 `sh "$ST" init` 最小建 `{phase:1,round:0,…}`，不会落空
- 冲突裁决：分数类字段**账本赢**（state 只是缓存，重建即对齐）；账本没有的控制流字段
  （phase/max_rounds）state 赢

## 与现有三层机制的关系

变量契约管「跨 Bash 块」的易失变量（重取即得）；state.json 管「跨轮/跨会话」的控制流进度；
results.tsv 管「结果事实」。state.json 是唯一允许被重建的一层——它坏了丢的是缓存不是事实。
