# Known Pitfalls — 项目踩过的坑

> **用途**：收纳**域特定**、需要排查时才用得上的坑点。ORCHESTRA.md「常见坑」段只放高频日常会撞的（5-10 条核心），其余沉到这里。
>
> **读者**：主要给 Claude 用 —— 排查问题前先 grep 这里。新会话开头**不需要**默认读这个文档，只在碰到 UI / 原生 / 构建 / SDK 类诡异问题时主动查。
>
> **怎么用**：
> - 想搜 splash / 闪屏问题 → `grep -i splash docs/ai-workflow/known_pitfalls.md`
> - 想搜 iOS 原生问题 → `grep -i ios docs/ai-workflow/known_pitfalls.md`
> - 想搜某个 SDK → 用 SDK 名 grep
>
> **怎么写**：
> - 每条按「现象 → 根因 → 修复」三栏式
> - 标题含可 grep 的关键词（错误信息 / SDK 名 / 文件路径 / 平台名）
> - 修复方案要带具体代码 / 配置 diff，让下次撞到能直接抄
> - 关联 GitHub issue / 文档链接如果有，附上方便交叉验证
> - 修复了/不再相关的坑：**不要删**，挪到底部「已不再相关」段并标日期，保留历史价值
> - 新坑加到对应段的最上面（新的在上）

---

## 工具链 / Shell 层

<!-- 工作流脚本自身的坑点 -->

### `$var` 紧贴中文/全角字符 → 变量名被吞，展开成空 + 留下残字节

**现象**：board 行、日志摘要里出现乱码，形如 `管家派单 ��jsonl=待补` ——
本该是 `管家派单 17:23；jsonl=待补`。更隐蔽的后果是**下游 grep 全线失效**：
BSD grep（macOS）遇到非法 UTF-8 字节序列会直接放弃匹配，于是
`board refresh` / `board move-history` 报「不在活跃对话段」，
而板上明明有那一行。

**根因**：bash 在展开 `$hhmm；` 时，把全角分号 `；`（`ef bc 9b`）的首字节
`ef` 当成了变量名的一部分，去查一个叫 `hhmm\xef` 的变量 —— 未定义，
于是整段展开为空，只把剩下的 `bc 9b` 两个孤立字节原样留在输出里。
`（`、`：`、`→` 等全角标点同理。**不报错、不告警**，只是安静地写出坏数据。

**修复**：紧贴非 ASCII 字符的变量一律加花括号。

```bash
# ❌ 坏
row="| \`$session\` | $task | 🟢 active | 管家派单 $hhmm；jsonl=$jsonl |"
echo "❌ 未知 status: $STATUS（仅支持 🟢/🟡/🔴/⚫/⚪）"

# ✅ 好
row="| \`${session}\` | ${task} | 🟢 active | 管家派单 ${hhmm}；jsonl=${jsonl} |"
echo "❌ 未知 status: ${STATUS}（仅支持 🟢/🟡/🔴/⚫/⚪）"
```

**全仓自查**（正则：`$` + 标识符 + 紧跟非 ASCII）：

```bash
grep -rnP '\$[A-Za-z_][A-Za-z0-9_]*(?=[^\x00-\x7f])' scripts/ init.sh
# macOS 无 grep -P 时用 python3：
python3 -c "
import re,sys,io,glob
pat=re.compile(r'\\\$([A-Za-z_][A-Za-z0-9_]*)(?=[^\\x00-\\x7f])')
for f in glob.glob('scripts/**',recursive=True):
    try: txt=io.open(f,encoding='utf-8').read()
    except Exception: continue
    for i,l in enumerate(txt.splitlines(),1):
        if not l.lstrip().startswith('#') and pat.search(l): print(f,i,l.strip()[:80])
"
```

**为什么值得单列一条**：这类 bug 不会让脚本退出非 0，CI 和 `bash -n` 都发现不了，
只有在「写进状态文件 → 下游 grep 匹配不到」这条链路的末端才暴露成一个
看起来毫不相干的症状（「板上有行却说找不到」）。中文协调文本越多，命中面越大。

---
## UI / 前端层

<!-- UI / 前端框架（Flutter / React / 等）相关的坑点 -->

（首次 setup 后此区域为空。撞到坑事后按 `### <可 grep 标题>` + 「现象 / 根因 / 修复」三栏写一条。）

---

## 原生 / 平台层

<!-- iOS / Android / macOS / Windows 原生层 / SDK 层的坑点 -->

（首次 setup 后此区域为空。）

---

## 网络 / 后端联调

<!-- 接口联调 / 推送 / 长连接 / 鉴权类的坑点 -->

（首次 setup 后此区域为空。）

---

## 构建 / 工具链

<!-- 编译 / 打包 / 依赖管理 / CI 类的坑点 -->

（首次 setup 后此区域为空。）

---

## 已不再相关

> 修复了 / 已不再触发的坑，**不要删**，挪到这里保留历史价值。

（首次 setup 后此区域为空。）
