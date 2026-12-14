#!/bin/sh
# results.tsv **唯一读取口**（写口是同目录 apx.sh，两者对称）。落成真脚本而非主干内联 awk 的理由：
# 主干每处只留一行调用、不会四处分裂，且能被 sh -n 与沙盒单测覆盖（§19-b/§21-d）。
#   sh ledger.sh excl            → 本 skill 已 revert 过的维度（d1..d10，每行一个，去重）
#   sh ledger.sh tried           → 本 skill 已尝试过的维度**数**（keep/revert/user_revert 去重计数）
#   sh ledger.sh focus           → 焦点维路由第二因子（Skill-SP：历史统计决定下一轮采样）：
#                                  按维度聚合边际收益分档 FRONTIER/COOLING/SATURATED 排序输出
#   sh ledger.sh last_new        → 本 skill 最后一条**数值型** new_score（卡片/报告取终分）
#   sh ledger.sh cached <commit> → 该 commit 上本 skill 的数值型 new_score（Phase 1 基线缓存）
#   sh ledger.sh audit           → 收尾一致性断言（unlazy 钩子）：本 skill pending=0 且全部
#                                  keep/revert 行 new_score 均为数值——状态转换必须带证据，
#                                  勾了却没证据＝自报完成，比 pending 更糟
# 退出码：0 正常；1 用法/环境错；2 表头缺列（**排除表不可信，调用方必须当场停手**，
#         别拿空表往下挑维度——已 revert 的维度会被重选，二连败提前收敛，§13）；
#         3 audit：有 pending 未回填；4 audit：keep/revert 行无数值型 new_score
# 注意：last_new/cached 取不到值时**退出码仍是 0、只输出空串**——「账本里没有」不是错误，
#       由调用方自己判空（卡片块判空 exit 1、Phase 1 判空则不走缓存），别在这里替它决定。
set -u
: "${DARWIN_DIR:?ledger: DARWIN_DIR 未设（父块只赋值没 export？子进程读不到）}"
[ -n "${SKILL_NAME:-}" ] || { echo "✗ ledger: SKILL_NAME 空 → 取到的是全表而非本 skill" >&2; exit 1; }
L="$DARWIN_DIR/results.tsv"
[ -s "$L" ] || { echo "✗ ledger: 账本不存在或为空：$L" >&2; exit 2; }

# 表头前置门必须**单独先跑**：接 `| sort -u` 会把 awk 的 exit 2 盖成管道末端的 0，
# 排除表静默变空 → 棘轮失效（§13）。五个读子命令共用，因为五个都靠表头解析列。
head -1 "$L" | awk -F'\t' '{for(i=1;i<=NF;i++)h[$i]=1}
  END{split("skill status dimension new_score commit",k," "); for(j in k) if(!h[k[j]]) exit 2}' || {
  echo "✗ ledger: 账本表头缺 skill/status/dimension/new_score/commit → 不可信" >&2; exit 2; }

# 取末条数值型 new_score；给了 commit 就再按 commit 过滤。
# `+0==` 同时挡住空串与 "76.7/120" 这类带单位的脏值（后者会让下游 bc 崩）
lastnum() {
  awk -F'\t' -v s="$SKILL_NAME" -v c="${1:-}" '
    NR==1{for(i=1;i<=NF;i++)h[$i]=i; next}
    $h["skill"]!=s{next}
    c!="" && $h["commit"]!=c{next}
    $h["new_score"]!="" && $h["new_score"]+0==$h["new_score"]{v=$h["new_score"]}
    END{print v}' "$L"
}

case "${1:-excl}" in
  last_new) lastnum ''; exit 0 ;;
  cached)   [ -n "${2:-}" ] || { echo "✗ ledger cached: 缺 commit 参数" >&2; exit 1; }
            lastnum "$2"; exit 0 ;;
  excl)  ST='^(revert|user_revert)$' ;;
  tried) ST='^(keep|revert|user_revert)$' ;;
  focus)  # 课程路由第二因子：把 Skill-SP 的「历史统计决定下一轮采样」落成只读聚合。
    # 只列账本里出现过的维度（不硬编码 d1-d10——启用集由 TARGET_CLIENT 决定，未试维度
    # 交还最弱分+tried 判）。档位：FRONTIER（最近还在涨）＞COOLING（最近 keep 的 Δ 递减
    # 或 <MIN_DELTA=0.5，涨得薄，降权不排除）＞SATURATED（最近连续 2 次 revert/user_revert，
    # 再选即三连败）。SATURATED 是 excl 全历史表的**最近窗口**细化：Phase 2.5 重写后地基
    # 换了、旧连败链不代表现状（§2.5 fail_streak 清零同理），用 focus 的最近档位复核旧维度，
    # 别拿 excl 永久排除一票否决。Δ=new-old 是**折算后绝对分差**（「每轮只改一维」约束下
    # 即本轮净效果）；多维行 Δ 记给每个被抠出的维度（与 excl/tried 同一归一口径）。
    # user_revert 允许空分：只取 status 判档，不读它的 new_score。pattern 全单行（mawk 教训）。
    awk -F'\t' -v s="$SKILL_NAME" '
      NR==1{for(i=1;i<=NF;i++)h[$i]=i; next}
      $h["skill"]==s && $h["status"]~/^(keep|revert|user_revert)$/ {
        cnt++; d=$h["dimension"]
        while(match(d,/d[0-9]+/)){
          dim=substr(d,RSTART,RLENGTH); d=substr(d,RSTART+RLENGTH)
          n[dim]++; lastseq[dim]=cnt
          lastst2[dim]=lastst1[dim]; lastst1[dim]=$h["status"]
          if($h["status"]=="keep"){
            k[dim]++; dl=$h["new_score"]-$h["old_score"]; sum[dim]+=dl
            prev2[dim]=prev1[dim]; prev1[dim]=dl
          }
        }
      }
      END{
        for(dim in n){
          g=0
          if((lastst1[dim]=="revert"||lastst1[dim]=="user_revert") && (lastst2[dim]=="revert"||lastst2[dim]=="user_revert")) g=2
          else if(lastst1[dim]=="keep" && (prev1[dim]+0<0.5 || (prev2[dim]!="" && prev1[dim]+0<prev2[dim]+0))) g=1
          a=(k[dim]?sum[dim]/k[dim]:0); l=(lastst1[dim]=="keep"?prev1[dim]+0:0)
          gname=(g==0?"FRONTIER":(g==1?"COOLING":"SATURATED"))
          printf "%d %.2f %d %s GRADE=%s n=%d keep=%d avg=%+.2f last=%+.1f sleep=%d\n", g, a, substr(dim,2)+0, dim, gname, n[dim], k[dim]+0, a, l, cnt-lastseq[dim]
        }
      }' "$L" | sort -k1,1n -k2,2nr -k3,3n | cut -d' ' -f4-
    exit 0 ;;
  audit)  # unlazy 钩子：收尾一致性断言（Phase 3 收尾必跑，失败即不许收工）
    P=$(awk -F'\t' -v s="$SKILL_NAME" 'NR==1{for(i=1;i<=NF;i++)h[$i]=i;next}
      $h["skill"]==s && $h["status"]=="pending"{c++} END{print c+0}' "$L")
    [ "$P" -eq 0 ] || { echo "✗ ledger audit: 本 skill 有 $P 条 pending 未回填 → 先走 6b 回填，PENDING_N>0 禁收工" >&2; exit 3; }
    # pattern 必须**单行**：mawk 对「&& 后换行」的跨行 pattern 会解析变形（实测把多条
    # 非目标行误判进 BAD 并 dump 原行），lastnum 式的「每行完整规则」换行才安全
    BAD=$(awk -F'\t' -v s="$SKILL_NAME" 'NR==1{for(i=1;i<=NF;i++)h[$i]=i;next} $h["skill"]==s && ($h["status"]=="keep"||$h["status"]=="revert") && ($h["new_score"]=="" || $h["new_score"]+0!=$h["new_score"]) {printf "  行%d %s new_score=[%s] commit=%s\n", NR, $h["status"], $h["new_score"], $h["commit"]}' "$L")
    [ -z "$BAD" ] || { echo "✗ ledger audit:以下 keep/revert 行无数值型 new_score（证据缺失＝自报完成,比 pending 更糟）→ 补评或把该行改 error：" >&2
                       printf '%s\n' "$BAD" >&2; exit 4; }
    echo "AUDIT_OK pending=0"; exit 0 ;;
  *) echo "✗ ledger: 用法 sh ledger.sh excl|tried|focus|last_new|cached <commit>|audit" >&2; exit 1 ;;
esac

# 维度归一：一行里可能写着 `边界条件覆盖(d3)/检查点(d4)/实测(d8)`（batch_paired 常态），
# 所以要**把整个字段里所有 d\d+ 全抠出来**，不能 match() 只取第一个——真账本 76 行里
# 多维行占一半，只取首个会让排除表漏掉第 2 起的每一维（已 revert 的维度被重选，§13）；
# 同理不归一时「d3」和「d3 边界条件覆盖」会被数成两维，「全试过」判定永远达不到。
OUT=$(awk -F'\t' -v s="$SKILL_NAME" -v st="$ST" '
  NR==1{for(i=1;i<=NF;i++)h[$i]=i; next}
  $h["skill"]==s && $h["status"]~st {
    d=$h["dimension"]
    while(match(d,/d[0-9]+/)){ print substr(d,RSTART,RLENGTH); d=substr(d,RSTART+RLENGTH) }
  }' "$L" | sort -u)

# tried 只回一个数：调用方拿它跟启用维度数（8 或 10）比，够了才算「维度全试过」
[ "${1:-excl}" = tried ] && { printf '%s\n' "$OUT" | grep -c . ; exit 0; }
printf '%s\n' "$OUT" | grep -v '^$' || true
