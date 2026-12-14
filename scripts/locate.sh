#!/usr/bin/env bash
# darwin-skill 定位器 + Phase 0 引导器
# 用法：
#   eval "$(bash scripts/locate.sh <skill名>)"              # 只定位：导出 DARWIN_DIR/SKILL_DIR/SKILL_NAME/LOCATE_STATUS/LOCATE_SELF
#   eval "$(bash scripts/locate.sh <skill名> --bootstrap [MODE])"
#         # 定位 + Phase 0 步骤 3–5：建分支(eval-only 跳过) / 建 results.tsv 表头 / 资源探活
#         # 额外导出 REPO_ROOT、BRANCH、LOCATE_MISS（缺失资源列表，据此套降级规则）
#   bash scripts/locate.sh --all                            # 批量：每行一个 skill 目录
# 输出永远是可 eval 的 shell 赋值（或 --all 下的裸路径列表），人读信息一律走 stderr，不污染 eval。

set -u
say() { printf '%s\n' "$*" >&2; }   # 人读信息走 stderr
ROOTS=( "$HOME/.claude/skills" "$HOME/.codebuddy/skills" "/workspace" "/tmp" "./.claude/skills" "./skills" )

scan() {  # $1=find 表达式片段类型
  local mode="$1" name="${2:-}" r out=""
  for r in "${ROOTS[@]}"; do
    [ -d "$r" ] || continue
    if [ "$mode" = all ]; then
      out="$out$(find "$r" -maxdepth 4 -name SKILL.md 2>/dev/null | xargs -n1 dirname 2>/dev/null)
"
    else
      out="$out$(find "$r" -maxdepth 4 -path "*$name*/SKILL.md" 2>/dev/null)
"
    fi
  done
  printf '%s\n' "$out" | grep -v '^$' | sort -u
}

# darwin 自身目录 = 本脚本所在目录的父目录。**不用 find 推断**：机器上常有多份同名副本
# （~/.codebuddy/skills/ 与 /workspace/ 各一份），find|head -1 会选中与被改文件不同的那份，
# 导致「改 A 份、记账 B 份」——这是自优化时最隐蔽的一类事故。
DARWIN_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." 2>/dev/null && pwd -P)"
[ -n "$DARWIN_DIR" ] && [ -f "$DARWIN_DIR/SKILL.md" ] || DARWIN_DIR=""

if [ "${1:-}" = "--all" ]; then
  # 自身不进批量范围：优化器在批量里自优化 = 边跑边改自己的手册，行为不可复现。
  # 要自优化请显式 `locate.sh darwin-skill`（走单 skill 路径，自优化特例三条才会生效）。
  if [ -n "$DARWIN_DIR" ]; then
    scan all | grep -vxF "$DARWIN_DIR" || true
    say "（已从批量范围排除 darwin 自身 $DARWIN_DIR；自优化请单独指名）"
  else
    scan all
  fi
  exit 0
fi

SKILL_NAME="${1:-}"
[ -n "$SKILL_NAME" ] || { echo 'LOCATE_STATUS=NO_NAME'; exit 0; }

HITS="$(scan one "$SKILL_NAME")"
CNT=$(printf '%s\n' "$HITS" | grep -c . || true)

if [ "$CNT" -eq 0 ]; then
  # 扩大深度兜底再找一次。**必须带 timeout**：大 home（node_modules/缓存目录）下 maxdepth 8
  # 的全盘 find 能跑几十秒到几分钟，Phase 0 一开工就卡住，用户以为死机。
  # 超时就当没找到，走 NOT_FOUND 的正常处置分支，比无限等待强。
  HITS="$(timeout 25 find ~ /workspace -maxdepth 8 -path "*$SKILL_NAME*/SKILL.md" 2>/dev/null | sort -u || true)"
  CNT=$(printf '%s\n' "$HITS" | grep -c . || true)
  [ "$CNT" -gt 0 ] || say "深度兜底未命中（或 25s 超时）：$SKILL_NAME"
fi

case "$CNT" in
  0) SKILL_DIR=""; STATUS=NOT_FOUND ;;
  1) SKILL_DIR="$(dirname "$HITS")"; STATUS=OK ;;
  *) # 多命中消歧，顺序不可调换：
     #   ① 目标就是 darwin 自己、且本脚本所在的那一份也在命中里 → 就选它。
     #      「你用哪一份的脚本调起来的，就改哪一份」是唯一无歧义的口径；
     #      少了这条，机器上存在 /workspace 与 ~/.codebuddy 两份副本时，从副本里跑会按
     #      「路径最短」选中**另一份**，然后去那个仓库 checkout 分支、commit——
     #      正是本脚本开头声称堵死的「改 A 记 B」，在这一层又被重新打开。
     #   ② 否则优先精确同名目录 /<name>/SKILL.md；③ 再否则取路径最短的一条。
     SKILL_DIR=""
     case "$(printf '%s' "$SKILL_NAME" | tr 'A-Z' 'a-z')" in
       darwin|darwin-skill|darwen-skill|darwin.skill) SELFNAME=1 ;; *) SELFNAME=0 ;;
     esac
     if [ "$SELFNAME" = 1 ] && [ -n "$DARWIN_DIR" ] \
        && printf '%s\n' "$HITS" | grep -qxF "$DARWIN_DIR/SKILL.md"; then
       SKILL_DIR="$DARWIN_DIR"; say "多命中：目标是 darwin 自身 → 锁定本脚本所在的那一份 $DARWIN_DIR"
     fi
     if [ -z "$SKILL_DIR" ]; then
       EXACT="$(printf '%s\n' "$HITS" | grep -E "/${SKILL_NAME}/SKILL.md$" || true)"
       CHOICE="${EXACT:-$HITS}"
       SKILL_DIR="$(dirname "$(printf '%s\n' "$CHOICE" | awk '{print length, $0}' | sort -n | head -1 | cut -d' ' -f2-)")"
     fi
     STATUS=AMBIGUOUS ;;
esac

# 兜底：找不到 darwin 自身时**别落在目标 skill 目录**——总账与 tests/ 会污染被优化 skill，
# 违反安全边界 4（例外的前提是"写在 darwin 自己家里"）。落到固定私有目录：
[ -n "$DARWIN_DIR" ] || { DARWIN_DIR="${HOME}/.darwin"; mkdir -p "$DARWIN_DIR"; }
[ -n "$SKILL_DIR" ] && [ -f "$SKILL_DIR/SKILL.md" ] || STATUS=LOCATE_FAILED

# 自优化同一性：目标就是 darwin 自己时，账本必须记在【被改的那一份】里，否则改 A 记 B
SELF=0
if [ -n "$SKILL_DIR" ] && [ "$SKILL_DIR" != "$DARWIN_DIR" ] \
   && grep -qE '^name:[[:space:]]*darwin-skill' "$SKILL_DIR/SKILL.md" 2>/dev/null; then
  DARWIN_DIR="$SKILL_DIR"; SELF=1
elif [ -n "$SKILL_DIR" ] && [ "$SKILL_DIR" = "$DARWIN_DIR" ]; then
  SELF=1
fi

# 前三个**必须带 export**：apx.sh 是 `sh "$AX"` 起的**子进程**，只在父 shell 赋值它一个也读不到，
# 开头 `: "${DARWIN_DIR:?}"` 当场退出 → 账本零写入且父块只看到一行 stderr（§21-a，实测踩过）。
# 在这里 export 是唯一根治点：调用方一律 `eval "$(bash locate.sh …)"`，改这一行全流程受益，
# 不必指望每个代码块自己记得补 export（漏一个就退回老样子）。
printf 'export DARWIN_DIR=%q\nexport SKILL_DIR=%q\nexport SKILL_NAME=%q\nLOCATE_STATUS=%s\nLOCATE_SELF=%s\nLOCATE_HITS=%q\n' \
  "$DARWIN_DIR" "$SKILL_DIR" "$SKILL_NAME" "$STATUS" "$SELF" "$HITS"

# ---- Phase 0 步骤 3–5 引导（仅 --bootstrap）----------------------------------
[ "${2:-}" = "--bootstrap" ] || exit 0
if [ "$STATUS" = LOCATE_FAILED ] || [ "$STATUS" = NOT_FOUND ]; then
  say "定位失败（$STATUS），不执行引导；按 SKILL.md「定位失败的处置」走"; exit 0
fi
# MODE 不兜默认：调用方新开 Bash 会话时 $MODE 常已丢成空串，兜成 interactive 会让
# eval-only 也去建分支/落盘，直接违反「eval-only 跳过建分支」。宁可报错让调用方补齐。
MODE="${3:-}"
case "$MODE" in
  interactive|autopilot|eval-only) ;;
  *) say "⚠ --bootstrap 必须显式传 MODE（interactive|autopilot|eval-only），收到「$MODE」；不建分支不落盘"
     printf 'BOOTSTRAP_OK=0\n'; exit 0 ;;
esac

# 3. 建分支：rev-parse 必须判空再用——空值时 cd "" 退出码为 0 且原地不动，&& 链不会断，
#    分支会静默建到当前目录那个仓库去（这是最难查的一类事故）
ROOT=$(git -C "$SKILL_DIR" rev-parse --show-toplevel 2>/dev/null)
[ -n "$ROOT" ] || { git -C "$SKILL_DIR" init -q 2>/dev/null && ROOT="$SKILL_DIR" && say "非 git 仓库 → 已就地 git init"; }

# 3a. 工作区脏检查：不阻断（checkout -b 会把在途改动带到新分支，不丢东西），但必须让上层知道，
#     因为「脏」会让 Step 5 的 revert 冲突、也会诱使误用 git stash 把 results.tsv 的追加一起藏走
DIRTY=0; BASE_REF=""; LEDGER=0
if [ -n "$ROOT" ]; then
  [ -z "$(git -C "$ROOT" status --porcelain 2>/dev/null | head -1)" ] || { DIRTY=1; say "⚠ 工作区有未提交改动 → 禁用 git stash 类操作，Step3 严格只 add 目标 SKILL.md"; }
  BASE_REF="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null)"
  # 3a-2. 账本跟踪状态：results.tsv 被 git 跟踪 = 棘轮已死。Step 6a 保证每次 revert 时它都是脏的，
  #       而已跟踪的脏文件会让 git revert 直接中止（实测），于是「不涨就退回」永远执行不了。
  #       这里只**探测并报警**，纠正动作交给上层（改索引+提交属于写操作，引导器不擅自做）
  git -C "$ROOT" ls-files --error-unmatch "$DARWIN_DIR/results.tsv" >/dev/null 2>&1 && {
    LEDGER=1; say "✗ results.tsv 已被 git 跟踪 → revert 必失败，进 Phase 1 前先 rm --cached + .gitignore"; }
fi

# 3b. 续跑检测：已有同名 skill 的 auto-opt 分支就接着跑，别每次开工新拉一条把上次成果甩在孤儿分支上
BR=""; RESUMED=0
if [ -n "$ROOT" ] && [ "$MODE" != eval-only ]; then     # eval-only 只评不改，不动仓库状态
  OLD_BR="$(git -C "$ROOT" for-each-ref --sort=-committerdate --format='%(refname:short)' "refs/heads/auto-opt/$SKILL_NAME" 2>/dev/null | head -1)"
  if [ -n "$OLD_BR" ] && [ "${RESUME:-1}" != 0 ]; then
    git -C "$ROOT" checkout -q "$OLD_BR" 2>/dev/null && { BR="$OLD_BR"; RESUMED=1; say "续跑已存在的分支 $BR（要新开一条：RESUME=0 重跑本步）"; }
  fi
  if [ -z "$BR" ]; then
    BR="auto-opt/$SKILL_NAME/$(date +%Y%m%d-%H%M)"
    git -C "$ROOT" checkout -q -b "$BR" 2>/dev/null \
      || { BR="$BR-2"; git -C "$ROOT" checkout -q -b "$BR" 2>/dev/null || { BR="$(git -C "$ROOT" branch --show-current)"; say "分支重名两次，复用当前分支 $BR"; }; }
  fi
fi

# 3c. 断言：非 eval-only 却没拿到分支名，说明后续所有 commit/revert 都会打在用户原分支上，必须拦住
OK=1
if [ "$MODE" != eval-only ] && [ -z "$BR" ]; then OK=0; say "✗ 分支未建立（BRANCH 为空）→ 不要进 Phase 1，照「定位失败的处置」走"; fi
printf 'REPO_ROOT=%q\nBRANCH=%q\nBASE_REF=%q\nWORKTREE_DIRTY=%s\nRESUMED=%s\nBOOTSTRAP_OK=%s\nLEDGER_TRACKED=%s\n' \
  "$ROOT" "$BR" "$BASE_REF" "$DIRTY" "$RESUMED" "$OK" "$LEDGER"

# 4. 日志：不存在就写 9 列表头（存在则保留，开工先读一遍历史，避免重复踩过的坑）
[ -f "$DARWIN_DIR/results.tsv" ] || \
  printf 'timestamp\tcommit\tskill\told_score\tnew_score\tstatus\tdimension\tnote\teval_mode\n' > "$DARWIN_DIR/results.tsv" 2>/dev/null \
  || say "results.tsv 不可写（磁盘满？）→ 改写 /tmp/results.tsv.part 并在报告顶部标注"

# 4a. 表头校验必须是**独立的一道前置门**，不能只靠 awk 内部 `exit 2`。
#     实测教训：`awk ... 2>/dev/null | grep -c . || true` 这一串会把断言吃干抹净——
#     `2>/dev/null` 吞掉 FATAL 文本、`| grep -c .` 用 grep 的退出码盖掉 awk 的 2、
#     `|| true` 再把非零抹平，最后照样输出 `PENDING_N=0`。三层叠加下「加了断言」是错觉，
#     它防的正是这种静默返零，自己却又造了一个。所以：先单独验一次首行，再谈扫描。
#     **比对必须逐字全等，不能只验前几列**：验 `^timestamp\tcommit\tskill\t` 这种前缀时，
#     被截断成 5 列的 `timestamp commit skill old_score new_score` 会大摇大摆通过前置门，
#     进到第 6 段后 AWK_HDR 因缺 status/dimension 触发 exit 2，又被上面那三层吞掉——
#     实测该场景仍输出 `PENDING_N=0`，-1 机制在最像样的一类损坏面前原地退化。
#     前置门校验的列集必须 ⊇ 后面所有 awk 真正读的列，最省事的做法就是全等比对整行。
#     校验方式用**列名集合包含**而不是整行全等：全等虽然也能堵住截断，但把列序钉死了，
#     将来加第 10 列会把整个工具锁死（fail-closed 到不可用也是一种坏）。集合包含既允许
#     列序变动和扩列，又保证「后面 awk 要读的每一列都真的在」。
#     `head -1 | awk` 这个管道是安全的：awk 是管道**最后**一环，它的 exit 2 就是管道退出码。
LEDGER_OK=1
if [ -f "$DARWIN_DIR/results.tsv" ]; then
  head -1 "$DARWIN_DIR/results.tsv" | awk -F'\t' '
    {for(i=1;i<=NF;i++)h[$i]=1}
    END{n=split("timestamp commit skill old_score new_score status dimension note eval_mode",k," ")
        for(j=1;j<=n;j++) if(!h[k[j]]) exit 2}' || LEDGER_OK=0
  [ "$LEDGER_OK" = 1 ] || say "✗ results.tsv 首行缺必需列（9 列名须齐全）→ 拒绝按位置猜列；PENDING_N/ROUNDS_DONE/FAIL_STREAK 以 -1 导出"
fi
# 4b. 账本读法的公共前缀（口径唯一来源，避免三份拷贝各自漂移）。必须用**单引号**定义：
#     值里的 $i/$h 要留给 awk，双引号会被 shell 先展开成空串，程序当场变形。
#     本段必须物理位于第 6/6b 段**之前**——搬到后面会让前缀展开为空、过滤恒假。
#     键集以这里为准：断言 skill/status/dimension 三个，其它文件引用时别只抄两个。
AWK_HDR='NR==1{for(i=1;i<=NF;i++)h[$i]=i
  if(!h["skill"]||!h["status"]||!h["dimension"]){
    print "FATAL: results.tsv 缺表头行，拒绝按位置猜列">"/dev/stderr"; exit 2}
  next}'

# 5. 资源探活：配套文件都相对 DARWIN_DIR，缺什么当场按降级规则降，不静默引用不存在的路径。
#    清单必须与主干实际引用的路径一致——探一个主干早已不用的文件，只会每次都报假缺失、
#    触发不必要的降级，久而久之没人再看 LOCATE_MISS（狼来了）。
mkdir -p "$DARWIN_DIR/tests" 2>/dev/null || true      # 测试集目录：不存在就建，不算缺失
MISS=""
# scripts/{apx,ledger,baseref}.sh 是账本写口/读口与 BASE_REF 兜底：缺任一个都不是「降级」而是
# 主干当场 GATE_FAIL（Phase 1 记账前置三行会再探一次），所以必须列进清单、在 Phase 0 就报出来
for f in results.tsv references/state.md references/wiki.md references/workbuddy-cookbook.md \
         references/performance.md references/eval.md references/parallel.md references/playbook.md \
         references/card.md references/resilience.md scripts/screenshot.mjs \
         scripts/apx.sh scripts/ledger.sh scripts/baseref.sh scripts/capgate.sh scripts/state.sh; do
  if [ -f "$DARWIN_DIR/$f" ]; then say "OK  $f"; else say "缺  $f"; MISS="$MISS $f"; fi
done
# 卡片模板与讲解图按**通配**探活：主干用 `ls templates/result-card*.html | shuf` 随机取，
# 只查死 result-card.html 会漏掉「只剩 dark/white 两份」这种能跑但清单说缺的情况。
ls "$DARWIN_DIR"/templates/result-card*.html >/dev/null 2>&1 || MISS="$MISS templates/result-card*.html"
# screenshot.mjs 文件在位 ≠ 跑得起来：它要 node + 无头浏览器。只探文件的话，
# 会一路跑到 Phase 3 出卡片那步才 command not found，那时报告已经写完、白等一轮。
command -v node >/dev/null 2>&1 || MISS="$MISS node(runtime)"
for a in banner chart-rubric chart-loop chart-ratchet chart-phases; do
  # 有 .html 或 .svg 任一即算在位。**别写 `ls a.{html,svg}`**：花括号展开成两个实参，
  # 只要缺一个 ls 就返回非 0，于是 banner（只有 .svg）和四张 chart（只有 .html）会**全部**
  # 误报缺失——探活自己制造假警报，比不探还坏。
  compgen -G "$DARWIN_DIR/assets/$a.*" >/dev/null 2>&1 || MISS="$MISS assets/$a.*"
done
printf 'LOCATE_MISS=%q\n' "${MISS# }"
# 降级规则本身写在 performance.md §11——它自己缺席时上层无处可查，必须就地给出兜底口径，
# 否则「缺失→查降级表→表也缺失」变成死循环。
case " $MISS " in *" references/performance.md "*)
  say "⚠ performance.md 缺失（降级表本体）→ 就地兜底：缺哪项就停哪项对应功能并在报告「需人工确认」列出，不猜阈值、不静默继续" ;;
esac

# 6. 未完成轮次扫描：上次跑到一半被打断，results.tsv 会留着 status=pending 的行。
#    不扫这一步，「可打断续跑」就只是句口号——分数永远回填不上，收敛计数也是错的。
# 表头不可信时**别输出 0**：0 是「查过了，没有积压」的合法值，会被门禁当作通行证。
# 统一以 -1 表示「没能查」，上层门禁按「不可信」拦截（SKILL.md 门禁段同规）。
# 段序锁：4a/4b 必须已经跑过。只写成注释约束不住重构——一旦 LEDGER_OK 未定义，
# `[ "$LEDGER_OK" = 1 ]` 恒假，三个计数恒 -1，工具被自己的门禁锁死却看不出原因。
: "${LEDGER_OK:?4a 表头前置门必须物理位于第 6 段之前}"
: "${AWK_HDR:?4b 公共前缀必须物理位于第 6 段之前}"
PEND=-1
# 按**表头**解析，不写死 $3/$6：全仓统一这一条口径（SKILL.md Step 1 排除表同规），
# 列序一变，硬编码的读法会静默给出全零而不是报错——门禁读到 0 就认为"没有积压"，最坏的静默。
# 计数由 awk 自己做，**不接 `| grep -c .`、不加 `2>/dev/null`**：一旦走管道，$? 就变成
# 管道最后一环的退出码，awk 的 exit 2 永远传不出来。`|| PEND=-1` 才是真正接住断言的那一句。
if [ "$LEDGER_OK" = 1 ] && [ -f "$DARWIN_DIR/results.tsv" ]; then
  PEND=$(awk -F'\t' -v s="$SKILL_NAME" \
    "$AWK_HDR"'$h["skill"]==s && $h["status"]=="pending"{c++} END{print c+0}' \
    "$DARWIN_DIR/results.tsv") || PEND=-1
fi
# 兜底：非纯整数（多行、空、awk 环境差异下的怪输出）一律降级为 -1，绝不放一个能冒充 0 的值出去
case "$PEND" in ''|*[!0-9-]*) PEND=-1 ;; esac
printf 'PENDING_N=%s\n' "$PEND"
[ "$PEND" -gt 0 ] 2>/dev/null && say "⚠ 有 $PEND 条 pending 未回填 → 先对这些轮次补配对复评，再开新轮"
[ "$PEND" -ge 0 ] || say "⚠ PENDING_N=-1（账本表头不可信）→ 按门禁「别进 Phase 1」处置，先修表头"

# 6b. 断点续跑要恢复的不只是分数，还有**收敛计数**：fail_streak 只活在 Phase 2 的内存里，
#     重启后归零，于是「连续 N 轮不涨就收敛」被无限推迟，30 轮全耗在同一个死胡同上。
#     从账本尾部倒着数连续的 revert 行即可复原，无需另存状态文件。
DONE_N=-1; STREAK=-1      # 同上：-1＝没能查，别退成 0 冒充「干净的新开始」
if [ "$LEDGER_OK" = 1 ] && [ -f "$DARWIN_DIR/results.tsv" ]; then
  # user_revert 也是「这一轮没留下」，必须一起计入连败——否则用户否决一次就把连败链截断、
  # 续跑后 fail_streak 归零，收敛判定被推迟，正是本节想防的那件事。pending/error 是「没测」，不进统计。
  DONE_N=$(awk -F'\t' -v s="$SKILL_NAME" \
    "$AWK_HDR"'$h["skill"]==s && $h["status"]~/^(keep|revert|user_revert)$/{c++} END{print c+0}' \
    "$DARWIN_DIR/results.tsv") || DONE_N=-1
  # 这里**绝不能写 `|| echo 0`**：awk 的 exit 2 会先跳进 END，END 已经 print 了一个 0，
  # `|| echo 0` 再补一个 → STREAK 变成两行 "0\n0" → `printf 'FAIL_STREAK=%s\n'` 吐出两行，
  # 上层 `eval "$(bash locate.sh ...)"` 执行到裸的第二行会报 `0: command not found`，
  # 整个 bootstrap 当场炸掉。实测复现。用 `|| STREAK=-1` 覆盖变量，而不是往 stdout 追加。
  # **按 commit 去重数，不按行数**：batch_paired 一批失败会写 N 行 revert（每个焦点维度一行），
  # 按行倒数就把「一次尝试失败」记成「N 连败」——N≥CONVERGE_N 时第一次失败就误判收敛、
  # 余下轮预算全废（performance.md §19-d，实测踩过）。同一 sha 的连续 revert 只算 1 次尝试。
  # commit 列为空的历史脏行退化成按行计（用 "@行号" 当键），宁可多数不可少数。
  STREAK=$(awk -F'\t' -v s="$SKILL_NAME" \
    "$AWK_HDR"'$h["skill"]==s && $h["status"]~/^(keep|revert|user_revert)$/{
       v[++n]=$h["status"]; g[n]=($h["commit"]==""? "@" n : $h["commit"])}
     END{c=0; last=""; for(i=n;i>=1;i--){ if(v[i]=="keep") break
           if(g[i]!=last){ c++; last=g[i] } } print c+0}' \
    "$DARWIN_DIR/results.tsv") || STREAK=-1
fi
case "$DONE_N" in ''|*[!0-9-]*) DONE_N=-1 ;; esac
case "$STREAK" in ''|*[!0-9-]*) STREAK=-1 ;; esac
printf 'ROUNDS_DONE=%s\nFAIL_STREAK=%s\n' "$DONE_N" "$STREAK"
# -1 要单独播报。不分流的话会喊出「已连续 -1 轮 revert」这种把故障说成状态的鬼话。
if [ "$STREAK" -lt 0 ] || [ "$DONE_N" -lt 0 ]; then
  say "⚠ ROUNDS_DONE/FAIL_STREAK 为 -1（账本表头不可信，不是「零轮」）→ 门禁按不可信拦截"
elif [ "$STREAK" -gt 0 ]; then
  say "续跑：已连续 $STREAK 轮 revert（fail_streak 从此值起算，别从 0 重来）"
fi
