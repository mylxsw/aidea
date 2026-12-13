# AIdea V3 Design Spec (Liquid Glass)

AIdea V3 的定位为 **Personal AI Agent**，采用 Liquid Glass 设计语言：内容层不透明、功能层使用三档液态玻璃（`clear` / `regular` / `thick`），嵌套玻璃仅染色不二次模糊，控件尺寸随指针 / 触屏输入自适应。

## 交付物

- **可交互高保真原型**：[AIdea-V3-LiquidGlass.html](./AIdea-V3-LiquidGlass.html)（单文件零外链，浏览器直接打开即可体验 iPhone / iPad / macOS / Windows 四端、明暗主题、降低透明度模式与 21 个交互场景，内置「设计系统」参考页）
- **参考效果图**：
  - [iPhone 任务与模型](./screenshots/01-iphone-task-and-model.png)
  - [macOS 日历写入确认](./screenshots/02-macos-calendar-confirm.png)
  - [macOS 工作周报成果](./screenshots/03-macos-weekly-report.png)
  - [iPad 模型与厂商设置](./screenshots/04-ipad-model-settings.png)
  - [iPhone 登录与注册](./screenshots/05-iphone-auth.png)

## 设计系统落地

本目录中的交互原型是 `packages/aidea_design`（Flutter V3 设计系统与基础组件库）的视觉与交互唯一基准（Single Source of Truth）。修改视觉规范时，应先更新设计基准并同步到 `packages/aidea_design` 的 Token 与组件，而非在业务页面中硬编码颜色、圆角或玻璃参数。
