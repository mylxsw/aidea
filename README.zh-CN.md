# AIdea

[English](./README.md) | 简体中文

[![FOSSA Status](https://app.fossa.com/api/projects/custom%2B39727%2Fgithub.com%2Fmylxsw%2Faidea.svg?type=shield&issueType=license)](https://app.fossa.com/projects/custom%2B39727%2Fgithub.com%2Fmylxsw%2Faidea?ref=badge_shield)
![Total downloads](https://img.shields.io/github/downloads/mylxsw/aidea/total)
![MIT License](https://img.shields.io/github/license/mylxsw/aidea)

<a href="https://trendshift.io/repositories/1013" target="_blank"><img src="https://trendshift.io/api/badge/repositories/1013" alt="mylxsw%2Faidea | Trendshift" style="width: 250px; height: 55px;" width="250" height="55"/></a>

**AIdea V3** 是一款开源的 **Personal AI Agent（个人 AI Agent）**，面向 macOS、Windows、iOS 与 iPadOS 打造，采用 **Liquid Glass（液态玻璃）** 设计语言。它正从以往的多模型对话客户端，升级为能够自主规划任务、在本地工作区受控执行并交付结构化成果物的个人智能体。

> **版本提示**：**V3 目前正在 `main` 分支积极开发中，尚未正式发布。** 如果需要日常使用或自托管部署，请使用稳定可用的 **V2（`v2.x`）**：
> [官方网站与 V2.0 下载](https://aidea.gulu.ai) · [Web 在线体验（V2.0）](https://app.aicode.cc) · [V2 源码、构建部署与产品截图（`v2.x` 分支）](https://github.com/mylxsw/aidea/tree/v2.x)

---

## V3 与 V2 快速对比

| 维度 | AIdea V3（`main` · 开发中） | AIdea V2（`v2.x` · 已发布） |
| --- | --- | --- |
| **产品定位** | **Personal AI Agent（个人 AI Agent）** —— 自主规划执行、工作区协作与成果物交付 | **多模型对话客户端** —— 聚合主流大模型的高效问答工具 |
| **核心能力** | 多步任务拆解、风险分级审批卡、本地工作区隔离、结构化成果物（周报 / 图表 / 代码）、Tools / Skills / MCP | 多模型切换对话、深度思考展示、联网搜索与预设提示词 |
| **界面形态** | 跨端 **Liquid Glass** 液态玻璃质感（自适应浅/深色与统一 Lucide 图标体系） | 经典简洁的桌面端与移动端聊天界面 |
| **当前状态** | `main` 分支全力研发中（可打开[交互设计稿](./design/AIdea-V3-LiquidGlass.html)抢先体验） | 稳定可用，安装包见 [2.0.0 Release](https://github.com/mylxsw/aidea/releases/tag/2.0.0)，构建部署与截图见 [`v2.x`](https://github.com/mylxsw/aidea/tree/v2.x) |

---

## V3 核心特性方向

- **自主规划与分级审批**：将复杂请求拆解为可追踪的步骤；文件读写严格隔离在当前对话绑定的本地工作区目录内，写入文件、终端命令与日历等对外操作均通过结构化确认卡由你把关。
- **结构化成果物交付**：不止停留在对话气泡中，自动将结果沉淀为纸张质感周报、可切换图表的对比数据表、行程单以及带行号的代码文件。
- **Tools · Skills · MCP 扩展**：内置网页、文件、代码与终端工具并支持「自动 / 需确认 / 停用」三档策略；支持可复用 Skills 与 3 步可视化配置 MCP 服务器。
- **3 步极简模型与自有 Key 接入**：选定品牌服务商卡片、填入 API Key 即可一键拉取模型；支持 **Claude、GPT、Gemini、Grok、DeepSeek、Qwen、Kimi、GLM、豆包、MiniMax**，以及 **OpenRouter** 与自定义 OpenAI 兼容接口。
- **跨会话个人记忆**：跨对话记住你的偏好与工作习惯，并可随时查看与管理记忆内容。

---

## V3 设计稿精选预览

以下截图均来自 [AIdea V3 Liquid Glass 设计规范](./design/README.md)。你也可以直接用浏览器打开 [`design/AIdea-V3-LiquidGlass.html`](./design/AIdea-V3-LiquidGlass.html)，本地体验覆盖 macOS、iPadOS 与 iOS 的 29 个高保真交互场景。

### 桌面端（macOS）· 自主任务、安全审批与结构化成果物

![macOS 自主任务规划与日历写入确认](./design/screenshots/02-macos-calendar-confirm.png)
*三栏液态玻璃桌面布局、任务步骤进度卡、日历写入确认卡与右侧行程单成果物。*

![macOS 工作周报成果物与趋势图表](./design/screenshots/03-macos-weekly-report.png)
*纸张质感工作周报成果物：自动汇总 KPI 指标卡片与内嵌趋势折线图。*

### 桌面端（macOS）· 深色模式、数据表切图表与代码预览

![macOS 深色模式表格与交互式图表](./design/screenshots/10-macos-table-chart-dark.png)
*深色液态玻璃模式、规范对齐的 Markdown 表格，以及支持切换指标的数据图表成果物。*

![macOS 长文件折叠确认与代码成果物](./design/screenshots/11-macos-long-approval.png)
*写入代码前支持折叠预览与关键参数确认，右侧同步提供带行号的代码成果物视图。*

### 极简配置流程与移动端（iPhone）体验

![macOS 三步添加服务商与模型](./design/screenshots/06-macos-add-model.png)
*告别繁琐手写配置：选服务商 → 填 API Key 一键获取可用模型 → 开关勾选即用。*

![iPhone 深色模式任务流、模型选择与成果物](./design/screenshots/01-iphone-task-and-model.png)
*移动端同样具备实时任务进度、按厂商分组的模型/思考选择器与专属成果物页面。*

---

## 版本与分支说明

| 版本 | 分支 / 标签 | 说明 |
| --- | --- | --- |
| **V3** | [`main`](https://github.com/mylxsw/aidea/tree/main) | 开发中，尚未正式发布 |
| **V2** | [`v2.x`](https://github.com/mylxsw/aidea/tree/v2.x) / [`2.0.1`](https://github.com/mylxsw/aidea/tree/2.0.1) | 稳定源码快照，含 V2 构建/自托管教程与产品截图（安装包见 [2.0.0 Release](https://github.com/mylxsw/aidea/releases/tag/2.0.0)） |
| **V1** | [`v1.x`](https://github.com/mylxsw/aidea/tree/v1.x) / [`1.0.15`](https://github.com/mylxsw/aidea/releases/tag/1.0.15) | 已归档 |

## 相关仓库

[客户端（V3）](https://github.com/mylxsw/aidea) · [Agent 引擎（Harness）](https://github.com/mylxsw/flutter-agent-harness) · [服务端](https://github.com/mylxsw/aidea-server) · [官网](https://github.com/mylxsw/aidea-homepage) · [Docker 部署（V2）](https://github.com/mylxsw/aidea-docker)

## 社区交流

欢迎在 X 上关注 [@mylxsw](https://x.com/mylxsw)，获取 V3 设计与研发的最新进展。

也可以添加微信号 `x-prometheus` 加入技术交流群，或扫描下方二维码关注微信公众号。

<img src="https://github.com/mylxsw/aidea-server/assets/2330911/376a3b9f-eacd-45c6-9630-39eb720ba097" alt="微信公众号二维码" width="420" />

## 许可证

[MIT](./LICENSE)
