# AIdea

English | [简体中文](./README.zh-CN.md)

[![FOSSA Status](https://app.fossa.com/api/projects/custom%2B39727%2Fgithub.com%2Fmylxsw%2Faidea.svg?type=shield&issueType=license)](https://app.fossa.com/projects/custom%2B39727%2Fgithub.com%2Fmylxsw%2Faidea?ref=badge_shield)
![Total downloads](https://img.shields.io/github/downloads/mylxsw/aidea/total)
![MIT License](https://img.shields.io/github/license/mylxsw/aidea)

<a href="https://trendshift.io/repositories/1013" target="_blank"><img src="https://trendshift.io/api/badge/repositories/1013" alt="mylxsw%2Faidea | Trendshift" style="width: 250px; height: 55px;" width="250" height="55"/></a>

**AIdea V3** is an open-source **Personal AI Agent** designed with Apple's **Liquid Glass** aesthetic across macOS, Windows, iOS, and iPadOS. It is evolving from a multi-model chat client into an autonomous agent that plans tasks, operates inside local workspaces under your approval, and delivers structured artifacts.

> **Status Notice**: **V3 is currently in active development on `main` and has not been released yet.** For daily use or self-hosting today, use the stable **V2 (`v2.x`)** release:
> [Official Website & V2.0 Downloads](https://aidea.gulu.ai) · [Web App (V2.0)](https://app.aicode.cc) · [V2 Source, Build & Screenshots (`v2.x`)](https://github.com/mylxsw/aidea/tree/v2.x)

---

## V3 vs V2 at a Glance

| Dimension | AIdea V3 (`main` · In Development) | AIdea V2 (`v2.x` · Released) |
| --- | --- | --- |
| **Positioning** | **Personal AI Agent** — autonomous task execution & workspace collaboration | **Multi-model AI Client** — streamlined chat across model providers |
| **Core Experience** | Multi-step planning, approval cards, workspace isolation, structured artifacts (reports, charts, code), Tools / Skills / MCP | Unified multi-model chat, deep thinking display, web search, prompt presets |
| **Design Language** | Cross-platform **Liquid Glass** (adaptive light/dark translucency & unified Lucide icons) | Classic clean desktop & mobile chat interface |
| **Availability** | Active development on `main` (preview via [interactive design prototype](./design/AIdea-V3-LiquidGlass.html)) | Production-ready binaries ([2.0.0 Release](https://github.com/mylxsw/aidea/releases/tag/2.0.0)) & self-hosting guides on [`v2.x`](https://github.com/mylxsw/aidea/tree/v2.x) |

---

## What's Coming in V3

- **Autonomous Planning & Safe Approval**: Breaks requests into trackable steps, isolates file actions to the active conversation workspace, and guards sensitive operations (writing files, running commands, calendar/external writes) with structured approval cards.
- **Rich Structured Artifacts**: Automatically turns results into dedicated paper-like reports, interactive tables & charts, travel itineraries, and syntax-highlighted code previews.
- **Tools, Skills & MCP**: Built-in web, file, code, and terminal tools with per-tool risk policies (`Auto` / `Ask` / `Off`), reusable Skills, and 3-step visual MCP server setup.
- **3-Step Model & Provider Setup**: Pick a provider card, enter an API key, and fetch available models with one click — supporting **Claude, GPT, Gemini, Grok, DeepSeek, Qwen, Kimi, GLM, Doubao, MiniMax**, as well as **OpenRouter** and custom OpenAI-compatible endpoints.
- **Cross-Session Personal Memory**: Remembers preferences across conversations while keeping memory inspectable and under your control.

---

## V3 Design Preview

The screenshots below come directly from the [AIdea V3 Liquid Glass Design Spec](./design/README.md). Open [`design/AIdea-V3-LiquidGlass.html`](./design/AIdea-V3-LiquidGlass.html) locally in any browser to explore 29 interactive scenarios across macOS, iPadOS, and iOS.

### Desktop (macOS) — Autonomous Tasks, Approvals & Structured Artifacts

![macOS Task Planning & Calendar Approval](./design/screenshots/02-macos-calendar-confirm.png)
*Task step tracking, calendar write confirmation card, and structured itinerary artifact.*

![macOS Weekly Report Artifact & Trend Chart](./design/screenshots/03-macos-weekly-report.png)
*Paper-style weekly report artifact with KPI cards and inline trend chart.*

### Desktop (macOS) — Dark Mode, Interactive Data Charts & Workspace Approval

![macOS Dark Mode Table & Interactive Chart](./design/screenshots/10-macos-table-chart-dark.png)
*Dark Liquid Glass workspace with aligned Markdown comparison tables and switchable chart artifacts.*

![macOS Long File Approval & Code Artifact](./design/screenshots/11-macos-long-approval.png)
*Collapsible code preview in approval cards alongside line-numbered code artifacts.*

### Streamlined Setup & Mobile (iPhone) Experience

![macOS 3-Step Add Model & Provider](./design/screenshots/06-macos-add-model.png)
*3-step provider & model onboarding: choose a brand card, enter an API key, and toggle discovered models.*

![iPhone Dark Mode Task Flow, Model Picker & Artifacts](./design/screenshots/01-iphone-task-and-model.png)
*iPhone experience featuring live task progress, vendor-grouped model & reasoning picker, and mobile artifacts.*

---

## Versions & Branches

| Version | Branch / Tag | Status |
| --- | --- | --- |
| **V3** | [`main`](https://github.com/mylxsw/aidea/tree/main) | In active development, unreleased |
| **V2** | [`v2.x`](https://github.com/mylxsw/aidea/tree/v2.x) / [`2.0.1`](https://github.com/mylxsw/aidea/tree/2.0.1) | Final source snapshot, build/deploy docs & screenshots ([2.0.0 Release](https://github.com/mylxsw/aidea/releases/tag/2.0.0)) |
| **V1** | [`v1.x`](https://github.com/mylxsw/aidea/tree/v1.x) / [`1.0.15`](https://github.com/mylxsw/aidea/releases/tag/1.0.15) | Archived |

## Repositories

[Client (V3)](https://github.com/mylxsw/aidea) · [Agent Harness](https://github.com/mylxsw/flutter-agent-harness) · [Server](https://github.com/mylxsw/aidea-server) · [Homepage](https://github.com/mylxsw/aidea-homepage) · [Docker Deployment (V2)](https://github.com/mylxsw/aidea-docker)

## Community

Follow [@mylxsw on X](https://x.com/mylxsw) for V3 design updates and development progress.

Add `x-prometheus` on WeChat for an invitation to the technical discussion group, or scan the QR code below to follow the WeChat official account.

<img src="https://github.com/mylxsw/aidea-server/assets/2330911/376a3b9f-eacd-45c6-9630-39eb720ba097" alt="WeChat official account QR code" width="420" />

## License

[MIT](./LICENSE)
