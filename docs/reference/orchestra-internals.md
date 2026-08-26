# 内部机制 — live 边界与实现细节

> 规则本体在根 `ORCHESTRA.md`；本文说明 runner/transport、state、监督与 Git 的**实现边界**。
>
> 这是**参考层**文档：新会话不默认读，需要时 grep。

## State-first 连续性

- `session_board.md` 描述任务/cwd/项目、owner、状态和 blocker；**tmux 提供 live 存活事实**。
- `resume` / `pending` / `decisions` / `handoff` / `changes` 与 Git diff/commit 是继续工作的**实质依据**。
- fresh 管家、PB 或 worker 冷读上述事实后即可接班。**native transcript ID 不是 board 主键、不是权限凭据、不是验收门、不是 closeout 前置。**

**为什么把 native resume 降级**：会话记录属于某个具体运行时，换一个运行时就不存在；而任务不该因此断掉。把「继续工作的依据」全部收敛到文件与 Git 事实之后，任何运行时的 fresh 会话都能接手，native resume 退化成一个可有可无的便利，坏了也不阻塞。

## 运行时选择与命名

- 启动命令是**部署配置**（写在 `orchestra.local.conf`），不是第二套 provider 工作流。selector 只决定送入 tmux pane 的启动命令，**不改变** cwd、命名、来源校验、transport、board 或监督生命周期。
- dry-run 与成功 receipt 都打印可辨识的 agent 标签；自定义 argv 只显示占位标签，避免回执泄露配置参数。
- 新 session 名使用**稳定任务基名**并固定追加初始 `-L0-F1`；**不编码 provider、账号或扫描频率**。运行后仅 F 档可由监督 daemon 自适应调整。
- 目标解析 **exact-first**；`resolve-target.sh` 对尚存活的历史名仅保留唯一匹配兼容，不为 fresh 任务生成这些名。

## Prompt transport

`prompt-transport.sh` 被 `tspawn` / `tpush` / `talk` 共用，**不存在第二套投递通道**。它负责：

1. 只读快照、空内容 / NUL / UTF-8 校验；
2. bytes / SHA-256 指纹与 tmux buffer save-back 比对；
3. bracketed paste 与末行/折叠内容识别；
4. idle / choice / busy / fatal 界面分类；
5. 单次 Enter 与**提交状态确认**。

任一环节不可证明完整性时 **fail closed**；安全失败不得降级成裸 tmux paste。

### 🔴 `submit=ready` 的确切语义（会假阳性，务必读完）

**`submit=ready` 只证明「内容已贴进对端输入框」，不证明「已提交」，更不证明「对端已开始处理」。**

实测反例：`tpush` 回报 `submit=ready attempts=1`、`pushed 44 行`，但目标会话
**transcript 45 分钟零消息、目录 10 分钟零文件改动**，pane 上满屏是那条内容却
**无输入框边框、无 spinner** —— 内容贴进去了，Enter 没生效，对端**卡死约 35 分钟**。
补一次 `tmux send-keys Enter` 后立即恢复。

**判断对端是否真的收到并在干活，权威信号只有三个之一**：

1. **对端的实际回执**
2. **对端 transcript 出现新消息**
3. **对端的产出物有变化**（文件、commit、日志）

**派出重要指令后，若预期时间内没有上述任一信号，去看一眼**，不要默认它在干活。

> **为什么这个误报特别危险**：「在干活」和「卡死」在回执上长得**一模一样**。
> 成功回执描述的是**发送方做完的事**，不是**接收方发生的事**——两者之间隔着一个
> 你看不见的 UI 状态机。这类信号的失效模式不是报错，是**安静地报成功**。

**为什么值得一个 1000+ 行的库**：往另一个交互式 CLI 的输入框里塞文本，失败模式比想象中多——多行内容被当成多次提交、粘贴触发了自动补全、目标正忙于是内容拼到半截命令后面、UTF-8 在 tmux buffer 里被截断、Enter 被吞导致 prompt 停在输入框里没提交。这些都不会报错，只会**静默地把任务派歪**。把校验、指纹回读和提交确认集中到一个库里，是唯一能让「派单」这个动作可信的办法。

## 监督 daemon 档位

单 daemon + keeper wrapper（15s 自动 respawn）。**watchlist = tmux session 名后缀本身**，没有独立注册表文件：daemon 枚举 `^${SESSION_PREFIX}` 的 session，按名字尾巴 `-L<n>-F<n>` 解码两个档位。没有完整后缀的 session daemon **不管**（opt-in）。

**trust 档（撞权限框怎么处理）**：

| 档 | 适用 | 行为 |
|---|---|---|
| `L0` | service worker / 显式信全档 | 秒自动按 Yes，不 extract 不 escalate |
| `L1` | 业务 worker | safe 清单内自批；不安全（含 `rm -rf`、`sudo` 类高危否决）→ 直连管家等人决策。throttle cooldown 30s |
| `L2` | 业务 worker | 同 L1，cooldown 60s |

> L1/L2 行为已合一，**现仅 cooldown 不同**。早期 L2 会经一个常驻 monitor 会话跑 LLM 判断，两周观测下来那层判断几乎全是只读自批、零真高危升级，于是砍掉中转，safe 清单 + 管家兜底就够。

**freq 档（多久扫一次）**：`F0`=5s / `F1`=8s / `F2`=30s / `F3`=600s / `F4`=3600s，让 daemon 对深 idle worker 自适应降频。

**横幅自动恢复**（长跑必备）：CLI 偶发服务端/网络临时错误横幅（限流、`529 Overloaded`、`ECONNRESET`、socket 断、Stream idle timeout）会停住等人。daemon 检测到 → **指数退避**（30→60→120→240→300s 封顶）后发一段续写 prompt。首次检测**先等一个退避间隔**给 CLI 自身 retry 留机会，横幅消失自动 reset 退避态。安全门控：**仅当输入框空闲时才发**，绝不拼到用户半截输入后面；卡横幅的 worker 记录冻结时**钉死 F1**，不被误判深 idle 降频冻死恢复。

**daemon 自身 fail-fast**：健康检查连挂 5 次或 flock 连挂 10 次 → `exit 99` 自杀（keeper 抓到判定致命，停 respawn 并写状态文件）。主 tick 末尾 atomic write `var/sentinel/state.json`，`peek` 直接读不重新 scrape。

**两层命名（治后缀漂移）**：`-L<n>-F<n>` 后缀只活在 **tmux 真名**（daemon 物理层单一真相，会随自适应降频漂）。**board / 工具 / 文档 / 对话间一律用剥后缀的「基名」**（`board_basename` normalize，幂等）。否则以「带后缀全名」做 board 主键的地方会留同一 worker 的多个变体行。

## Board 机械层

- `scripts/lib/board/` 是唯一 board 写原语所在地，内含结构/行数/安全写检查；顶层只暴露 `board <子命令>` 一个名字。
- `board drift-fix` 直接取 tmux session 集和 board 活跃集比对，**不经任何 dashboard 或 transcript 反查**：
  - **A** = tmux 有 / board 无
  - **B** = board 有 / tmux 无
  - **C** = live 但时间戳过期
  - **D** = 完成行仍留活跃段
- 自动修复前必须读完 tmux/board、校验表头、行结构、名称和唯一性。**预检失败零写入**；每个 helper 写入仍各自 fail closed。
- root board 保留全体活跃行；子 worker 收工历史可按 `.orchestra/projects.conf` 路由到项目板。

## Git 工具链

编队根和各被管项目是**独立 Git root**。git wrapper 按 cwd 锚定目标仓，负责白名单、锁、author、危险操作阻断和已有 auto-push 约定。

### `add-commit`

```bash
${GIT_WRAPPER} add-commit path/one path/two -m 'type: 描述'
```

- **显式路径**，不使用 `add .` / `add -A`。
- 同主题合并，不同主题拆开；**跨仓分 commit**。
- 同文件 writer 互斥；工作树中的他人 dirty 不能进本 commit。
- commit 失败**停止**，不 amend、reset 或换方式绕过。

### Workflow metadata piggyback

`butler_decisions`、`session_board`、`notifications`、公共/项目 `claude_changes` 的 helper 写入是 **Edit-only**。`add-commit` 可按已有 sweep 规则在业务 commit 中捞带**允许的**工作流元数据并加 `Workflow-Sweep` trailer。

这**不授权广泛 stage**，也不能捞带 `resume`/`pending`/源码。提交前 staged 区已有内容，或工具准备加入 allowlist 外文件时，**必须停止**。

`Bundled-Workspace-Changes-From` trailer 是 race 嫌疑的**事后证据**，不是允许偷带他人修改的许可。

> **race trailer 是怎么来的**：多 worker 并行 commit 时，`add` 和 `commit` 之间的窗口里工作树可能被别的 worker 改动，于是 commit 里混进「幽灵字节」。脚本层检测到 stage 之外仍有 modified 文件就自动注入这条 trailer，让 `git log` 显式记录归属，事后可查。真正的解法是 `add-commit` 原子动词（锁罩着 stage+commit），trailer 只是兜底证据。

## 共享资源 route 契约表

需要把同一份代码在多个执行端（多台设备、多个模拟器、多个独占端口段）上并行跑时，把每个「执行位」写成 registry 里的一行**契约**，而不是散在脚本里的 if 分支：

- 一行 = 一个 route 的完整 identity：名称、类型、绑定、工作区路径、私有缓存/构建目录、**独占端口段**、日志/产物落点。
- 消费方（构建、安装、日志采集）必须**逐动作钉死 route**，禁止使用全局默认通道（默认端口、默认 target）。
- 逐对**互斥校验**：任意两行的 identity、路径、端口段都不得重叠；registry 文件缺失即视为未就绪，一切 consumer **fail closed**。
- registry 只描述「有哪些执行位」；**谁在用**是另一件事，真相在 `resource-ownership.md` 台账（唯一 writer 是调度者，见 `ORCHESTRA.md`「共享资源单账本」）。保留下来的运行态（还开着的模拟器、还连着的设备）**不等于**所有权。

### ⚠️ 台账答「谁在占」，不答「能不能用」——这是两个问题

`resource-ownership.md` 的 `FREE` 只说明**没人占**，它**不蕴含设备在线可用**。
把这两件事读成一件会出事故：台账记 `FREE`，实测设备根本不在总线上，
而读者照着 `FREE` 就开工了。

更隐蔽的一种：台账记录**停在若干天前**、无人复核，`FREE` 仍然醒目地摆在那里。
**陈旧的 `FREE` 和新鲜的 `FREE` 长得一模一样。**

⇒ 需要的话就再加一个**独立的可用性探针**，它与台账**各有唯一 writer、互不代写**：

| | 回答的问题 | 取值 | writer |
|---|---|---|---|
| 所有权台账 | **谁在占** | `FREE` / `IN_USE` | 调度者 |
| 可用性探针 | **能不能用** | `AVAILABLE` / 不可用 / **未探测** | 探针脚本 |

关键是探针必须有 **`UNKNOWN_NOT_PROBED`** 这个第三态。二值化会把「没探过」
压成「不可用」或「可用」，两种压法都在撒谎；显式的第三态才能让读者知道
**这条记录的沉默是因为没测，不是因为测过没问题**。

**本模板只回流这个范式，不含任何具体设备的 registry 实体**——那部分绑死在具体机器名、端口和凭据上，对别人没有意义。

## Install 与退役

- `scripts/install.sh` 向 `${ORCH_BIN_DIR}` 生成**转发 launcher**（`exec` 薄壳，天然兼容 runtime 自定位）。
- 需要在依赖挂掉时仍能跑的救活类工具（如 `sshfs-check`）走 **inline_launcher**：install 时把目标全文 inline 进 launcher，`source` 行替换为库内容。
- 删除时**只处理由本 install.sh 生成的 launcher**；其他根或人工文件 fail closed。

> ⚠️ 退役脚本改名后，旧名要留薄 shim 转发（**不装 launcher**），并把全仓调用点/文档改新名，否则存量 daemon 与文档会继续调用已消失的名字。
