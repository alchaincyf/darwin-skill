#!/bin/sh
# 追加: sh apx.sh <commit> <old> <new> <status> <dimension> <note> <eval_mode>；空值传 ''
# 回填: sh apx.sh --fill <commit> <old> <new> <status> <note>   ← 改该 commit 名下所有 pending 行
set -u; : "${DARWIN_DIR:?apx: DARWIN_DIR 未设（父块只赋值没 export？子进程读不到）}"
[ -n "${SKILL_NAME:-}" ] || { echo "✗ apx: SKILL_NAME 空 → 会写空 skill 列，总账里查无此账" >&2; exit 1; }
L="$DARWIN_DIR/results.tsv"; K="$DARWIN_DIR/.results.lock"
if [ "${1:-}" = --fill ]; then    # Step 6b：pending → keep/revert/error，补 old/new/note
  shift
  [ -n "${1:-}" ] || { echo "✗ apx --fill: commit 空 → 定位不到本批 pending 行" >&2; exit 1; }
  # 状态-证据耦合（unlazy 钩子）：keep/revert 是 judge 判定出来的状态，必须带数值型 new_score
  # （n+0==n 与 ledger.sh lastnum 同口径，挡空串/带单位脏值）。勾了却没证据＝自报完成，比 pending
  # 更糟 → 写入口直接拒。error 允许空分（评估自身失败）、user_revert 是人否决，两者放行
  case "${4:-}" in keep|revert)
    awk -v n="${3:-}" 'BEGIN{exit !(n!="" && n+0==n)}' || {
      echo "✗ apx --fill: status=$4 但 new_score='${3:-}' 非数值 → 状态转换必须带证据；先跑 Step 5 拿分再回填（评不出来就记 error）" >&2; exit 1; } ;;
  esac
  P='NR==1{print;next} $2==c&&$3==s&&$6=="pending"{$4=o;$5=n;$6=st;$8=nt;f++} {print} END{if(!f) exit 3}'
  flock "$K" sh -c 'awk -F"\t" -v OFS="\t" -v c="$2" -v s="$3" -v o="$4" -v n="$5" -v st="$6" \
      -v nt="$7" "$8" "$1" > "$1.tmp" && mv "$1.tmp" "$1"' \
    _ "$L" "$1" "$SKILL_NAME" "${2:-}" "${3:-}" "${4:-}" "${5:-}" "$P" \
    || { rm -f "$L.tmp"
         echo "✗ apx --fill 未命中 pending 行（commit=$1）或写失败 → PENDING_N 仍>0，别开新轮：先查 6a 当时是否真写了 pending、commit 短 sha 是否同一套" >&2; exit 1; }
  exit 0
fi
case "${7:-}" in full_test|paired_blind|batch_paired|paired_diff|dry_run) : ;;   # 枚举与本文§results.tsv同源
  *) echo "✗ apx: eval_mode='${7:-}' 不在 5 枚举内 → 该行必被下游统计整行排除（账本实测已有34行这样的孤儿：paired/blind/field_test/final_retest）。去把 EVAL_MODE 设对，别在调用处猜默认值" >&2; exit 1 ;; esac
R=$(printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s' "$(date -u +%FT%TZ)" "$1" "$SKILL_NAME" "$2" "$3" "$4" "$5" "$6" "$7")
flock "$K" sh -c '
  # 上条若无行尾换行(截断恢复/手工编辑留下的)，>> 会把两行粘成 NF=17，下游整行错列——实测踩过
  [ -s "$1" ] && [ "$(tail -c1 "$1" | wc -l)" -eq 0 ] && printf "\n" >> "$1"
  printf "%s\n" "$2" >> "$1"' _ "$L" "$R" \
  || { echo "✗ apx 写账本失败（磁盘满/只读/锁不可用）→ 账实不符，停手别往下跑" >&2; exit 1; }
