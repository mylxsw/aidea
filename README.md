# AIdea

English | [简体中文](./README.zh-CN.md)

[![FOSSA Status](https://app.fossa.com/api/projects/custom%2B39727%2Fgithub.com%2Fmylxsw%2Faidea.svg?type=shield&issueType=license)](https://app.fossa.com/projects/custom%2B39727%2Fgithub.com%2Fmylxsw%2Faidea?ref=badge_shield)
![Total downloads](https://img.shields.io/github/downloads/mylxsw/aidea/total)
![MIT License](https://img.shields.io/github/license/mylxsw/aidea)

<a href="https://trendshift.io/repositories/1013" target="_blank"><img src="https://trendshift.io/api/badge/repositories/1013" alt="mylxsw%2Faidea | Trendshift" style="width: 250px; height: 55px;" width="250" height="55"/></a>

AIdea is evolving from a multi-model chat client into an open-source Personal AI Agent that you own. V3 is in development on `main` and has not been released. For daily use or self-hosting, use V2 (`v2.x`).

[Official Website & V2.0 Downloads](https://aidea.gulu.ai) · [Web App (V2.0)](https://app.aicode.cc)

## Versions

| Version | Branch / Tag | Status |
| --- | --- | --- |
| V3 | [`main`](https://github.com/mylxsw/aidea/tree/main) | In development, unreleased |
| V2 | [`v2.x`](https://github.com/mylxsw/aidea/tree/v2.x) / [`2.0.1`](https://github.com/mylxsw/aidea/tree/2.0.1) | Final source snapshot. For V2.0 binaries, see the [2.0.0 Release](https://github.com/mylxsw/aidea/releases/tag/2.0.0) |
| V1 | [`v1.x`](https://github.com/mylxsw/aidea/tree/v1.x) / [`1.0.15`](https://github.com/mylxsw/aidea/releases/tag/1.0.15) | Archived |

To inspect a branch or its frozen snapshot, choose one command.

```bash
# V2
git checkout v2.x
git checkout 2.0.1

# V1
git checkout v1.x
git checkout 1.0.15
```

## V3 Development Goals

- Plan tasks autonomously and call tools to carry them out.
- Keep personal memory across sessions and let users inspect what the agent remembers.
- Coordinate work across model families including Claude, GPT, Gemini, Grok, DeepSeek, Qwen, Kimi, GLM, Doubao and MiniMax, with access through OpenRouter and custom OpenAI-compatible endpoints.
- Provide native apps across platforms and support open-source self-hosting.

## Repositories

[Client](https://github.com/mylxsw/aidea) · [Server](https://github.com/mylxsw/aidea-server) · [Homepage](https://github.com/mylxsw/aidea-homepage) · [Docker Deployment (V2)](https://github.com/mylxsw/aidea-docker)

## V2 Build & Self-Hosting

These guides apply to V2 (`v2.x`).

- [AIdea Development Environment Tutorial (1): Flutter Frontend Setup](https://mp.weixin.qq.com/s/bgAIH6s7t5IREusK_WtpRg)
- [AIdea Development Environment Tutorial (2): Golang Server Setup](https://mp.weixin.qq.com/s?__biz=MzA3NTU1NDk4Mg==&mid=2454663711&idx=1&sn=c2c66abc20f8e0900afe645ff1f552ac&chksm=88d55bd6bfa2d2c063ea15a4e8864c197009b49233c710b85725f1aa946836e15a26439c69a7&scene=178&cur_album_id=3204997940193296389#rd)
- [AIdea Development Environment Tutorial (3): Windows Build Environment Setup](https://mp.weixin.qq.com/s?__biz=MzA3NTU1NDk4Mg==&mid=2454663731&idx=1&sn=2aa4841daeb8dc4132e8abe63f585996&chksm=88d55bfabfa2d2ecce8224dcf23da6f911d3d8324121d141fd5c0324197c6f4845dd63639ac2&scene=178&cur_album_id=3204997940193296389#rd)
- [Flutter App Windows Installer Creation Tutorial](https://mp.weixin.qq.com/s?__biz=MzA3NTU1NDk4Mg==&mid=2454663689&idx=1&sn=73c93edd9ddacb2d4c36061cc79be059&chksm=88d55bc0bfa2d2d6ecaa7979835431467105d9572953f1e96c0f735df3fe60d4f6d6137f041d&scene=178&cur_album_id=3204997940193296389#rd)

Use this local build configuration to check your toolchain versions.

![V2 build environment](./build-environment.png)

[Self-host the V2 server](https://github.com/mylxsw/aidea-server/blob/v2.x/docs/deploy.md) · [Assisted deployment](https://github.com/mylxsw/aidea-server/blob/v2.x/docs/deploy-vip.md)

## Community

Follow [@mylxsw on X](https://x.com/mylxsw) for product updates and development progress.

Add `x-prometheus` on WeChat for an invitation to the technical discussion group, or scan the QR code below to follow the WeChat official account.

<img src="https://github.com/mylxsw/aidea-server/assets/2330911/376a3b9f-eacd-45c6-9630-39eb720ba097" alt="WeChat official account QR code" width="500" />

## V2 Screenshots

![Mobile](./images/v2-mobile-preview.png)

![macOS](./images/v2-macos-preview.png)

![Windows](./images/v2-windows-preview.png)

## License

[MIT](./LICENSE)
