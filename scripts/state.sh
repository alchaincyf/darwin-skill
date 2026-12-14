#!/bin/sh
# state-<skill>.json **唯一写口/重建口**（读＝轮首直接 cat，见 SKILL.md Step 1 轮首加载点）。
# 落成真脚本的理由同 apx.sh：6c 若只留散文「重写 state.json」，则无锁、无原子写、无写后校验，
# 与账本写口（apx.sh 带 flock）可靠性不对等（双 judge 交叉缺口①）。JSON 操作交 python3
# （本仓已依赖 `python3 -m json.tool`），外壳仍是 sh，可 `sh -n`。Python 体用引号 heredoc
# 不做 shell 展开，全部入参走 argv（避免内联拼接的缩进/注入坑，§21 同款教训）。
#   sh state.sh init                 → 不存在则最小初始化；存在则校验，损坏 exit 3
#   sh state.sh patch k=v [k=v ...]  → 读-改-原子写-校验（6c 每轮收工调；自动盖 updated_at）
#   sh state.sh rebuild              → 从 results.tsv 尾部重建（损坏/续跑缺失时；字段源见 state.md）
# 退出码：0 正常；1 用法/环境错；2 账本不可用（rebuild 时）；3 state.json 损坏且非 rebuild
set -u
: "${DARWIN_DIR:?state: DARWIN_DIR 未设（父块只赋值没 export？子进程读不到）}"
[ -n "${SKILL_NAME:-}" ] || { echo "✗ state: SKILL_NAME 空 → 会写错 state 文件" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "✗ state: 缺 python3，无法做 JSON 原子写/校验" >&2; exit 1; }
F="$DARWIN_DIR/state-$SKILL_NAME.json"
PD="$DARWIN_DIR/scripts/ledger.sh"

# 合法 JSON 才返回 0；空文件/截断/脏值一律非 0
valid() { [ -s "$F" ] && python3 -m json.tool "$F" >/dev/null 2>&1; }

# 原子读写＋json.tool 复验。$1=模式(init/patch/rebuild)；其余 argv 透传给 python
write_state() {
  python3 - "$F" "$SKILL_NAME" "$@" <<'PYEOF'
import json,sys,os,tempfile,datetime
path,skill,mode=sys.argv[1],sys.argv[2],sys.argv[3]
rest=sys.argv[4:]
try:
    with open(path) as f: s=json.load(f)
    if not isinstance(s,dict): raise ValueError("root not object")
except Exception:
    s={}
s.setdefault("skill",skill)
NUM={"phase","round","score","fail_streak","pending","max_rounds","converge_n"}
if mode=="init":
    for k,v in [("phase",1),("round",0),("fail_streak",0),("pending",0)]: s.setdefault(k,v)
    s.setdefault("tried",[])
elif mode=="patch":
    for kv in rest:
        if "=" not in kv: continue
        k,v=kv.split("=",1)
        if k in NUM and v not in ("","-"):
            try: s[k]=float(v) if ("." in v) else int(v)
            except ValueError: s[k]=v
        elif k=="tried": s["tried"]=[x for x in v.split(",") if x]
        else: s[k]=v
elif mode=="rebuild":
    # rest: score tried_csv round_n fail_streak
    score,tried,rnd,fs=(rest+["","","0","0"])[:4]
    s["phase"]=2; s["round"]=int(rnd or 0); s["fail_streak"]=int(fs or 0); s["pending"]=0
    s["tried"]=[x for x in tried.split(",") if x]
    if score not in ("","-"):
        try: s["score"]=float(score) if "." in score else int(score)
        except ValueError: pass
s["updated_at"]=datetime.datetime.utcnow().strftime("%Y-%m-%dT%H:%M:%SZ")
d=os.path.dirname(path)
fd,tmp=tempfile.mkstemp(dir=d,prefix=".state-",suffix=".tmp")
with os.fdopen(fd,"w") as f: json.dump(s,f,ensure_ascii=False,indent=2); f.write("\n")
os.replace(tmp,path)
PYEOF
  python3 -m json.tool "$F" >/dev/null 2>&1 || { echo "✗ state: 写后 json 校验失败 → $F 不可信" >&2; exit 3; }
}

case "${1:-}" in
  init)
    if [ -e "$F" ]; then
      valid || { echo "✗ state: 已存在但损坏 → 改调 'sh state.sh rebuild'（state.md 重建口径）" >&2; exit 3; }
      echo "state: $F 已存在且合法，跳过初始化"
    else
      write_state init
      echo "state: 已最小初始化 $F"
    fi
    exit 0 ;;

  patch)
    shift
    [ "$#" -ge 1 ] || { echo "✗ state patch: 用法 patch k=v [k=v ...]" >&2; exit 1; }
    valid || { echo "✗ state: 写入前发现损坏 → 先 'sh state.sh rebuild'，别在坏文件上 patch" >&2; exit 3; }
    write_state patch "$@"
    echo "state: 已补丁 $F（$*）"
    exit 0 ;;

  rebuild)
    [ -s "$DARWIN_DIR/results.tsv" ] || { echo "✗ state rebuild: 账本缺失/为空，无重建源" >&2; exit 2; }
    [ -s "$PD" ] || { echo "✗ state rebuild: 缺 ledger.sh，取不到 score" >&2; exit 2; }
    SCORE=$(sh "$PD" last_new 2>/dev/null)
    # tried：账本里 keep/revert/user_revert 行 dimension 字段的全部 d\d+ 去重
    TRIED=$(awk -F'\t' -v s="$SKILL_NAME" '
      NR==1{for(i=1;i<=NF;i++)h[$i]=i; next}
      $h["skill"]==s && $h["status"]~/^(keep|revert|user_revert)$/ {
        d=$h["dimension"]; while(match(d,/d[0-9]+/)){ print substr(d,RSTART,RLENGTH); d=substr(d,RSTART+RLENGTH) }
      }' "$DARWIN_DIR/results.tsv" | sort -u | paste -sd, -)
    # round/fail_streak 优先用 locate.sh 导出的环境值，缺省 0（控制流字段，账本无直接列）
    [ -e "$F" ] && cp -f "$F" "$F.bak" 2>/dev/null || true
    write_state rebuild "${SCORE:-}" "${TRIED:-}" "${ROUNDS_DONE:-0}" "${FAIL_STREAK:-0}"
    echo "state: 已从账本重建 $F（round=${ROUNDS_DONE:-0} fail_streak=${FAIL_STREAK:-0} score=${SCORE:-无} tried=${TRIED:-无}）"
    exit 0 ;;

  *) echo "✗ state: 用法 sh state.sh init|patch k=v..|rebuild" >&2; exit 1 ;;
esac
