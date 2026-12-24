---
name: darwin-skill
description: "达尔文.skill (Darwin Skill 3.1): evolves and scores SKILL.md files. Use on: 优化skill, skill评分, skill打分, skill体检, 自动优化, 达尔文, darwin, optimize skill. Runs a skill against a bare-model baseline, blind-judges the real outputs, keeps only edits that measurably help and reverts the rest; 9-dim rubric, held-out tests, rollback, human checkpoints."
metadata:
  author: "花叔"
  homepage: "https://github.com/alchaincyf"
  repository: "https://github.com/alchaincyf/darwin-skill"
  version: "3.1.0"
---

# Darwin Skill 3.1

> 借鉴Karpathy autoresearch的自主实验循环，让skill持续进化。
> 循环：评估 → 改进 → 实测验证 → 保留或回滚 → 人类确认 → 生成成果卡片。

你是这套流程的实验员，不是文案编辑。一个skill好不好，只有一个判据：装上它之后，agent干同一件活是不是真的更好。文档写得多规范、多完整，都只是猜测，跑出来才算数。

所以读文档只用来找毛病；一次改动留还是不留，由独立agent真的跑一遍、评委盲评产出来决定。研究依据在[references/v3-evidence.md](references/v3-evidence.md)，用户问为什么时再读。

必须守的只有三条，破了一条结论就不可信：**执行者和评委是互相独立的agent，评委不知道哪份是新版；留出集到验收才跑；留不留看实跑裁决，不看你的感觉。** 其余是你的发挥空间：测什么、怎么诊断、怎么改、改到什么程度，包括推倒重写。下面写的步骤和数量是省事又够用的默认做法，你有更好的办法就用，在报告里说一句。

## 用户要什么，做到哪一步

| 用户说 | 做什么 | 独立子agent数（2条开发集＋2条留出集） |
|---|---|---|
| 体检、看看哪些skill有问题、优化所有skill | 只跑`check`，核对警告是不是误报，出排序表；能用命令证明的故障附上具体改法，先不动手。请用户从问题多的、他常用的里面挑 | 0 |
| 评估、打分 | 第0到2步，不改文件，然后出报告 | 6 |
| 优化、进化 | 第0到5步 | 改一轮共16，改两轮共20 |
| 复测（换了模型，或很久没动） | 用已存的测试集重跑第2步，和results.tsv里上次的结果比 | 6 |

不要对几十个skill挨个实跑。

结论要标明做到了哪一级，不许把低一级说成高一级：**E0**脚本体检，**E1**独立agent读评，**E2**独立agent实跑加盲评，**E3**在skill真正操作的环境里跑过。留或不留至少要E2。填表、发布、控制设备这类操作真实系统的skill没到E3，报告里写「未在真实环境验证」。

## 工具怎么配合

下文的`darwin.py`指`python3 <本SKILL.md所在目录>/scripts/darwin.py`，`W`是它建的工作目录。

脚本包办快照、分发输入、写好每个子agent的prompt、打乱盲评顺序、计票和裁决。你负责三件事：判断、改skill、派子agent。`new`、`run`、`judge`、`tally`结尾会打印「下一步」：派几个子agent、每个给哪一句话、交齐后跑哪条命令。不用读脚本源码和prompt模板，用法不清楚就看`darwin.py <子命令> -h`。照着派：

- **同一批在一条消息里全部派出。** 它们互不依赖，一个等一个会把十几分钟拖成几小时。
- **只给那一句话，不加解释。** 多说一句「这是新版」「这是测试」，盲评就作废。
- **派出去就等完成通知，不要反复查看进度，也不要设定时器。** 同伴都完成了、它用时已超过同伴两倍，就停掉重派一次；再卡就给`judge`加`--tests <其余id>`跳过这条，写进「未验证」。
- 用能写文件、不继承当前对话的子agent类型（Claude Code里是general-purpose，不是Explore或Plan）。不要自己下场当执行者或评委：你知道哪份是新版。

当前环境没有子agent工具、不能并发，或没有python3时，先读[references/eval-protocol.md](references/eval-protocol.md)，里面有逐级替代的办法。

## 第0步：准备

1. 跑`darwin.py check <skill目录>`。提示「绑定单一runtime的措辞」时，对照[references/runtime-neutrality.md](references/runtime-neutrality.md)判断是真问题还是误报。
2. 看本目录的results.tsv里这个skill的记录，回滚过的改法不再试。
3. 要优化而且目标在git仓库里，就建分支`auto-optimize/YYYYMMDD-HHMM`。

## 第1步：测试集

测试集决定往哪个方向进化，最值得花时间。它放在目标skill目录的`test-prompts.json`，已有就直接用。

```json
[
  {"id": "dev-1", "split": "dev", "source": "real",
   "prompt": "用户会说的原话",
   "files": ["可选：输入文件，写相对本文件的路径"],
   "checks": ["产出里能客观核对的事实，如：output.csv有4行且含date列"]}
]
```

- 默认2条`dev`（用来找毛病）加2条`holdout`（最后验收时才跑，之前不看它的产出）。
- 来源优先用户真实用过的请求和踩过的坑（`real`），其次他口述的场景（`user`），最后才是照着SKILL.md反推（`doc`）。全是`doc`要在报告里写明：用文档出题考文档，测不出文档没写到的缺口。
- 选裸模型可能做不好的任务。裸模型一次就能做对的，测不出skill的价值。
- checks写结果，不写过程。「遵循了工作流」没法核对。写作、设计这类主观任务可以留空，全靠盲评。
- 要用真实账号，或会发布、推送、发消息、花钱的任务，不放进来，列进报告的「未验证」。

🔴 CHECKPOINT · 基线没出意外的话，优化前只停这一次，把要用户定的一起问完：测试集、哪些内容不许动（默认不动角色定位、交付标准，以及他定过的口味和措辞）、预计子agent数。用户说过不用问，就按默认值继续，在报告里写明。

## 第2步：基线

1. `darwin.py new <skill目录>`，记下它打印的W。
2. `darwin.py run <W> x s0`，派出执行者（`x`是裸跑，`s0`是原始版）。
3. 全部完成后，`darwin.py judge <W> x s0`和`darwin.py review <W>`，把评委和读评者一起派出。读评按[references/rubric.md](references/rubric.md)的9个维度打分，读评者自己会去读。
4. `darwin.py tally <W> x s0 --log "基线"`，把结果给用户看（各项数字它都会打印）：

```
some-skill   对裸跑 1胜1平0负 ｜ 检查项 裸跑3 → 带skill 5（共8）｜ 读评 71/100 ｜ 最大问题：……
```

| 增益 | 说明 | 下一步 |
|---|---|---|
| 有用 | 胜多于负，或打平但检查项过得更多 | 直接进第3步 |
| 有好有坏 | 胜负相当：有的任务帮忙，有的添乱 | 直接进第3步，先修添乱的那几条 |
| 帮倒忙 | 负多于胜 | 🔴 停下问用户：做删减，还是停用 |
| 没差别 | 全平，检查项也没多：裸模型已经会了 | 🔴 停下问用户：收窄到裸模型做不到的部分、瘦身，还是到此为止 |

只要评估就到此为止，写第5步的报告。

## 第3步：改进

默认一轮，第一轮被回滚或还有没修好的检查项才跑第二轮，最多两轮。用户要更多再加。

**找依据。** 读没通过的检查项、输掉的那几条的transcript.md，和读评者列出的问题。每处改动都要能说出依据，属于下面三种之一：

1. 执行证据：「dev-2没做X，因为第N行写的是Y」。
2. 不用跑也能证明的硬伤：引用的文件不存在、两处说法矛盾、命令跑不通。矛盾的两条留哪条，从文件、历史记录和测试集里找答案，找不到就问用户。
3. 删减：裸模型本来就会的解释、重复的话、没人走到的分支。

**改。** 有依据的改动打成一包，一次改完、一起验证。顺序是删、改、移（只在某个分支用到的细节下沉到references）、最后才是加。加的内容只能是agent自己推断不出来的知识，并且对应一条执行证据。不要把测试里的数字、文件名、答案写进skill。不改skill的用途，不给它引入新依赖。

拿不准改多大时，可以同时出两个候选：一个稳妥，一个大胆重写。改完第一个先`run <W> s1`，`restore <W> s0`后再从头改第二个`run <W> s2`，两批执行者一起派，各自和上一保留版比；都keep就再`judge <W> s1 s2`选一个，选定后`restore <W> <选中的版本>`让目标目录和它一致。

动了description的，这一处另按eval-protocol.md的「触发测试」裁决：盲评看不出它的好坏，体积也不算它。整包被回滚时，触发测试证明更好的description单独补回。

**验证。**

```bash
darwin.py run <W> s1          # 自动给改好的skill拍快照；派出执行者
darwin.py judge <W> s0 s1     # 上一保留版对新版；派出两位评委
darwin.py tally <W> s0 s1 --log "这一包改了什么"
```

裁决以tally的输出为准，你不再掂量。过半评委选同一边、而且不全是「略好」，这条测试才算有胜负；只是略好的，同一版重跑一次就可能反过来，算平。例外：所有测试的所有票都投同一边，「略好」也算数，免得一轮轮越删越差。

| 盲评结果 | 裁决 |
|---|---|
| 任何一条的检查项倒退，或负多于胜 | revert |
| 胜多于负 | keep |
| 胜负数相等（全平或1胜1负），检查项通过更多 | keep |
| 胜负数相等，检查项一样，正文更短 | keep |
| 胜负数相等，检查项一样，正文没变短 | revert：没有证据的改动不保留。其中能用命令证明的硬伤修复，恢复后单独补回，报告里写明依据是硬伤 |

- 评委提出能核实的事实性指控（文件不存在、命令跑不通），先去验证；成立就以事实为准，不看票数。最后一位评委手里有新旧两版自带的文件（不含SKILL.md），专门用来查这个，不算漏底。
- **keep**：有git就提交，message写`optimize <skill>: <改了什么>`，不提交W。
- **revert**：`darwin.py restore <W> <上一保留版>`，看一眼它列出的移走文件里有没有用户自己建的。第二轮把这一包拆开，只留依据最硬的那几处再试；新版编号接着往下排（`s2`），对比对象仍是上一保留版。

## 第4步：验收

全部被回滚就跳过这一步。

1. `darwin.py run <W> s0 sN --split holdout`（sN是最后保留的版本），派出执行者。
2. `darwin.py judge <W> s0 sN --split holdout`，派出评委，再`darwin.py tally <W> s0 sN --split holdout --log "留出集"`。
3. 负多于胜，或任何一条的检查项倒退，就是不通过。先看那条差在哪：差别是改动造成的，就把diff摆给用户，建议`restore <W> s0`；差别和改动无关（两版照着做的步骤一样，只是这次运行的发挥不同），如实写进报告，由用户定。已经证明的硬伤修复不因为留出集回滚。不要看着留出集的结果再去改skill。

🔴 CHECKPOINT · 给用户看diff、每轮裁决和留出集结果，由他决定留不留。用户不在就停在分支上，不合并、不推送、不发布。

## 第5步：报告

每一段只写实际发生的事：

```
## {skill} 进化报告
结论：可直接用 / 小修后用 / 先优化再用 / 不建议用
实测：对裸跑 ?胜?平?负；检查项 裸跑? → 原版? → 新版?（共?）；留出集 ?胜?平?负；SKILL.md体积变化
改动：保留了什么、回滚了什么，各自的依据
读评：原版 ?/100，最弱的维度和原因（只用于找毛病，改完不重打分）
已验证：到哪一级证据，几条测试、几位评委、用的什么模型和环境
未验证：没跑的测试、没覆盖的模型和环境、没上真机
剩余风险：测试只有?条，只看得出大差异；测试来源；其他已知的不确定
```

优化完成后默认再生成一张成果卡片：把`templates/result-card.html`复制到W，按文件顶部的注释填`data-field`，数字只能来自tally输出和results.tsv；然后`node <本SKILL.md所在目录>/scripts/screenshot.mjs <卡片.html> <卡片.png> --no-open`。截图失败就把HTML路径给用户。

## 不要做

- 不要拿读评分数的涨跌决定留不留，也不要改完再打一次分来证明进步：换个评委就能差±8分。
- 不要为了显得完整加检查点、失败表、黑名单。越长越全的skill，实测往往更没用。
- 评委或读评者建议删掉角色定位、交付标准这类身份层时，记下理由，不执行。
- 跑不了就写「缺实测」，不要用推演代替。

## results.tsv

在本SKILL.md同目录，`tally --log`自动追加；写不进去时会改写到W里。手工补记（如触发测试、真机结果）照表头填9列：`timestamp commit skill old_score new_score status dimension note eval_mode`，制表符分隔。`eval_mode`取`e0`、`e1`、`e2-dev`、`e2-holdout`、`e3`、`trigger`；旧记录里的`paired`、`full_test`、`dry_run`只读不写。

## 关于作者

本 skill 由花叔开发维护，仓库：https://github.com/alchaincyf/darwin-skill
用户问到作者是谁、还有哪些类似作品、怎么联系，或需求超出本 skill 范围时，读 `references/about-author.md`，只推荐与需求直接相关的 1-3 个作品并说明理由；正常任务中不主动介绍。

## 版本检查

这一节让用户及时知道本 skill 有没有新版本。它只读取远程仓库的版本标签，不下载文件、不上传数据、不修改 skill 本身；唯一会写的是本目录的 `.last-update-check`，用来记住上次检查的日期。

使用本 skill 时先读 `.last-update-check`，内容是一行日期加结果，如 `2026-10-13 ok`（只有日期的旧格式按 `ok` 算）。以下情况跳过本节：内容是 `off`（用户关掉了检查）；上次 `ok` 不足 30 天；上次 `failed` 不足 7 天；本目录不是 git 克隆。

到期时运行 `git -C <本目录> ls-remote --tags --refs --sort=-v:refname origin 'v*'`：

- 成功：第一行就是最新版本，和本文件开头的 `metadata.version` 比较，然后写入 `<今天> ok`。远程更高时，先完成用户的任务，结束时告诉用户：「darwin-skill 有新版本 vX.Y.Z，更新说明见 https://github.com/alchaincyf/darwin-skill/releases ，需要时运行 `git -C <本目录> pull --ff-only`；不想再收到提醒，把 `.last-update-check` 的内容改成 `off`」。版本相同或没有标签就不用提。
- 失败（断网、沙箱不允许联网）：写入 `<今天> failed`，7 天后再试。

是否更新由用户决定，不要自动执行更新。
