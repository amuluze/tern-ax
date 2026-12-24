# tern-ax — Tern 里的 Axiom `.ax` 设计预览

一个 Tern 插件：把 Axiom 的 `.ax` 设计稿打开成原生、实时的预览。它不是浏览器、不是截图——设计稿被渲染成 Tern 视图节点并用 CSS 排版，所以跟随窗口缩放、可以点选、也能随主题换色。

[English](README.md)

![终端旁的预览](docs/media/light.png)

按 `p` 列出设计稿里的每个节点，选中即跳到它：

![节点选择器](docs/media/picker.png)

## 渲染范围

- **全部 `.ax` 节点**：`frame`、`text`、`icon`（`icons.json` 里的 Lucide 几何）、`rect`、`ellipse`（含 `innerRadius` 环）、`path`、`image`（fit/stretch/tile/cover）、`overlay`（九宫格锚点、带符号残差、scrim）、`part`（状态标签、气泡、横幅、操作按钮、@ 徽章、分隔线），以及 `component`（注册表组件画成虚线占位框，带名字与 props 键）。
- **symbol**：命名文档内 `symbols` 的 `component` 节点就地展开；`{$param}` 由实例 props 解析，`{$mock}` 显示 mock 值，`{$bind}` 显示成 `{数据源}`。
- **token**：`$value` 字符串变成 CSS 自定义属性（`--t-<名字>`）；`{light, dark}` 双档在暗色类下切换；节点的 `theme` 会把另一档值重声明在自己的子树上。长度 token（`dimension` 类型，或带 px 值的 `number` 类型）像其他设计 px 一样随页面单位缩放（字重等无量纲 `number` 保持原值），所以 fit、手动缩放与总览都保持比例。
- **绘制**：字面色、token 引用、`linear`/`radial`/`angular` 渐变、图片填充（作为绝对定位的图片层）、逐边 `strokeWidth`、`cornerRadius`（数值 / token / 四角数组）、外阴影。
- **文本**：字号、字重、字族、`lineHeight`（`{unit, value}`）、字距、对齐、三种 `wrap`（`nowrap` / `width` / `width-height`）。
- **诊断**：格式版本、未知节点种类/键、未声明 token、未知 part 变体等问题被收集而不阻断渲染；`g` 查看。

## 使用

```sh
tern plugin link /path/to/tern-ax      # 开发时保持目录热加载
# 或：tern plugin install /path/to/tern-ax
```

打开预览：

- `⌃⌥A`，或状态栏“插件区段”里的 **AX** 区段 → 设计稿面板列出聚焦窗格目录下的 `.ax`
  设计稿，选中即可打开；或
- 命令面板 → **Axiom: Open design…**（输入路径），或
- 命令面板 → **新建 AX Preview 块**（空态，再打开文件），或
- 文件面板里任意 `*.ax` 文件的 **打开方式 › AX Preview**。

最近打开的设计稿会自动进入监听。**Axiom: Watch design…** 可只监听不打开，**Axiom: Stop watching the design** 清空监听。

| 按键 | 作用 |
| --- | --- |
| `d` | 亮 / 暗 |
| `[` `]` | 上一页 / 下一页 |
| `o` | 同时显示全部页（缩略图总览）；点任意一页打开它 |
| `+` `-` | 放大 / 缩小（1.25 倍步进） |
| `0` | 按窗格宽度适配（窗口未上报的缩放后也可用它） |
| `1` | 100% |
| `p` | 节点选择器（输入过滤，↑↓，↵） |
| `g` | 诊断 |
| `?` | 按键帮助 |
| `r` | 立即重读文件（另有文件监听自动重读） |
| `esc` | 关闭弹层 |

命令面板命令（分组 **Axiom**）：

| 命令 | 作用 |
| --- | --- |
| Open the design panel | 打开聚焦窗格目录下的 `.ax` 设计稿面板（`⌃⌥A`） |
| Open design… | 询问 `.ax` 路径，在聚焦窗格旁打开预览 |
| Watch design… | 监听 `.ax` 路径，文件变化时自动打开预览 |
| Stop watching the design | 清空 `ax.watch` |
| Rebuild preview stylesheets | 重新读取每个打开页的样式表并重装 |
| Run module tests | 在本窗口运行纯逻辑测试并用 toast 报告结果 |
| Copy the installed stylesheet to tern.kv (debugging) | 把窗口已安装的 CSS 存进 `ax.debug.sheet` |

底部工具栏的 **下载** 按钮把当前页导出为自包含 HTML（`<设计稿>.<页>.html`，资源内联为
`data:` URI），写在设计稿旁边并在浏览器块里打开。

块会保存路径、页、缩放、主题与总览状态：插件重载或会话重启后回到同一视图。块监听文件内容变化并自动重渲染。

### 同时查看多页

按 `o`（或底部工具栏的 **list** 按钮）切换到缩略图总览：每一页按约 30 个 Tern 单元格宽绘制，下方标出页面名与设计尺寸。点任意一页即可全尺寸打开；再按 `o` 回到单页，`[` `]` 或翻页按钮也会离开总览并停在翻到的那一页。总览复用同一套渲染器，图标、图片填充与 token 都保留。

这里**没有**使用 Tern 的 `tern.canvas`（`cx.canvas`）：canvas 视图拒绝 `image` 节点，图标、截图和图片填充会全部消失。总览的所有页共用**一个设计级 scope**（`ax-<sha256>-grid`）：相同声明在多页之间共用一个 class id，token 与 fit 档位只写一次，每页只多一条自己的 unit 规则（各页设计宽度不同）。71 页的 `quoin.ax` 总览样式表约 0.3 MiB、约 850 条规则，而不是每页一个 scope（约 4 MiB、约 3.7 万条规则），切到总览不再卡顿。`ax.open` 的每条记录还带样式表修订号（`rev`），窗口半只在修订号变化时才重新读取样式表文件。

### 设计稿面板

`⌃⌥A`、状态栏 **AX** 区段或 **Axiom: Open the design panel** 打开面板，列出聚焦窗格目录下的
`.ax` 设计稿（按路径排序）。Axiom 工作区把设计稿放在 `<目录>/.pen`，所以存在该目录时只扫
它（面板标题显示它）；没有 `.pen` 的目录整棵扫描。`↑` `↓` 选择，`↵` 或双击打开选中的设计稿
（走窗口的 `.ax` 路由，因此同时成为监听的设计稿），`r` 重新扫描。选中的设计稿接管面板的窗格：
面板关闭（关闭预览不会换回面板），设计稿一直开在那个窗格里。聚焦窗格所在标签页已有面板时只聚焦它，
不重复打开；另一个标签页会得到自己的面板。

遍历有上限，保证块的初始化不超预算：最多 8 层目录、400 个目录、500 个设计稿；跳过点开头的
目录以及 `node_modules`、`target`、`dist`、`build`、`vendor`。被上限截断时面板会说明。目录
里没有设计稿时显示空态；目录之外的设计稿用 **Axiom: Open design…** 打开。

### 监听设计稿

最近打开的设计稿——或 **Axiom: Watch design…** 指定的路径——保存在插件的 `watch` 文件（`<插件数据目录>/watch`；旧的 `ax.watch` kv 键会在首次读取时迁移）。窗口半每 1.6 秒读取并计算一次哈希；文件变化且该路径没有打开的预览时，自动在聚焦窗格旁打开一个预览，且不抢焦点。已有预览则由块自己的 watcher 重载。Tern 没有任意文件 watch API，所以这里是轮询；最大读取 8 MiB。**Axiom: Stop watching the design** 会清空监听。

## 实现要点

```
plugin.toml        manifest：块 `ax.preview` 与 `ax.designs`、一个样式表
host.luau          块：状态、view、按键、事件、文件监听、kv 交接
window.luau        窗口半：安装 CSS 表、监听设计稿、命令、.ax 路由
lib/load.luau      读取 → JSON → 校验 → 展开
lib/validate.luau  宽松结构检查（只产诊断，不阻断）
lib/expand.luau    symbol 展开与 $param/$mock/$bind 解析
lib/session.luau   预览状态：页、缩放档位、主题、选择器、总览
lib/scan.luau      设计稿面板的有界目录遍历
lib/render.luau    .ax 节点 → 与渲染器无关的 VNode 树（含 CSS 声明）
lib/css.luau       取值辅助函数与设计稿样式表（token、缩放、类名）
lib/tern_out.luau  VNode → Tern 视图节点（含图片尺寸探测）
lib/html_out.luau  VNode → 独立 HTML（导出）
lib/icons.luau     Lucide 几何查表（icons.json，生成物）
tools/gen-icons.mjs  从 lucide-react 重新生成 icons.json
tests/spec.luau      测试集（用命令面板命令运行）
```

两个关键设计：

- **样式表由块生成、由窗口安装。** Tern 的插件样式表是窗口级的（窗口入口里的
  `tern.css(name, source)` 加 manifest 的 `styles`），块本身装不了；而窗口半的定时器只有
  50 ms 预算，装不下 2 MiB 设计稿的解码。于是块渲染出每个页的样式表、写到
  `<插件数据目录>/sheets/<scope>.css`，窗口只读文件并调用 `tern.css`。scope 名带文件
  哈希（`ax-<sha256>-p<页>`），两张设计稿并存不会互相覆盖，选择器也无需嵌套前缀。
- **适配是量出来的，不是估的。** 页宽 = `列数 × Tern 的单元格宽度`
  （`--ax-s: calc(<列数> * var(--sf-cw))`），样式表里每个设计 px 都是
  `calc(<n> * var(--ax-u))`，`--ax-u = --ax-s / 页宽`。整页因此按 Tern 自己的单元格度量
  精确缩放，窗格尺寸变化即时跟随，无需重新测量。手动缩放是档位
  （`ax-zm1`…`ax-zm24`，5%–400%），100% 表示 1 设计 px = 1 CSS px。

## 限制

- 文本度量来自 Tern 的排版引擎与已安装字体；设计稿命名的字体（Inter、Geist…）未安装时回退到 `system-ui, sans-serif`。
- `tile` 图片填充按 1:1 绘制（`object-fit: none`），因为 Tern 的 image 节点没有 repeat 适配。
- 注册表组件（`components` 里没有 `symbols` body 的声明）只能画成虚线占位框——插件无法得知应用的 React 组件。
- Tern 没有向插件开放页面栅格化，所以**导出**是 HTML 而不是 PNG；可在浏览器块里打开或自行托管。
- `tern.css` 样式表不会进入 Tern 的 Web 客户端标签页；在那里块显示为无样式框（manifest 的 `styles` 仍然生效）。目标是桌面应用。
- 设计稿监听（插件 `watch` 文件）每 1.6 秒轮询一次，因为 Tern 没有任意文件 watch API；超过 8 MiB 的文件会被忽略。用 **Axiom: Watch design…** 设置，用 **Axiom: Stop watching the design** 清除。
- 总览必须在单个块里绘制所有页，因为 canvas 视图拒绝 `image` 节点。各页共用一个 scope、fit 档位只写一次，71 页的 `quoin.ax` 约 0.3 MiB；只有互不相同的类声明极多时才会接近窗口 4 MiB 的样式表读取上限。
- 页宽是整数个单元格（与 Tern 的网格一致），右侧可能留下不足一个单元格（几 px）的空隙。
  Tern 只向**聚焦**的窗口发送 resize；在未聚焦的窗口里缩放后按 `0`（或聚焦窗口）重新适配。

## 开发

```sh
# 类型检查（tern 全局对普通 luau-analyze 不可见，报 Unknown global 'tern' 属预期）
luau-analyze ./host.luau ./window.luau lib/*.luau tests/*.luau

# 在 Tern 里跑测试（通过 tern.fs 读 tests/fixtures）
#   命令面板 → Axiom: Run module tests

# lucide-react 更新后重新生成图标表
node tools/gen-icons.mjs [path/to/lucide-react/dist/esm/icons]

# 为编辑器刷新 Tern 插件类型
tern plugin types .
```

测试稿在 `tests/fixtures/{empty-state,kitchen-sink,bad-version,broken}.ax`；其中 `empty-state.ax` 拷贝自 Axiom 自带的 `EmptyState` 用例。

### 复现并验证实时更新

已打开的预览在 `.ax` 文件变化后无需按 `r` 就会重载：host 块每秒读取并哈希一次设计稿，
窗口半在 0.5 秒内安装新的样式表。可以用无头 Tern 端到端复现，不需要窗口或守护进程：

```sh
mkdir -p /tmp/ax-live
cp tests/fixtures/empty-state.ax /tmp/ax-live/orig.ax
sed 's/暂无订单/已更新订单/g' tests/fixtures/empty-state.ax > /tmp/ax-live/updated.ax
cat > /tmp/ax-live/scenario.txt <<'EOF'
run "cp /tmp/ax-live/orig.ax /tmp/ax-live/design.ax"
palette "Axiom: Open design"
key Enter
wait 200
type "/tmp/ax-live/design.ax"
wait 200
key Enter
wait 500
focus right
plugins expect "暂无订单"
focus left
wait 1200
run "cp /tmp/ax-live/updated.ax /tmp/ax-live/design.ax"
wait 1200
focus right
plugins expect "已更新订单"
wait 600
shot updated
EOF
tern plugin test . /tmp/ax-live/scenario.txt --out /tmp/ax-live/shots
```

`tern plugin test` 会自行加载整个插件包，并分别在亮、暗主题下运行场景；文件替换后未发送
`r` 就出现“已更新订单”，两次运行都通过。等待超过 1 秒 + 0.5 秒的轮询窗口后，`wait`
可以按需缩短。`shot` 会把渲染布局与 PNG 写到 `/tmp/ax-live/shots` 供检查。若要一并验证
损坏文件路径，可在预览打开时把 `tests/fixtures/broken.ax` 拷到
`/tmp/ax-live/design.ax` 并预期看到 `invalid JSON`，再把 `updated.ax` 拷回，预期重新出现
“已更新订单”。

模块测试也可以用同样的方式无头运行：

```sh
printf 'plugins run plugin.ax.tests\n' > /tmp/ax-live/tests.txt
tern plugin test . /tmp/ax-live/tests.txt
```

在插件提交 `1269f11883`（随 `v0.3.5` 发布）、Tern `1.0.3 (8055aad)` 上实测：模块测试
149 passed，0 failed；实时重载场景在亮、暗主题下均通过；把已打开的设计稿换成
`broken.ax` 后显示 `invalid JSON`，恢复合法设计后自动重新渲染页面。

## 许可

MIT
