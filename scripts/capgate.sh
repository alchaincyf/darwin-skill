#!/bin/sh
# 体积门禁：现算 CAP/RED、判本轮能不能提交、管两条出路的计数。主干只留三行调用。
#   sh capgate.sh <SKILL_DIR>
# 退出码即判决（**调用方必须按码分流，别只看 stdout**）：
#   0 = 过门禁（计数已清），可以继续 add/commit
#   1 = 出路①（第 T/2 次）：agent 去精简，改完**重跑调用块**；同一轮换方案，不写账、不扣 round
#   2 = 出路②（①两次仍压不下来）：调用方撤工作树改动 + 记 error + continue
#   3 = 用法/环境错（没算成，**别当成过门禁**）
# 环境：SKILL_NAME（计数按 skill 分文件，§18-b）、LOCATE_SELF（1＝元 skill，配额翻倍）
set -u
D="${1:-}"
[ -n "$D" ] && [ -f "$D/SKILL.md" ] || { echo "✗ capgate: 用法 sh capgate.sh <SKILL_DIR>（须含 SKILL.md）" >&2; exit 3; }
[ -n "${SKILL_NAME:-}" ] || { echo "✗ capgate: SKILL_NAME 空 → 计数文件会跨 skill 串（父块只赋值没 export？）" >&2; exit 3; }

N=$(wc -c < "$D/SKILL.md")
REL="$(git -C "$D" rev-parse --show-prefix)SKILL.md"
FIRST=$(git -C "$D" log --diff-filter=A --format=%H -- SKILL.md | tail -1)
# FIRST 取空时 `git show ":$REL"` 读的是**索引**、还不报错 → O=当前大小、红线永远追不上（§16-d）
if [ -z "$FIRST" ]; then O=0; else O=$(git -C "$D" show "$FIRST:$REL" | wc -c); fi
if [ "${LOCATE_SELF:-0}" = 1 ]; then KN=2; KD=1; FLOOR=12288; else KN=3; KD=2; FLOOR=6144; fi
CAP=$(( O*KN/KD > FLOOR ? O*KN/KD : FLOOR )); RED=$(( CAP*95/100 ))
# 硬线 = 红线再砍 5% 头：余量（相对红线）须 ≥5% 才放行进门禁，否则本轮强制先腾空间。
# 元 skill：红线 66110 → 硬线 62804；普通 skill：红线×0.95 同理。相对上限算会被误判 OK（见 §16-e）。
HARD=$(( RED*95/100 ))

SH="$HOME/.darwin-shrink.$SKILL_NAME"
if [ "$O" -gt 0 ] && [ "$N" -le "$HARD" ]; then
  rm -f "$SH"                       # 过了就清计数，别把上一轮的次数漏到下一轮
  echo "OK N=$N CAP=$CAP 红线=$RED 硬线=$HARD 余量=$(( (RED-N)*100/RED ))%"; exit 0
fi

T=$(cat "$SH" 2>/dev/null || echo 0)
case "$T" in ''|*[!0-9]*) T=0 ;; esac   # 半截写入/手改脏值会让 $((T+1)) 当场报错
T=$((T+1)); printf '%s\n' "$T" > "$SH"
if [ "$T" -le 2 ]; then
  echo "✗ 体积门禁未过（O=$O N=$N 红线=$RED 硬线=$HARD）→ 出路①第 $T/2 次：先腾空间"; exit 1
fi
rm -f "$SH"
echo "✗ 体积门禁未过（O=$O N=$N 红线=$RED 硬线=$HARD）→ ①已用满 2 次，走出路②作废本轮"; exit 2
