# AIdea V3 Design Spec (Liquid Glass)

AIdea V3 的定位为 **Personal AI Agent**，采用 Liquid Glass 设计语言：内容层不透明、功能层使用三档液态玻璃（`clear` / `regular` / `thick`），嵌套玻璃仅染色不二次模糊，控件尺寸随指针 / 触屏输入自适应。

## 交付物

- **可交互高保真原型**：[AIdea-V3-LiquidGlass.html](./AIdea-V3-LiquidGlass.html)（单文件零外链，浏览器直接打开即可体验 iPhone / iPad / macOS / Windows 四端、明暗主题、降低透明度模式与 22 个交互场景，内置「设计系统」参考页）
- **参考效果图**：
  - [iPhone 任务与模型](./screenshots/01-iphone-task-and-model.png)
  - [macOS 日历写入确认](./screenshots/02-macos-calendar-confirm.png)
  - [macOS 工作周报成果](./screenshots/03-macos-weekly-report.png)
  - [iPad 模型与厂商设置](./screenshots/04-ipad-model-settings.png)
  - [iPhone 登录与注册](./screenshots/05-iphone-auth.png)
  - [macOS 添加模型与服务商](./screenshots/06-macos-add-model.png)（选服务商 → 填 API Key 并连接 → 点选模型）
  - [iPhone 添加服务商 · 深色](./screenshots/07-iphone-add-provider-dark.png)

## 设计系统落地

本目录中的交互原型是 `packages/aidea_design`（Flutter V3 设计系统与基础组件库）的视觉与交互唯一基准（Single Source of Truth）。修改视觉规范时，应先更新设计基准并同步到 `packages/aidea_design` 的 Token 与组件，而非在业务页面中硬编码颜色、圆角或玻璃参数。

## 添加模型与服务商（V3 交互约定）

场景 `addmodel` 是 `lib/v3/ui/editors.dart` 中服务商编辑弹窗的重设计基准：

- **三步渐进**：① 品牌图标卡片选服务商（预设自动带出名称、官方地址、默认协议与精选模型）→ ② 只填 API Key，点「连接并获取模型」就地显示耗时与发现的模型数 → ③ 搜索 / 仅看推荐 / 开关 / 设为默认，点选即可启用。
- **不再手写模型 ID**：逗号分隔的 `Model ID` 输入框取消；列表底部折叠的「没找到？手动补充模型 ID」一次添加一个，作为兜底。
- **自定义兼容服务**（OneAPI / Ollama / LM Studio 等）才需要填写显示名称和接口地址；本机地址可免填 Key。
- **高级选项默认折叠**：接口协议（OpenAI Chat / Responses / Anthropic / Gemini）、内部标识 ID、自定义路径、思考预算、流式用量统计、自定义请求头。
- 服务商详情页的模型标题栏提供「同步模型列表」，新发现的模型带“新”标记、默认关闭。
