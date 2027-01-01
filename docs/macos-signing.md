# macOS 签名与钥匙串

macOS 会根据签名判断当前应用能否继续读取以前保存的凭据。开发时保持应用标识和签名身份稳定，可以避免因反复构建导致的重复授权。

## 本地 Debug 验编

使用 Python 3、Xcode、CocoaPods 和满足 `pubspec.lock` 要求的 Flutter，运行
`make build-macos-debug` 生成 `build/macos/Build/Products/Debug/AIdea.app`。
安装支持工作树快照的 [BuildBerth](https://github.com/mylxsw/buildberth) 后，
该命令默认复用同一构建槽，构建完成后将应用复制到上述位置。
已索引的本地修改会参与构建，新文件可用 `git add -N` 纳入。
`make build-macos-debug-berth` 也是同一入口。两个入口按锁文件解析依赖，
下载共享 Dart 的 `PUB_CACHE`（默认 `~/.pub-cache`）。
CI、缺少 BuildBerth、稀疏检出、被 Git 索引隐藏的文件、未跟踪文件、合并冲突、本机签名或自定义 Xcode、Pub、
Flutter 输出配置会使用原生路径。也可以用
`AIDEA_BUILDBERTH=0 make build-macos-debug` 复用本地热构建。

## 本机配置

使用项目发布团队证书时，运行一次 `make configure-macos-signing`。这个命令检测项目的 Developer ID Application 证书，在当前工作区创建 Git 忽略的 `macos/Runner/Configs/Signing.local.xcconfig`。它不会覆盖已有配置。`make run` 在 macOS 上运行客户端时和 `make build-macos` 都会先执行这一步。直接使用 Flutter 或 Xcode 时，也会加载已有的本机配置。

使用自己的证书时，将 `macos/Runner/Configs/Signing.example.xcconfig` 复制到同目录下的 `Signing.local.xcconfig`，填写自己的团队 ID。Debug 和 Profile 使用 Apple Development，Release 使用 Developer ID Application。若只有开发证书，可在本机配置中去掉 Release 的专用设置，用开发证书进行本地测试。正式打包的 `make build-macos` 会按项目的发布身份重新签名。

没有本机配置时，Xcode 仍然可以使用临时签名构建。临时签名随构建变化。可使用以下命令检查本地构建的签名身份。

```sh
codesign -dv --verbose=2 build/macos/Build/Products/Debug/AIdea.app
codesign -dv --verbose=2 build/macos/Build/Products/Release/AIdea.app
```

## 已保存的凭据

AIdea 继续使用原有的登录钥匙串服务。换用新签名、切换开发版和发布版或锁定钥匙串后，部分旧凭据可能需要再次授权。

- 启动和发送时只尝试静默读取。读取受阻时，应用显示对应项目的「授权访问」。仅在确认系统弹窗里的应用和项目符合预期后授权。
- 授权成功后，应用可以恢复登录或重新使用该密钥。之前未发送的消息需要手动重试。其他模型、会话和草稿仍可使用。
- 同一进程内复用已读取的凭据。修改凭据、切换配置、退出登录或退出应用会使相关缓存失效。在系统「钥匙串访问」中直接更改项目时，请重启 AIdea 以清空内存缓存。
- 清理旧凭据失败时，应用保留待清理项目，下一次启动时静默重试。也可以在设置中点击「清理旧凭据」。
