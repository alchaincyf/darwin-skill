#!/usr/bin/env python3
"""达尔文.skill 的确定性工具（只用标准库，不联网，不改被检查的 skill）。

  check   零 token 体检：frontmatter、路由、体积、引用可达、安全与可移植性
  new     开工：建工作目录 W、给原始版拍快照、核对测试集、报出预计用量
  run     备好执行者：拍快照、分发输入、写好每个执行者的 prompt 文件
  review  备好读评：写好 9 维读评的 prompt 文件
  judge   备好盲评：随机 A/B、抹掉来历、写好每位评委的 prompt 文件
  tally   计票裁决：按固定规则给出 keep / revert 和维度 8 分数，可顺手记进 results.tsv
  restore 把目标 skill 恢复成某一版快照（回滚用，有没有 git 都一样）
  pair    只做盲评配对，不写 prompt（judge 的底层，单独用时才需要）

脚本只准备材料和计票，不会自己启动 agent。每个子命令都支持 -h。
"""
import argparse
import json
import os
import random
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
from datetime import datetime
from pathlib import Path

HOME = Path(__file__).resolve().parent.parent
TEST_FILES = ("test-prompts.json", "trigger-tests.json")

SKIP_DIRS = {".git", "node_modules", "_archive", ".trash", "synced", "__pycache__"}
WHEN_CUES = ("use when", "use on", "use for", "when ", "trigger", "触发", "时用", "时使用",
             "时触发", "适用于", "当用户", "说「", "说\"",
             "cuando", "quand")  # 西语 usar cuando；法语 quand、葡语 quando 都含 quand
SOFT_WORDS = ("可以考虑", "视情况", "根据情况", "灵活把握", "酌情", "as appropriate", "if needed", "as needed")
RUNTIME_LOCK = re.compile(r"在 Claude Code 里|Claude Code skill|Claude Code 用户|Cursor only|Codex 中|/plugin install\b")
HOME_PATH = re.compile(r"(/Users/(?!you\b|me\b|name\b|xxx\b|username\b|user\b|<)[A-Za-z0-9_.-]+/|/home/(?!user\b|<)[a-z0-9_.-]+/|C:\\Users\\(?!<)[A-Za-z0-9_.-]+\\)")
SECRET = re.compile(r"\b(sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|ghp_[A-Za-z0-9]{30,}|xox[bp]-[A-Za-z0-9-]{20,})")
RISKY = re.compile(r"\brm\s+(-[a-z]*\s+)*-[a-z]*(r[a-z]*f|f[a-z]*r)|\brm\s+-r\s+-f|git\s+reset\s+--hard|git\s+clean\s+-[a-z]*f|push\s+(--force|-f)\b"
                   r"|--no-verify|DROP\s+TABLE|shutil\.rmtree|curl[^\n|]*\|\s*(ba)?sh", re.I)
GUARD = ("确认", "confirm", "禁止", "不要", "不许", "never", "don't", "do not", "avoid", "禁用", "🔴", "STOP", "CHECKPOINT")
# TODO 只认标记写法（TODO: / TODO( / 行首列表或注释符后 / 行尾），西语 todo 意为「全部」，常大写强调
UNFINISHED = re.compile(r"\bTODO(?=\s*[:：(（]|\s*$)|^\s*(?:[-*#>]|//|<!--)\s*TODO\b|\bTBD\b|\bFIXME\b|【待补】")
REF_PATH = re.compile(r"(?<![\w/.-])((?:references|reference|scripts|assets|templates|agents|examples)/[\w./-]+\.[A-Za-z0-9]{1,5})")


def split_frontmatter(text):
    if not text.startswith("---"):
        return None, text
    m = re.search(r"^---\s*$", text[3:], re.M)
    if not m:
        return None, text
    return text[3:3 + m.start()], text[3 + m.end():]


def read_field(fm, key):
    """取顶层标量字段；支持引号、> / | 块和缩进续行。"""
    lines = fm.splitlines()
    for i, line in enumerate(lines):
        m = re.match(rf"^{key}:\s*(.*)$", line)
        if not m:
            continue
        val = m.group(1).strip()
        if val[:1] in (">", "|") or val == "":
            block = []
            for nxt in lines[i + 1:]:
                if nxt.strip() and not nxt.startswith((" ", "\t")):
                    break
                block.append(nxt.strip())
            return " ".join(b for b in block if b)
        if len(val) >= 2 and val[0] == val[-1] and val[0] in "\"'":
            return val[1:-1]
        for nxt in lines[i + 1:]:  # 不带引号的多行标量：缩进的续行接在后面
            if not nxt.strip() or not nxt.startswith((" ", "\t")):
                break
            val += " " + nxt.strip()
        return val
    return None


def check_skill(skill_dir):
    """返回 (错误, 警告, 提示) 三个列表和几项体积数字。"""
    err, warn, info = [], [], []
    path = skill_dir / "SKILL.md"
    text = path.read_text(encoding="utf-8", errors="replace")
    fm, body = split_frontmatter(text)
    body_lines = body.count("\n") + 1
    off = text.count("\n") - body.count("\n")  # 报行号用文件行号，不用正文相对行号
    stats = {"lines": body_lines, "bytes": len(text.encode("utf-8"))}

    if fm is None:
        err.append("没有 frontmatter：runtime 读不到 name 和 description，这个 skill 不会被发现")
        name = desc = None
    else:
        name, desc = read_field(fm, "name"), read_field(fm, "description")
    if fm is not None and not name:
        err.append("frontmatter 缺 name")
    elif name:
        if not re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", name) or len(name) > 64:
            warn.append(f"name「{name}」不符合规范（小写字母、数字、连字符，≤64 字符）")
        if name != skill_dir.name:
            info.append(f"name「{name}」和目录名「{skill_dir.name}」不一致")
    if fm is not None and not desc:
        err.append("frontmatter 缺 description")
    elif desc:
        stats["desc_chars"] = len(desc)
        low = desc.lower()
        if len(desc) > 1024:
            err.append(f"description {len(desc)} 字符，超过 1024 上限")
        if len(desc) < 30:
            warn.append(f"description 只有 {len(desc)} 字符，说不清做什么和何时用")
        if not any(c in low for c in WHEN_CUES):
            warn.append("description 没写何时用（触发场景或触发词），agent 难以判断该不该加载")
        elif len(desc) > 250 and not any(c in low[:250] for c in WHEN_CUES):
            info.append("触发场景写在 description 第 250 字符之后，部分 runtime 会截断")
        if re.match(r"^(i |i'm |我可以|我能|我是|you can )", low):
            warn.append("description 用了第一或第二人称，应写成第三人称")

    if body_lines > 500:
        warn.append(f"正文 {body_lines} 行，超过 500 行；分支用到的细节应下沉到 references/")

    refs = sorted(set(REF_PATH.findall(body)))
    for ref in refs:
        if not (skill_dir / ref).exists():
            warn.append(f"引用的文件不存在：{ref}（若只是举例的路径可忽略）")
    for sub in ("references", "reference"):
        d = skill_dir / sub
        if d.is_dir():
            for f in sorted(d.iterdir()):
                if f.is_file() and f.name not in body and not f.name.startswith("."):
                    info.append(f"{sub}/{f.name} 没有在 SKILL.md 里被提到，agent 不会去读它")

    lines = body.splitlines()
    for i, line in enumerate(lines):
        n = i + 1 + off
        if SECRET.search(line):
            err.append(f"第 {n} 行疑似写了密钥")
        if HOME_PATH.search(line):
            warn.append(f"第 {n} 行有个人目录的绝对路径，换台机器就失效，也泄露用户名")
        if RISKY.search(line):
            ctx = " ".join(lines[max(0, i - 1):i + 2])
            if not any(g in ctx for g in GUARD):
                warn.append(f"第 {n} 行有破坏性命令，上下一行内没有确认或禁止说明")
        if RUNTIME_LOCK.search(line):
            info.append(f"第 {n} 行出现绑定单一 runtime 的措辞（讲解或举例时属误报，需读上下文）")
        if UNFINISHED.search(line):
            info.append(f"第 {n} 行有未完成标记")
    for sub in ("references", "reference", "scripts"):  # 密钥和个人路径连同附带文件一起扫
        d = skill_dir / sub
        for f in sorted(d.rglob("*")) if d.is_dir() else []:
            if not f.is_file() or f.stat().st_size > 1_000_000 or "__pycache__" in f.parts:
                continue
            try:
                extra = f.read_text(encoding="utf-8")
            except (UnicodeDecodeError, OSError):
                continue
            rel = f.relative_to(skill_dir)
            if SECRET.search(extra):
                err.append(f"{rel} 里疑似写了密钥")
            if HOME_PATH.search(extra):
                warn.append(f"{rel} 里有个人目录的绝对路径")
    soft = sum(body.count(w) for w in SOFT_WORDS)
    if soft >= 3:
        info.append(f"软化措辞 {soft} 处（可以考虑、视情况等），执行时等于没说")

    tests = skill_dir / "test-prompts.json"
    if not tests.exists():
        info.append("没有 test-prompts.json，实测维度无从评起")
    else:
        try:
            items = json.loads(tests.read_text(encoding="utf-8"))
            n_hold = sum(1 for t in items if isinstance(t, dict) and t.get("split") == "holdout")
            stats["tests"] = len(items)
            if n_hold == 0:
                info.append(f"测试集 {len(items)} 条，没有留出集（split=holdout），无法查过拟合")
        except (ValueError, OSError):
            warn.append("test-prompts.json 不是合法 JSON")
    return err, warn, info, stats


def find_skills(paths):
    found = []
    for p in map(Path, paths):
        p = p.expanduser()
        if (p / "SKILL.md").is_file():
            found.append(p.resolve())
            continue
        for depth in (1, 2, 3):
            for f in p.glob("/".join(["*"] * depth) + "/SKILL.md"):
                parts = f.relative_to(p).parts[:-1]
                if any(x in SKIP_DIRS or x.startswith(".") for x in parts):
                    continue
                found.append(f.parent.resolve())
    return sorted(set(found))


def cmd_check(args):
    skills = find_skills(args.paths)
    if not skills:
        sys.exit("没找到 SKILL.md。传入一个 skill 目录，或装有多个 skill 的上级目录。")
    rows = []
    for s in skills:
        err, warn, info, stats = check_skill(s)
        rows.append({"skill": s.name, "path": str(s), "errors": err, "warnings": warn, "info": info, **stats})
    rows.sort(key=lambda r: (-len(r["errors"]), -len(r["warnings"]), r["skill"]))
    if args.json:
        print(json.dumps(rows, ensure_ascii=False, indent=2))
        return
    print(f"体检 {len(rows)} 个 skill（证据等级 E0：只读文件，没有运行）\n")
    print(f"{'skill':<34}{'错误':>4}{'警告':>4}{'提示':>4}{'正文行':>7}{'描述字符':>8}")
    for r in rows:
        print(f"{r['skill'][:33]:<34}{len(r['errors']):>6}{len(r['warnings']):>6}{len(r['info']):>6}"
              f"{r['lines']:>9}{r.get('desc_chars', 0):>10}")
    detail = rows if len(rows) == 1 or args.verbose else [r for r in rows if r["errors"] or r["warnings"]][:args.top]
    for r in detail:
        print(f"\n■ {r['skill']}  {r['path']}")
        for tag, key in (("错误", "errors"), ("警告", "warnings"), ("提示", "info")):
            for msg in r[key]:
                print(f"  [{tag}] {msg}")
    if len(detail) < len(rows) and not args.verbose:
        print(f"\n只展开了前 {len(detail)} 个有错误或警告的；加 -v 看全部。")


TRACE = re.compile(r"SKILL\.md|(按|根据|依照|遵循).{0,6}skill|\bs\d+/|following the skill|per the skill", re.I)


VERSIONS = re.compile(r"\bs\d+/")  # 新旧版互比时双方都读过 SKILL.md，提到它看不出谁新谁旧


def scrub(root, secrets, trace=TRACE):
    """抹掉产出里能看出来历的路径，返回仍然留有来历字样的行（交给主 agent 判断，不自动改正文）。"""
    roots = set()
    for x in filter(None, secrets):
        roots.update({x, x.replace("/private/", "/", 1) if x.startswith("/private/") else x})
    # 只吃到组名和测试 id 为止，后面的文件名和正文原样保留
    tail = r"(?:/(?:runs|in)/[\w-]+(?:/[\w.-]+(?=/|\b))?|/s\d+\b)?"
    pats = [re.compile(re.escape(x.rstrip("/")) + tail) for x in sorted(roots, key=len, reverse=True)]
    left = []
    for f in sorted(root.rglob("*")):
        if not f.is_file() or f.stat().st_size > 2_000_000:
            continue
        try:
            text = f.read_text(encoding="utf-8")
        except (UnicodeDecodeError, OSError):
            continue
        cleaned = text
        for pat in pats:
            cleaned = pat.sub("<目录>", cleaned)
        # 相对路径也会露底：in/s0、runs/s1-holdout 这类组名一眼能认出新旧版
        cleaned = re.sub(r"\b(in|runs)/(?:s\d+|x|bare)(?:-holdout)?(?![\w-])", r"\1/<组>", cleaned)
        if cleaned != text:
            f.write_text(cleaned, encoding="utf-8")
        for n, line in enumerate(cleaned.splitlines(), 1):
            if trace.search(line):
                left.append(f"{f.relative_to(root)}:{n}  {line.strip()[:80]}")
    return left


def make_pairs(a_root, b_root, out, key_path, judges, tests=None, redact=(), seed=None, trace=TRACE):
    """把两组产出配成盲评材料。返回来历字样提醒。"""
    a_root, b_root, out, key_path = Path(a_root), Path(b_root), Path(out), Path(key_path)
    names = [{d.name for d in r.iterdir() if d.is_dir()} if r.is_dir() else set() for r in (a_root, b_root)]
    if tests:
        names = [n & set(tests) for n in names]
    every = sorted(names[0] | names[1])
    if not every:
        sys.exit("两组里都没有测试目录。每条测试的产出应放在 <组>/<测试id>/ 下。")
    lost = [f"{r.name}/{t}" for r in (a_root, b_root) for t in every
            if not (r / t / "answer.md").is_file() or not (r / t / "answer.md").read_text(encoding="utf-8", errors="replace").strip()]
    if lost:
        sys.exit(f"这几条没有 answer.md 或是空的：{'、'.join(lost)}。没跑完就等它；断了只重派这几条，不要拿空产出去评；"
                 "重派过还是不行，就用 judge 的 --tests 只评其余的，并写进报告的「未验证」。")
    if out.resolve() in [key_path.resolve(), *key_path.resolve().parents]:
        sys.exit("密钥文件不能放在评委看得到的 --out 目录里。")
    if key_path.exists() or (out.is_dir() and any(out.iterdir())):
        sys.exit(f"{out} 这一轮已经配过对，重配会让已交的票对不上号。补票直接用原来的目录；确实要重来就加 --redo 或换名字。")
    rng, key, left = random.Random(seed), {}, set()
    for j in range(1, judges + 1):
        jname = f"j{j}"
        key[jname] = {}
        for t in every:
            if j % 2 == 0:  # 偶数评委看到的顺序和前一位相反，抵消先看到谁的偏好
                a_first = key[f"j{j - 1}"][t]["A"] == "b"
            else:
                a_first = rng.random() < 0.5
            key[jname][t] = {"A": "a" if a_first else "b", "B": "b" if a_first else "a"}
            for label, side in key[jname][t].items():
                src, dst = (a_root if side == "a" else b_root) / t, out / jname / t / label
                shutil.copytree(src, dst, ignore=shutil.ignore_patterns("transcript.md", "__pycache__"),
                                ignore_dangling_symlinks=True)
                for f in [dst, *dst.rglob("*")]:
                    f.chmod(f.stat().st_mode | 0o200)
                own = [str(src.resolve()), str(src)]
                left.update(f"{side} 组 {t}/{x}" for x in scrub(
                    dst, own + [str(Path(r).expanduser().resolve()) for r in redact] + [str(Path(r).expanduser()) for r in redact], trace))
                for f in [dst, *dst.rglob("*")]:  # 旧版产出更早生成，文件时间会露底
                    os.utime(f, (0, 0))
    key_path.parent.mkdir(parents=True, exist_ok=True)
    key_path.write_text(json.dumps(key, indent=2), encoding="utf-8")
    if left:
        print("提醒：下面这些行可能让评委认出来历（只列出，没有改动）。answer.md里明说自己用了skill的，改掉盲评目录里的那句；其余不用管：")
        for x in sorted(left)[:12]:
            print("  - " + x)
    return key


def load_plan(work):
    w = Path(work).expanduser().resolve()
    try:
        return w, json.loads((w / "plan.json").read_text(encoding="utf-8"))
    except (OSError, ValueError):
        sys.exit(f"{w} 不是工作目录（没有可读的 plan.json）。先运行 darwin.py new <skill目录>。")


def snapshot(skill, dst):
    """复制 skill 当前内容；测试集不进快照，否则执行者会读到检查项。"""
    if dst.exists():
        shutil.rmtree(dst)
    shutil.copytree(skill, dst, ignore=shutil.ignore_patterns(".git", "__pycache__", *TEST_FILES),
                    ignore_dangling_symlinks=True)


def files_in(root):
    return {f.relative_to(root) for f in root.rglob("*")
            if f.is_file() and ".git" not in f.parts and "__pycache__" not in f.parts and f.name not in TEST_FILES}


def same_tree(a, b):
    fa = files_in(a)
    return fa == files_in(b) and all((a / f).read_bytes() == (b / f).read_bytes() for f in fa)


def fill(name, **kw):
    text = (HOME / "templates" / "prompts" / f"{name}.md").read_text(encoding="utf-8")
    for k, v in kw.items():
        text = text.replace("{{" + k + "}}", str(v))
    return text


def dispatch(paths, who, then=""):
    many = "，在同一条消息里一次派出、并发执行。每个只给下面对应的一句话：" if len(paths) > 1 else "，只给下面这一句话："
    print(f"\n下一步：派 {len(paths)} 个独立的{who}{many}")
    for p in paths:
        print(f"  完整阅读 {p} ，照里面写的做。")
    if then:
        print(f"交齐后运行：{then}\n等完成通知；没有通知的环境直接运行上面这条，缺哪份它会指出来。不要自己写循环去查文件。")


def pick(plan, split, ids=None):
    want = set(ids.split(",")) if ids else None
    return [t for t in plan["tests"] if t["split"] == split and (want is None or t["id"] in want)]


def cmd_new(args):
    skill = Path(args.skill).expanduser().resolve()
    if not (skill / "SKILL.md").is_file():
        sys.exit(f"{skill} 里没有 SKILL.md。")
    tf = Path(args.tests).expanduser().resolve() if args.tests else skill / "test-prompts.json"
    try:
        tests = json.loads(tf.read_text(encoding="utf-8"))
        assert isinstance(tests, list) and tests
    except OSError:
        sys.exit(f"没有测试集 {tf}。先按 SKILL.md「第1步」写好，给用户确认后再来。")
    except (ValueError, AssertionError):
        sys.exit(f"{tf} 不是合法的 JSON 数组。")
    bad, seen = [], set()
    for i, t in enumerate(tests):
        tid = str(t.get("id", "")) if isinstance(t, dict) else ""
        if not re.fullmatch(r"\w[\w.-]*", tid) or tid in seen:
            bad.append(f"第 {i + 1} 条的 id「{tid}」为空、重复或含特殊字符")
            continue
        seen.add(tid)
        t["id"] = tid  # 老测试集常用整数 id
        for k in ("files", "checks"):
            v = t.get(k) or []
            t[k] = [v] if isinstance(v, str) else v
            if not isinstance(t[k], list) or not all(isinstance(x, str) for x in t[k]):
                bad.append(f"{tid} 的 {k} 应为字符串数组")
                t[k] = []
        if not str(t.get("prompt", "")).strip():
            bad.append(f"{tid} 没有 prompt")
        t["split"] = t.get("split") or "dev"
        if t["split"] not in ("dev", "holdout"):
            bad.append(f"{tid} 的 split 只能是 dev 或 holdout")
        t["files"] = [str((tf.parent / f).resolve()) for f in t["files"]]
        bad += [f"{tid} 的输入文件不存在：{f}" for f in t["files"] if not Path(f).exists()]
    if bad:
        sys.exit("测试集有问题，改好再来：\n  - " + "\n  - ".join(bad))
    if args.work:
        work = Path(args.work).expanduser().resolve()
    else:  # 默认放当前项目里：子 agent 对项目目录通常有写权限，不会逐个弹确认
        cwd = Path.cwd().resolve()
        work = cwd / ".darwin-work" / f"{skill.name}-{datetime.now():%m%d-%H%M%S}"
        if "skills" in cwd.parts or cwd == skill or skill in cwd.parents or not os.access(cwd, os.W_OK):
            work = Path(tempfile.mkdtemp(prefix="darwin-")).resolve()
    if "skills" in work.parts:
        sys.exit("工作目录不要放在 skills 目录下面：里面的 SKILL.md 副本会被当成新 skill 扫出来。")
    if (work / "plan.json").exists():
        sys.exit(f"{work} 已经是一个工作目录。接着用它，或换一个 --work。")
    work.mkdir(parents=True, exist_ok=True)
    (work / ".gitignore").write_text("*\n", encoding="utf-8")
    snapshot(skill, work / "s0")
    plan = {"skill": str(skill), "name": skill.name, "tests": tests}
    (work / "plan.json").write_text(json.dumps(plan, ensure_ascii=False, indent=2), encoding="utf-8")
    d, h = len(pick(plan, "dev")), len(pick(plan, "holdout"))
    print(f"工作目录 W：{work}")
    print(f"原始版快照：{work / 's0'}（已去掉测试集；不在 git 里时，回滚就用它）")
    print(f"测试集：开发集 {d} 条，留出集 {h} 条")
    print(f"下一步：darwin.py run {work} x s0")
    print(f"预计子 agent：只评估 {2 * d + 2} 个；优化跑一轮共 {3 * d + 2 * h + 6} 个（分 6 批并发），每多一轮加 {d + 2} 个")
    if d < 2:
        print("提醒：开发集不足 2 条，一条测试的胜负说明不了什么。")
    if h == 0:
        print("提醒：没有留出集，查不出改动是不是在迎合测试，报告里要写明。")
    if d > 3 or h > 3:
        print("提醒：每多 1 条开发集，每一轮都多 1 个执行者。先用 2 到 3 条跑通，剩下的留着复测。")


def cmd_run(args):
    w, plan = load_plan(args.work)
    tests = pick(plan, args.split, args.tests)
    if not tests:
        sys.exit(f"测试集里没有 split={args.split} 的条目。")
    prompts = []
    for g in args.groups:
        if g != "x" and not re.fullmatch(r"s\d+", g):
            sys.exit(f"组名「{g}」不对：x 是裸跑，s0 是原始版，s1、s2……是第几轮的新版。")
        if g != "x" and g != "s0" and (args.refresh or not (w / g).exists()):
            snapshot(Path(plan["skill"]), w / g)
            print(f"已给 {plan['skill']} 当前内容拍快照：{w / g}")
        elif g not in ("x", "s0") and args.split == "dev" and not same_tree(Path(plan["skill"]), w / g):
            print(f"注意：用的是 {g} 原来的快照，和 skill 当前内容不一样。要测当前内容就加 --refresh。")
        slot = g + ("-holdout" if args.split == "holdout" else "")
        for t in tests:
            out, inp = w / "runs" / slot / t["id"], w / "in" / slot / t["id"]
            for d in (out, inp):
                if d.exists():
                    if not args.redo and any(d.iterdir()) and d == out:
                        sys.exit(f"{out} 里已经有产出。要重跑就加 --redo（只重跑某几条再加 --tests）。")
                    shutil.rmtree(d)
            out.mkdir(parents=True)
            files, names = [], [Path(f).name for f in t["files"]]
            for i, f in enumerate(map(Path, t["files"]), 1):
                dst = (inp / str(i) if names.count(f.name) > 1 else inp) / f.name  # 同名文件分开放
                dst.parent.mkdir(parents=True, exist_ok=True)
                (shutil.copytree if f.is_dir() else shutil.copy2)(f, dst)
                files.append(str(dst))
            readable = (["skill目录"] if g != "x" else []) + (["输入文件"] if files else []) + ["你的产出目录"]
            pf = w / "prompts" / f"{slot}-{t['id']}.md"
            pf.parent.mkdir(exist_ok=True)
            pf.write_text(fill(
                "run", PROMPT=t["prompt"], OUT=out, READABLE="、".join(readable),
                SKILL_LINE=f"\n开始前先完整阅读 {w / g}/SKILL.md，并按它的指引做；它提到的附带文件在同一目录下，需要时再读。\n"
                if g != "x" else "\n不要加载任何skill。\n",
                FILES_LINE=("输入文件：" + "、".join(files) + "\n") if files else ""), encoding="utf-8")
            prompts.append(pf)
    gs, tail = args.groups, " --split holdout" if args.split == "holdout" else ""
    then = f"darwin.py judge {w} {gs[0] if len(gs) == 2 else '<上一保留版>'} {gs[-1]}{tail}"
    dispatch(prompts, "执行者（子 agent）", then + (f"，再运行 darwin.py review {w}" if gs == ["x", "s0"] else ""))


def cmd_restore(args):
    w, plan = load_plan(args.work)
    skill, snap = Path(plan["skill"]), w / args.group
    if not (snap / "SKILL.md").is_file():
        sys.exit(f"没有 {args.group} 这一版快照。")
    keep = w / "replaced" / f"{datetime.now():%H%M%S-%f}"  # 被换下的文件都留一份，不直接覆盖

    def stash(r):
        (keep / r).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(skill / r, keep / r)

    want, back, gone, failed = {f for f in files_in(snap) if f.name != "results.tsv"}, [], [], []  # 运行记录不回滚
    later = set().union(*(files_in(d) for d in w.glob("s[0-9]*") if d.is_dir())) - want
    later = {f for f in later if f.name != "results.tsv"}
    for r in sorted(want | later):
        dst = skill / r
        try:
            if r in later:
                if dst.is_file():
                    stash(r)
                    dst.unlink()
                    gone.append(str(r))
            elif not dst.is_file() or dst.read_bytes() != (snap / r).read_bytes():
                if dst.is_file():
                    stash(r)
                    dst.chmod(dst.stat().st_mode | 0o200)
                dst.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(snap / r, dst)
                back.append(str(r))
        except OSError as e:
            failed.append(f"{r}（{e.strerror}）")
    if not (back or gone or failed):
        print(f"{skill} 本来就和 {args.group} 一致，没有改动。")
        return
    print(f"{skill} 已恢复成 {args.group}。恢复：{'、'.join(back) or '无'}")
    if gone:
        print(f"移走了这一版没有的文件：{'、'.join(gone)}。其中如果有用户自己建的，请移回去。")
    if keep.exists():
        print(f"被换下的内容都在 {keep}")
    if failed:
        sys.exit("这些文件没恢复成功，请手工处理：" + "、".join(failed))


def cmd_review(args):
    w, plan = load_plan(args.work)
    snap = w / args.group
    err, warn, info, _ = check_skill(snap)
    lines = [f"- [{k}] {m}" for k, ms in (("错误", err), ("警告", warn), ("提示", info)) for m in ms
             if "test-prompts.json" not in m and "和目录名" not in m]
    trs = sorted((w / "runs" / args.group).glob("*/transcript.md"))
    pf = w / "prompts" / f"review-{args.group}.md"
    pf.parent.mkdir(exist_ok=True)
    pf.write_text(fill("review", SKILL=snap, RUBRIC=HOME / "references" / "rubric.md",
                       CHECK="\n".join(lines) or "- 没有发现问题", OUT=w / f"e1-{args.group}.md",
                       TRANSCRIPTS="\n".join(f"- {t}" for t in trs) or "- （还没有执行记录，只做读评）"), encoding="utf-8")
    dispatch([pf], "读评者（子 agent）")
    print(f"读评结果会写在 {w / f'e1-{args.group}.md'}")


def cmd_judge(args):
    w, plan = load_plan(args.work)
    a, b = args.groups
    suf = "-holdout" if args.split == "holdout" else ""
    ra, rb, name = w / "runs" / (a + suf), w / "runs" / (b + suf), f"{a}-{b}{suf}"
    tests = pick(plan, args.split, args.tests)
    if not tests:
        sys.exit("没有符合条件的测试。")
    n = args.judges or (1 if a == "x" else 2)
    if args.redo:
        shutil.rmtree(w / "blind" / name, ignore_errors=True)
        (w / "keys" / f"{name}.json").unlink(missing_ok=True)
    make_pairs(ra, rb, w / "blind" / name, w / "keys" / f"{name}.json", n, [t["id"] for t in tests], [w],
               trace=TRACE if a == "x" else VERSIONS)
    ref = w / "blind" / f"{name}-skill自带文件"
    shutil.rmtree(ref, ignore_errors=True)
    for g in (a, b):  # 两版的附带文件都放进来，看不出哪份产出来自新版；不给 SKILL.md：评的是产出，不是文档
        if g != "x":
            shutil.copytree(w / g, ref, ignore=shutil.ignore_patterns("SKILL.md", "README*", "tests", "results.tsv"),
                            dirs_exist_ok=True)
    has_ref = ref.is_dir() and any(f.is_file() for f in ref.rglob("*"))
    vdir = w / "votes" / name
    if vdir.exists():
        shutil.rmtree(vdir)
    vdir.mkdir(parents=True)
    tl = "\n\n".join(f"测试 {t['id']}\n任务：{t['prompt']}\n检查项（共{len(t['checks'])}条）：" +
                     ("".join(f"\n  {i}. {c}" for i, c in enumerate(t["checks"], 1)) or "无") for t in tests)
    prompts = []
    for j in range(1, n + 1):
        d, verify = w / "blind" / name / f"j{j}", has_ref and j == n
        pf = w / "prompts" / f"judge-{name}-j{j}.md"
        pf.write_text(fill(
            "judge", DIR=d, TESTS=tl, VOTE=vdir / f"j{j}.json", READABLE=f"{d}、{ref}" if verify else d,
            VERIFY=f"4. 产出里用到的脚本、参数、文件是否真实存在，到 {ref} 核对；在那里找得到就不算虚构。\n" if verify else ""), encoding="utf-8")
        prompts.append(pf)
    dispatch(prompts, "评委（子 agent）", f"darwin.py tally {w} {a} {b}{' --split holdout' if suf else ''} --log \"<一句话说明>\"")


def cmd_pair(args):
    if args.redo:
        shutil.rmtree(args.out, ignore_errors=True)
        Path(args.key).unlink(missing_ok=True)
    key = make_pairs(args.a, args.b, args.out, args.key, args.judges,
                     args.tests.split(",") if args.tests else None, args.redact, args.seed)
    print(f"已生成 {args.judges} 位评委的盲评材料，各读各的：{'、'.join(str(Path(args.out) / j) for j in key)}")
    print(f"密钥在 {args.key}（a=旧版或裸跑，b=新版或带 skill）。计票前不要打开，也不要给评委。")


def read_ballots(key, votes, totals):
    """校验选票；有问题就列清楚并退出，不出半截裁决。"""
    ballots, absent, problems = {}, [], []
    for jname in key:
        try:
            ballots[jname] = json.loads((Path(votes) / f"{jname}.json").read_text(encoding="utf-8"))
            if not isinstance(ballots[jname], list):
                raise ValueError
        except (OSError, ValueError):
            absent.append(jname)
    if absent:
        sys.exit(f"这些评委的投票文件缺失或没写完整：{', '.join(absent)}（目录 {votes}）。"
                 "只重派这几位，用各自原来的 prompt，已交的票不用重来。")
    per_test, facts, slight, decided = {}, [], 0, 0
    for jname, mapping in key.items():
        votes_ = [v for v in ballots[jname] if isinstance(v, dict)]
        seen = [v.get("test") for v in votes_]
        problems += [f"{jname} 对 {t} 的投票有 {seen.count(t)} 条，应为 1 条" for t in mapping if seen.count(t) != 1]
        problems += [f"{jname} 投了不存在的测试 id：{t}" for t in seen if t not in mapping]
        for v in votes_:
            t = v.get("test")
            if t not in mapping:
                continue
            rec = per_test.setdefault(t, {"b": 0, "a": 0, "tie": 0, "clear": set(), "chk_a": [], "chk_b": []})
            prefer = str(v.get("prefer", "")).strip().upper()
            if prefer not in ("A", "B", "TIE"):
                problems.append(f"{jname} / {t} 的 prefer 是「{v.get('prefer')}」，只能是 A、B 或 tie")
                continue
            rec[mapping[t].get(prefer, "tie")] += 1
            if prefer != "TIE":
                margin = str(v.get("margin", "")).strip().lower()
                if margin not in ("clear", "slight"):
                    problems.append(f"{jname} / {t} 的 margin 是「{v.get('margin')}」，只能是 clear 或 slight")
                    continue
                decided, slight = decided + 1, slight + (margin == "slight")
                if margin == "clear":
                    rec["clear"].add(mapping[t][prefer])
            top = totals.get(t)
            raw = [v.get("A_checks_passed"), v.get("B_checks_passed")]
            if top == 0 or (top is None and not any(raw)):
                raw = []
            for label, n in zip("AB", raw):
                try:
                    n = float(n)
                    if n < 0 or (top is not None and n > top):
                        raise ValueError
                    rec["chk_" + mapping[t][label]].append(n)
                except (TypeError, ValueError):
                    problems.append(f"{jname} / {t} 的 {label}_checks_passed 是「{n}」，应为 0 到 {'检查项总数' if top is None else top} 的数字")
            if str(v.get("fact_claim") or "").strip():
                facts.append(f"{jname} / {t}：{v['fact_claim']}")
    if problems or not per_test:
        print("投票文件有问题，不出裁决。让对应评委补齐或重写后再计票：")
        for x in problems or ["没有任何有效投票"]:
            print("  - " + x)
        sys.exit(2)
    return per_test, facts, slight, decided


def cmd_tally(args):
    plan, old, new, totals, kind = None, args.old_skill, args.new_skill, {}, "e2-dev"
    if args.work:
        w, plan = load_plan(args.work)
        if len(args.groups) != 2:
            sys.exit("要写明比的是哪两组，如 tally <W> x s0，或 tally <W> s0 s1。")
        a, b = args.groups
        hold = args.split == "holdout"
        name = f"{a}-{b}" + ("-holdout" if hold else "")
        key_file, votes = w / "keys" / f"{name}.json", w / "votes" / name
        totals = {t["id"]: len(t["checks"]) for t in plan["tests"]}
        kind = "e2-holdout" if hold else "e2-dev"
        if a != "x" and not hold:
            old, new = w / a / "SKILL.md", w / b / "SKILL.md"
        if not key_file.is_file():
            sys.exit(f"还没有 {name} 这一轮的盲评材料，先运行 judge。")
    elif args.key and args.votes:
        key_file, votes = Path(args.key), args.votes
    else:
        sys.exit("用法：tally <W> <组a> <组b> [--split holdout]，或 tally --key <密钥> --votes <票目录>。")
    key = json.loads(Path(key_file).read_text(encoding="utf-8"))
    per_test, facts, slight, decided = read_ballots(key, votes, totals)

    win = lose = tie = 0
    regress = []
    cast = sum(r["a"] + r["b"] + r["tie"] for r in per_test.values())
    # 「略好」多半是单次运行的波动，不单独算胜负；但每条测试的每一票都倒向同一边，就不像波动了
    sweep = len(per_test) > 1 and cast in (sum(r["a"] for r in per_test.values()), sum(r["b"] for r in per_test.values()))
    print("逐条结果（b=新版或带 skill，a=旧版或裸跑；过半评委选同一边、且不全是「略好」，才算胜负）")
    if sweep:
        print("所有票都投了同一边，这时「略好」也算数。")
    for t, r in sorted(per_test.items()):
        n = r["a"] + r["b"] + r["tie"]
        side = "b" if r["b"] * 2 > n else "a" if r["a"] * 2 > n else ""
        res = {"b": "胜", "a": "负"}[side] if side and (sweep or side in r["clear"]) else "平"
        win, lose, tie = win + (res == "胜"), lose + (res == "负"), tie + (res == "平")
        chk = ""
        if r["chk_a"] and r["chk_b"]:
            ma, mb = statistics.median(r["chk_a"]), statistics.median(r["chk_b"])
            chk = f"  检查项 a={ma:g} b={mb:g}" + (f" / {totals[t]}" if t in totals else "")
            if mb < ma:
                regress.append(t)
        print(f"  {t}: {res}（票 b{r['b']} / a{r['a']} / 平{r['tie']}）{chk}")
    score = f"{win}胜{tie}平{lose}负"
    print(f"\n合计：{score}")
    has_chk = [r for r in per_test.values() if r["chk_a"]]
    sa, sb = (sum(statistics.median(r[k]) for r in has_chk) for k in ("chk_a", "chk_b"))
    top = sum(totals.get(t, 0) for t in per_test)
    if has_chk:
        print(f"检查项通过：a={sa:g} b={sb:g}" + (f"，共 {top} 条" if top else ""))
    if slight:
        print(f"选了边的 {decided} 票里有 {slight} 票只是略好")

    helped = win > lose or (win == lose and has_chk and sb > sa)
    gain = "有用" if helped else "帮倒忙" if lose > win else "有好有坏" if win else "没差别"
    verdict = why = then = ""
    if old and new:
        o, n = Path(old).stat().st_size, Path(new).stat().st_size
        bo, bn = body(old), body(new)
        print(f"SKILL.md 体积：{o} → {n} 字节（{(n - o) / o:+.0%}），其中正文 {len(bo)} → {len(bn)}")
        rest = [{f: (d / f).read_bytes() for f in files_in(d) if f.name != "SKILL.md"} for d in (Path(old).parent, Path(new).parent)] if plan else [0, 1]
        if bo == bn and rest[0] == rest[1]:
            verdict, why = "pending", "只动了 description，盲评看不出好坏，按触发测试裁决"
        elif regress:
            verdict, why = "revert", f"检查项倒退：{', '.join(regress)}"
        elif win > lose:
            verdict, why = "keep", "更好"
        elif lose > win:
            verdict, why = "revert", "更差"
        elif has_chk and sb > sa:
            verdict, why = "keep", f"胜负打平，检查项多过 {sb - sa:g} 条"
        elif len(bn) < len(bo):
            verdict, why = "keep", "效果打平且正文更短"
        else:
            verdict, why = "revert", "效果打平，正文又没有变短，没有证据的改动不保留；其中能用命令证明的硬伤修复，恢复后可以单独补回"
        print(f"裁决：{verdict}（{why}）")
        if plan and verdict == "keep":
            then = "提交这一版。还有没过的检查项就再改一轮，否则验收：" + (
                f"darwin.py run {w} s0 {b} --split holdout" if pick(plan, "holdout") else "没有留出集，直接给用户看 diff 和裁决")
        elif plan and verdict == "revert":
            then = f"darwin.py restore {w} {a}。还有一轮就只留依据最硬的几处再试；不再改就" + ("直接写报告" if a == "s0" else f"拿 {a} 去验收")
    elif kind == "e2-holdout" and args.groups and args.groups[0] != "x":
        bad = lose > win or bool(regress)
        verdict, why = ("reject", f"留出集{'检查项倒退：' + '、'.join(regress) if regress else '变差'}") if bad else ("accept", "留出集没有变差")
        print(f"验收：{'不通过' if bad else '通过'}（{why}）")
        then = "先看输掉或倒退的那条差在哪，是不是改动造成的，再给用户看" if bad else "给用户看 diff、每轮裁决和留出集结果，由他决定留不留"
    else:
        print(f"增益：{gain}")
        if top and has_chk:
            cap = 3 if lose > win else 10 if helped else 6
            d8 = min(cap, round(sb / top * 10))
        else:
            d8 = 2 if lose > win else 5 if win <= lose else 8 if tie or lose else 10
        print(f"维度8（实测表现）：{d8} 分")
        if args.work and args.groups[0] == "x":
            total = read_total(w / f"e1-{args.groups[1]}.md", d8)
            print(f"读评总分：{total:g}/100（只用于找毛病）" if total else "读评总分：读评者还没交，或第一行没按格式写分数")
            then = f"只要评估就写报告；要优化就改 skill，改完 darwin.py run {w} s1" if gain in ("有用", "有好有坏") else "停下来问用户（SKILL.md 第2步的表）"
    if facts:
        print("\n⚠ 有评委提出可核实的事实性指控。先去验证，成立则以事实为准，不看票数：")
        for f in facts:
            print("  - " + f)
    if args.log is not None:
        name = plan["name"] if plan else Path(new or ".").resolve().parent.name
        note = (f"{'→'.join(args.groups)}：" if args.groups else "") + args.log + (f"；检查项{sa:g}→{sb:g}" + (f"/{top}" if top else "") if has_chk else "") + (f"；{why}" if why else "")
        write_log(name, plan["skill"] if plan else None, score, verdict or "baseline", note, kind,
                  Path(args.work).expanduser() if args.work else None)
    if then:
        print(f"\n下一步：{then}")


def body(path):
    """SKILL.md 去掉 frontmatter 的正文；补触发词会让 description 变长，不该算成正文变长。"""
    text = Path(path).read_bytes().replace(b"\r\n", b"\n")
    return re.sub(rb"\A---\n.*?\n---\n", b"", text, count=1, flags=re.S).strip()


WEIGHTS = {1: 7, 2: 12, 3: 12, 4: 6, 5: 18, 6: 4, 7: 12, 8: 23, 9: 6}


def read_total(path, d8):
    try:
        line = next(x for x in path.read_text(encoding="utf-8").splitlines() if x.strip())
    except (OSError, StopIteration):
        return None
    got = {int(k): float(v) for k, v in re.findall(r"\b([1-9])\s*[=：:]\s*(\d+(?:\.\d+)?)", line)}
    got[8] = d8
    if set(got) != set(WEIGHTS) or not all(0 <= v <= 10 for v in got.values()):
        return None
    return round(sum(WEIGHTS[k] * v for k, v in got.items()) / 10, 1)


def write_log(name, skill, score, status, note, kind, work):
    commit = "-"
    if skill:
        try:
            r = subprocess.run(["git", "-C", skill, "rev-parse", "--short", "HEAD"], capture_output=True, text=True, timeout=10)
            commit = r.stdout.strip() if r.returncode == 0 and r.stdout.strip() else "-"
        except (OSError, subprocess.SubprocessError):
            pass
    row = "\t".join(re.sub(r"[\t\r\n]+", " ", str(x)) for x in (
        datetime.now().strftime("%Y-%m-%dT%H:%M"), commit, name, "-", score, status, "-", note, kind)) + "\n"
    head = "timestamp\tcommit\tskill\told_score\tnew_score\tstatus\tdimension\tnote\teval_mode\n"
    for path in filter(None, (HOME / "results.tsv", work and work / "results.tsv")):
        try:
            fresh = not path.exists() or path.stat().st_size == 0
            with open(path, "a", encoding="utf-8") as f:
                f.write((head if fresh else "") + row)
            print(f"已记入 {path}")
            return
        except OSError:
            continue
    print("results.tsv 写不进去，把这一行交给用户保存：\n" + row)


def main():
    for stream in (sys.stdout, sys.stderr):  # Windows 控制台默认编码打不出中文
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8", errors="replace")
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    split = dict(choices=("dev", "holdout"), default="dev", help="开发集或留出集，默认 dev")

    c = sub.add_parser("check", help="零 token 体检")
    c.add_argument("paths", nargs="+", help="skill 目录，或装有多个 skill 的目录")
    c.add_argument("--json", action="store_true")
    c.add_argument("-v", "--verbose", action="store_true", help="展开所有 skill 的明细")
    c.add_argument("--top", type=int, default=10)
    c.set_defaults(fn=cmd_check)

    c = sub.add_parser("new", help="建工作目录、拍原始版快照、核对测试集")
    c.add_argument("skill", help="要评估或优化的 skill 目录")
    c.add_argument("--tests", help="测试集路径，默认 <skill>/test-prompts.json")
    c.add_argument("--work", help="工作目录；默认建在当前目录的 .darwin-work/ 下，当前目录在 skills 里或不可写时改用系统临时目录")
    c.set_defaults(fn=cmd_new)

    c = sub.add_parser("run", help="备好执行者的 prompt、输入和产出目录")
    c.add_argument("work")
    c.add_argument("groups", nargs="+", help="x=裸跑，s0=原始版，s1、s2……=第几轮的新版（自动给 skill 当前内容拍快照）")
    c.add_argument("--split", **split)
    c.add_argument("--tests", help="只备这些测试 id，逗号分隔")
    c.add_argument("--redo", action="store_true", help="清掉这几条已有的产出重跑")
    c.add_argument("--refresh", action="store_true", help="重新拍这一组的快照（skill 又改过时用）")
    c.set_defaults(fn=cmd_run)

    c = sub.add_parser("restore", help="把目标 skill 恢复成某一版快照")
    c.add_argument("work")
    c.add_argument("group", help="s0=原始版，s1……=第几轮的版本")
    c.set_defaults(fn=cmd_restore)

    c = sub.add_parser("review", help="备好 9 维读评的 prompt")
    c.add_argument("work")
    c.add_argument("group", nargs="?", default="s0")
    c.set_defaults(fn=cmd_review)

    c = sub.add_parser("judge", help="备好盲评材料和评委 prompt")
    c.add_argument("work")
    c.add_argument("groups", nargs=2, metavar=("a", "b"), help="a=旧版或 x，b=新版")
    c.add_argument("--split", **split)
    c.add_argument("--tests", help="只评这些测试 id，逗号分隔（有一条怎么也跑不完时用）")
    c.add_argument("--judges", type=int, help="默认：对裸跑 1 位，新旧版 2 位")
    c.add_argument("--redo", action="store_true", help="作废这一轮已有的盲评材料和选票，重新配对")
    c.set_defaults(fn=cmd_judge)

    c = sub.add_parser("tally", help="计票并给出裁决")
    c.add_argument("work", nargs="?")
    c.add_argument("groups", nargs="*", help="和 judge 用同样的两组")
    c.add_argument("--split", **split)
    c.add_argument("--log", metavar="说明", help="把这次结果记进 results.tsv，说明写这一轮的假设")
    c.add_argument("--key", help="不用工作目录时：密钥文件")
    c.add_argument("--votes", help="不用工作目录时：票目录，内含 j1.json、j2.json……")
    c.add_argument("--old-skill", help="不用工作目录时：旧版 SKILL.md")
    c.add_argument("--new-skill", help="不用工作目录时：新版 SKILL.md")
    c.set_defaults(fn=cmd_tally)

    c = sub.add_parser("pair", help="只做盲评配对（judge 的底层）")
    c.add_argument("--a", required=True, help="旧版或裸跑的产出目录，下面每条测试一个子目录")
    c.add_argument("--b", required=True, help="新版或带 skill 的产出目录")
    c.add_argument("--out", required=True, help="盲评材料输出目录（给评委看）")
    c.add_argument("--key", required=True, help="密钥文件路径（不能在 --out 里面）")
    c.add_argument("--judges", type=int, default=2)
    c.add_argument("--tests", help="只取这些测试 id，逗号分隔")
    c.add_argument("--redact", action="append", default=[], help="额外要从产出里抹掉的路径；可重复")
    c.add_argument("--seed", type=int, default=None)
    c.add_argument("--redo", action="store_true", help="作废已有配对重来")
    c.set_defaults(fn=cmd_pair)

    args = ap.parse_args()
    args.fn(args)


if __name__ == "__main__":
    main()
