#!/bin/sh
# BASE_REF 兜底求值器：打印「darwin 介入前的 HEAD」短 sha，供「否决全部」当还原点。
#   sh baseref.sh <REPO_ROOT> <BRANCH>      # BRANCH＝本次 darwin 建的分支名，eval-only 下可为空
# 退出码：0 且 stdout 有值＝可用；1＝求不出（单分支仓/无共同祖先）→ **停手改人工，别拿空串跑 checkout**
set -u
R="${1:?baseref: 缺 REPO_ROOT}"; B="${2:-}"
# 分叉点而不是「SKILL.md 首次加入的 commit」。三个坑殊途同归——撤多或撤少却照报「已全部回滚」：
#   ① 退到文件首次加入的 commit（把用户自己的历史也撤了）
#   ② 只剔当前那条 auto-opt 分支（上次续跑留下的 auto-opt/* 仍在候选里，分叉点算到自己身上）
#   ③ 漏掉 grep -vFx "$BRANCH"（同上，且本分支恒等于 HEAD → merge-base 就是 HEAD → 什么都不撤）
# 成因见 performance.md §14
CAND=$(git -C "$R" for-each-ref --format='%(refname:short)' refs/heads/ \
       | grep -v '^auto-opt/' | { [ -n "$B" ] && grep -vFx "$B" || cat; })
UP=$(printf '%s\n' "$CAND" | grep -Ex 'master|main' | head -1)   # 优先主干
UP=${UP:-$(printf '%s\n' "$CAND" | head -1)}                     # 没有主干就退任一非 darwin 分支
[ -n "$UP" ] || { echo "✗ baseref: 没有可用的上游分支（单分支仓？）→ 停手改人工" >&2; exit 1; }
MB=$(git -C "$R" merge-base HEAD "$UP" 2>/dev/null) \
  || { echo "✗ baseref: HEAD 与 $UP 无共同祖先 → 停手改人工" >&2; exit 1; }
git -C "$R" rev-parse --short "$MB" 2>/dev/null \
  || { echo "✗ baseref: merge-base 解析失败" >&2; exit 1; }
