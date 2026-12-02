# tern-ax — Tern 里的 Axiom `.ax` 设计预览

一个 Tern 插件：把 Axiom 的 `.ax` 设计稿打开成原生、实时的预览。它不是浏览器、不是截图——设计稿被渲染成 Tern 视图节点并用 CSS 排版，所以跟随窗口缩放、可以点选、也能随主题换色。

[English](README.md)

![终端旁的预览](docs/media/light.png)

按 `p` 列出设计稿里的每个节点，选中即跳到它：

![节点选择器](docs/media/picker.png)

## 渲染范围

- **全部 `.ax` 节点**：`frame`、`text`、`icon`（`icons.json` 里的 Lucide 几何）、`rect`、`ellipse`（含 `innerRadius` 环）、`path`、`image`（fit/stretch/tile/cover）、`overlay`（九宫格锚点、带符号残差、scrim）、`part`（状态标签、气泡、横幅、操作按钮、@ 徽章、分隔线），以及 `component`（注册表组件画成虚线占位框，带名字与 props 键）。
- **symbol**：命名文档内 `symbols` 的 `component` 节点就地展开；`{$param}` 由实例 props 解析，`{$mock}` 显示 mock 值，`{$bind}` 显示成 `{数据源}`。
- **token**：`$value` 字符串变成 CSS 自定义属性（`--t-<名字>`）；`{light, dark}` 双档在暗色类下切换；节点的 `theme` 会把另一档值重声明在自己的子树上。
- **绘制**：字面色、token 引用、`linear`/`radial`/`angular` 渐变、图片填充（作为绝对定位的图片层）、逐边 `strokeWidth`、`cornerRadius`（数值 / token / 四角数组）、外阴影。
- **文本**：字号、字重、字族、`lineHeight`（`{unit, value}`）、字距、对齐、三种 `wrap`（`nowrap` / `width` / `width-height`）。
- **诊断**：格式版本、未知节点种类/键、未声明 token、未知 part 变体等问题被收集而不阻断渲染；`g` 查看。

## 使用

```sh
tern plugin link /path/to/tern-ax      # 开发时保持目录热加载
# 或：tern plugin install /path/to/tern-ax
```

打开预览：

- 命令面板 → **Axiom: Open design…**（输入路径），或
- 命令面板 → **新建 AX Preview 块**（空态，再打开文件），或
- 文件面板里任意 `*.ax` 文件的 **打开方式 › AX Preview**。

| 按键 | 作用 |
| --- | --- |
| `d` | 亮 / 暗 |
| `[` `]` | 上一页 / 下一页 |
| `+` `-` | 放大 / 缩小（1.25 倍步进） |
| `0` | 按窗格宽度适配 |
| `1` | 100% |
| `p` | 节点选择器（输入过滤，↑↓，↵） |
| `g` | 诊断 |
| `?` | 按键帮助 |
| `r` | 立即重读文件（另有文件监听自动重读） |
| `esc` | 关闭弹层 |

命令面板命令（分组 **Axiom**）：

| 命令 | 作用 |
| --- | --- |
| Open design… | 询问 `.ax` 路径，在聚焦窗格旁打开预览 |
| Export the focused preview page as HTML | 写出 `<设计稿>.<页>.html`（自包含，资源内联为 `data:` URI）并在浏览器块里打开 |
| Rebuild preview stylesheets | 清空样式表缓存并重装 |
| Run module tests | 在本窗口运行纯逻辑测试并用 toast 报告结果 |
| Copy the preview stylesheet to tern.kv (debugging) | 把已安装的 CSS 存进 `ax.debug.sheet` |

块会保存路径、页、缩放与主题：插件重载或会话重启后回到同一视图。块监听文件内容变化并自动重渲染。

## 实现要点

```
plugin.toml        manifest：一个块 `ax.preview`、一个样式表
host.luau          块：状态、view、按键、事件、文件监听、kv 交接
window.luau        窗口半：安装 CSS 表、命令、.ax 路由
lib/load.luau      读取 → JSON → 校验 → 展开
lib/validate.luau  宽松结构检查（只产诊断，不阻断）
lib/expand.luau    symbol 展开与 $param/$mock/$bind 解析
lib/session.luau   预览状态：页、缩放档位、主题、选择器
lib/render.luau    .ax 节点 → 与渲染器无关的 VNode 树（含 CSS 声明）
lib/css.luau       取值辅助函数与设计稿样式表（token、缩放、类名）
lib/tern_out.luau  VNode → Tern 视图节点（含图片尺寸探测）
lib/html_out.luau  VNode → 独立 HTML（导出）
lib/icons.luau     Lucide 几何查表（icons.json，生成物）
tools/gen-icons.mjs  从 lucide-react 重新生成 icons.json
tests/spec.luau      测试集（用命令面板命令运行）
```

两个关键设计：

- **CSS 住在窗口半。** Tern 的插件样式表是窗口级的（窗口入口里的 `tern.css(name, source)` 加 manifest 的 `styles`），块本身装不了。因此两个半区都从同一份文件重建**同一张**样式表——窗口半把它当 `(设计稿, 页)` 的纯函数——并且类名带上文件哈希（`ax-<hash>-cN`），两张设计稿并存也不会互相覆盖，且无需给选择器加嵌套前缀。
- **缩放是档位，不是任意数。** 为了让样式表与窗格宽度无关，页根每个档位一个类（`ax-z1`…`ax-z24`，5%–400%）。"适配"选能放进 `列数 × 8px` 的最大档位；窗格缩放后按 `0` 重新适配。

## 限制

- 文本度量来自 Tern 的排版引擎与已安装字体；设计稿命名的字体（Inter、Geist…）未安装时回退到 `system-ui, sans-serif`。
- `tile` 图片填充按 1:1 绘制（`object-fit: none`），因为 Tern 的 image 节点没有 repeat 适配。
- 注册表组件（`components` 里没有 `symbols` body 的声明）只能画成虚线占位框——插件无法得知应用的 React 组件。
- Tern 没有向插件开放页面栅格化，所以**导出**是 HTML 而不是 PNG；可在浏览器块里打开或自行托管。
- `tern.css` 样式表不会进入 Tern 的 Web 客户端标签页；在那里块显示为无样式框（manifest 的 `styles` 仍然生效）。目标是桌面应用。
- "适配"用列数近似窗格 CSS 宽度，可能留下几像素边距或被裁掉几像素。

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

## 许可

MIT
