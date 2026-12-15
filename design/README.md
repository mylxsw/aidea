# AIdea V3 Design Spec (Liquid Glass)

AIdea V3 的定位为 **Personal AI Agent**，采用 Liquid Glass 设计语言：内容层不透明、功能层使用三档液态玻璃（`clear` / `regular` / `thick`），嵌套玻璃仅染色不二次模糊，控件尺寸随指针 / 触屏输入自适应。

## 交付物

- **可交互高保真原型**：[AIdea-V3-LiquidGlass.html](./AIdea-V3-LiquidGlass.html)（单文件零外链，浏览器直接打开即可体验 iPhone / iPad / macOS / Windows 四端、明暗主题、降低透明度模式与 29 个交互场景，内置「设计系统」参考页）
- **参考效果图**：
  - [iPhone 任务与模型](./screenshots/01-iphone-task-and-model.png)
  - [macOS 日历写入确认](./screenshots/02-macos-calendar-confirm.png)
  - [macOS 工作周报成果](./screenshots/03-macos-weekly-report.png)
  - [iPad 模型与厂商设置](./screenshots/04-ipad-model-settings.png)
  - [iPhone 登录与注册](./screenshots/05-iphone-auth.png)
  - [macOS 添加模型与服务商](./screenshots/06-macos-add-model.png)（选服务商 → 填 API Key 并连接 → 点选模型）
  - [iPhone 添加服务商 · 深色](./screenshots/07-iphone-add-provider-dark.png)
  - [macOS 工作区菜单](./screenshots/08-macos-workspace-menu.png)（顶栏工作区胶囊 → 完整路径、最近使用、选择其他文件夹）
  - [macOS 添加 MCP 服务器](./screenshots/09-macos-add-mcp.png)（GitHub 令牌连接 → 工具执行方式）
  - [macOS 数据表自动转图表 · 深色](./screenshots/10-macos-table-chart-dark.png)
  - [macOS 长参数确认与代码成果物](./screenshots/11-macos-long-approval.png)
  - [iPhone 工具与审批 · 深色](./screenshots/12-iphone-agent-tools-dark.png)
  - [iPhone 聊天内 Markdown 表格](./screenshots/13-iphone-table.png)

## 设计系统落地

本目录中的交互原型是 `packages/aidea_design`（Flutter V3 设计系统与基础组件库）的视觉与交互唯一基准（Single Source of Truth）。修改视觉规范时，应先更新设计基准并同步到 `packages/aidea_design` 的 Token 与组件，而非在业务页面中硬编码颜色、圆角或玻璃参数。

## 添加模型与服务商（V3 交互约定）

场景 `addmodel` 是 `lib/v3/ui/editors.dart` 中服务商编辑弹窗的重设计基准：

- **三步渐进**：① 品牌图标卡片选服务商（预设自动带出名称、官方地址、默认协议与精选模型）→ ② 只填 API Key，点「连接并获取模型」就地显示耗时与发现的模型数 → ③ 搜索 / 仅看推荐 / 开关 / 设为默认，点选即可启用。
- **不再手写模型 ID**：逗号分隔的 `Model ID` 输入框取消；列表底部折叠的「没找到？手动补充模型 ID」一次添加一个，作为兜底。
- **自定义兼容服务**（OneAPI / Ollama / LM Studio 等）才需要填写显示名称和接口地址；本机地址可免填 Key。
- **高级选项默认折叠**：接口协议（OpenAI Chat / Responses / Anthropic / Gemini）、内部标识 ID、自定义路径、思考预算、流式用量统计、自定义请求头。
- 服务商详情页的模型标题栏提供「同步模型列表」，新发现的模型带“新”标记、默认关闭。

## Agent 交互约定（V3）

### 顶栏：模型与工作区

- **模型胶囊只显示「厂商标识 + 模型名」**。思考级别只有一个入口：输入栏的思考按钮；模型弹层底部只提示当前模型支持几档思考，不再放第二个分段控件。
- **工作区胶囊**（仅桌面端 macOS / Windows）紧跟模型胶囊，高度同为 36pt：文件夹图标 + 文件夹名。每个对话绑定一个工作区，Agent 只在其中读写文件。
- 点击打开左对齐的轻量菜单：顶部显示完整路径（可选中复制）→「最近使用」两行项（名称 + 缩写路径）→ 选择其他文件夹…（⌘O / Ctrl O）、在访达 / 资源管理器中打开、复制完整路径。
- 顶栏宽度不足 640pt 时胶囊只保留图标；iPad 的工作区入口放在 ⋯ 菜单里。

### 菜单锚定

- 左侧按钮的菜单左对齐、向右展开；右侧按钮（⋯、执行方式）的菜单**右对齐**，右缘与按钮右缘对齐、向左展开，变换原点同侧。
- 圆角 14；每项都有图标；危险操作用分隔线隔开、放最后、红色；单选项右侧打勾。
- 在设置窗口里打开的菜单只关闭自己，不会连带关闭设置窗口（Esc / 点击空白同理）。
- 深色模式下菜单、弹层、Sheet 增加 13% 白内描边和顶部高光，保证与深色背景分离。

### 工具与审批 · Skills · MCP

- **工具与审批**：内置工具用中文名 + 一句话说明，按风险分组（获取信息 / 在这台电脑上操作 / 对外操作）。执行方式三档：自动 / 需确认 / 停用，用右对齐菜单切换；日历、邮件等对外操作锁定为「需确认」。技术名（如 `files.write`）只出现在悬停提示和任务步骤的「技术详情」里。
- **Skills**：触发说法（标签）+ 做法（编号步骤）+ 可用工具（勾选标签，需确认的工具带标记）。内置 / 社区 Skill 只读，可「复制并修改」；SKILL.md 文本视图默认折叠。提供模板新建。
- **MCP 服务器**：列表只显示中文状态（已连接 / 需要登录 / 已停用）。添加流程三步：常用服务卡片（文件系统、GitHub、Notion、Slack、Postgres、浏览器、网页抓取、自定义）→ 只填必要的一两项（文件夹行、令牌、浏览器授权或连接串；自定义为命令 / 参数 / 环境变量 / 请求头的可视化行）→ 连接后逐个设置工具执行方式（写入类默认需确认）。JSON 配置默认折叠，可粘贴后「按 JSON 填写上面的表单」。

### 任务卡与确认卡

- 任务标题写意图摘要（如「按拍摄日期重命名京都照片」），步骤徽标用中文工具名（读取文件 / 代码执行 / 写入文件 / 终端命令）。
- 确认卡固定结构：标题 → 关键参数（位置、大小、工作目录）→ 折叠的长内容 → 影响与撤销 → 拒绝 / 批准。
- 写入长文件只显示前几行预览（渐隐遮罩）和「展开全部 N 行」；长命令单行省略，「展开完整命令」后换行显示。可勾选“这个对话里，同类操作不再询问”。拒绝某一步时，依赖它的后续步骤自动跳过并说明原因。

### 表格与通用成果物

- 聊天 Markdown 表格与数据表成果物共用一套样式：表头底色（浅色 `#F3F1ED`，深色 `#343437`）且加粗；数字列右对齐、等宽数字；隔行浅色；外框 0.5pt（深色提高到 16% 白）；过宽时在表格内横向滚动，不撑破消息。
- **数据表成果物**自动识别数值列，可在「表格 / 图表」之间切换，图表可切换指标，最优项用暖橙标出。可导出 CSV / Markdown。
- **代码成果物**带行号与轻量语法高亮，可复制、导出源文件。
