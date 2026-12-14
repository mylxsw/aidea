# AIdea

[English](./README.md) | 简体中文

[![FOSSA Status](https://app.fossa.com/api/projects/custom%2B39727%2Fgithub.com%2Fmylxsw%2Faidea.svg?type=shield&issueType=license)](https://app.fossa.com/projects/custom%2B39727%2Fgithub.com%2Fmylxsw%2Faidea?ref=badge_shield)
![Total downloads](https://img.shields.io/github/downloads/mylxsw/aidea/total)
![MIT License](https://img.shields.io/github/license/mylxsw/aidea)

<a href="https://trendshift.io/repositories/1013" target="_blank"><img src="https://trendshift.io/api/badge/repositories/1013" alt="mylxsw%2Faidea | Trendshift" style="width: 250px; height: 55px;" width="250" height="55"/></a>

AIdea 正从多模型对话客户端升级为开源、归你所有的个人 AI Agent。V3 已在 `main` 分支进入开发阶段，尚未正式发布。日常使用或自托管部署请使用 V2（`v2.x`）。

[官方网站与 V2.0 下载](https://aidea.gulu.ai) · [Web 在线体验（V2.0）](https://app.aicode.cc)

## 版本说明

| 版本 | 分支 / 标签 | 状态 |
| --- | --- | --- |
| V3 | [`main`](https://github.com/mylxsw/aidea/tree/main) | 开发中，尚未发布 |
| V2 | [`v2.x`](https://github.com/mylxsw/aidea/tree/v2.x) / [`2.0.1`](https://github.com/mylxsw/aidea/tree/2.0.1) | 最终源码快照。V2.0 安装包见 [2.0.0 Release](https://github.com/mylxsw/aidea/releases/tag/2.0.0) |
| V1 | [`v1.x`](https://github.com/mylxsw/aidea/tree/v1.x) / [`1.0.15`](https://github.com/mylxsw/aidea/releases/tag/1.0.15) | 已归档 |

查看分支或对应的冻结快照，任选一条命令。

```bash
# V2
git checkout v2.x
git checkout 2.0.1

# V1
git checkout v1.x
git checkout 1.0.15
```

## V3 开发方向

- 自主规划任务，调用工具执行。
- 跨会话保留个人记忆，让用户可以查看 Agent 记住了什么。
- 支持 Claude、GPT、Gemini、Grok、DeepSeek、Qwen、Kimi、GLM、豆包、MiniMax 等模型系列协作，并支持通过 OpenRouter 和自定义 OpenAI 兼容接口接入模型。
- 提供跨平台原生应用，支持开源自托管。

## 代码仓库

[客户端](https://github.com/mylxsw/aidea) · [服务端](https://github.com/mylxsw/aidea-server) · [官网](https://github.com/mylxsw/aidea-homepage) · [Docker 部署（V2）](https://github.com/mylxsw/aidea-docker)

## V2 构建与自托管

以下指南适用于 V2（`v2.x`）。

- [AIdea 项目开发环境部署教程（一）前端 Flutter 环境搭建](https://mp.weixin.qq.com/s/bgAIH6s7t5IREusK_WtpRg)
- [AIdea 项目开发环境部署教程（二）服务端 Golang 环境搭建](https://mp.weixin.qq.com/s?__biz=MzA3NTU1NDk4Mg==&mid=2454663711&idx=1&sn=c2c66abc20f8e0900afe645ff1f552ac&chksm=88d55bd6bfa2d2c063ea15a4e8864c197009b49233c710b85725f1aa946836e15a26439c69a7&scene=178&cur_album_id=3204997940193296389#rd)
- [AIdea 项目开发环境部署教程（三）Windows 编译环境搭建](https://mp.weixin.qq.com/s?__biz=MzA3NTU1NDk4Mg==&mid=2454663731&idx=1&sn=2aa4841daeb8dc4132e8abe63f585996&chksm=88d55bfabfa2d2ecce8224dcf23da6f911d3d8324121d141fd5c0324197c6f4845dd63639ac2&scene=178&cur_album_id=3204997940193296389#rd)
- [Flutter 应用 Windows 安装包创建教程](https://mp.weixin.qq.com/s?__biz=MzA3NTU1NDk4Mg==&mid=2454663689&idx=1&sn=73c93edd9ddacb2d4c36061cc79be059&chksm=88d55bc0bfa2d2d6ecaa7979835431467105d9572953f1e96c0f735df3fe60d4f6d6137f041d&scene=178&cur_album_id=3204997940193296389#rd)

可对照下图中的本地构建环境，核对工具链版本。

![V2 构建环境](./build-environment.png)

[V2 服务端自托管指南](https://github.com/mylxsw/aidea-server/blob/v2.x/docs/deploy.md) · [代部署说明](https://github.com/mylxsw/aidea-server/blob/v2.x/docs/deploy-vip.md)

## 社区交流

欢迎在 X 上关注 [@mylxsw](https://x.com/mylxsw)，获取产品动态与开发进展。

也可以添加微信号 `x-prometheus` 加入技术交流群，或扫描下方二维码关注微信公众号。

<img src="https://github.com/mylxsw/aidea-server/assets/2330911/376a3b9f-eacd-45c6-9630-39eb720ba097" alt="微信公众号二维码" width="500" />

## V2 产品截图

![移动端](./images/v2-mobile-preview.png)

![macOS](./images/v2-macos-preview.png)

![Windows](./images/v2-windows-preview.png)

## 许可证

[MIT](./LICENSE)
