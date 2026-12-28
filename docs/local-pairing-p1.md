## P1 首段与设置页接线

锁定原型为 `0684598ee7a150f312aa369c52de6b9d486729db`。本候选覆盖 GUL-15 的 P1 和 RM-01/02/03/07/08/09 中能在回环验证的配对、撤销与授权项目列表。页面由 GUL-13 持有，服务和宿主装配由 GUL-14 持有。桌面和移动端分别从 `V3AppServices.bootstrap` 注入 `pairingHost`、`pairingClient`。默认均为空。宿主管理自有传输的生命周期。每个台账只装配一个活动配对宿主。

| 页面动作 | 服务调用和状态 |
| --- | --- |
| 桌面开启访问、展示配对码 | `pairingHost.setEnabled(true)` 后 `offer(address)` 返回五分钟的 `PairingOffer`。窗体按 `expiresAt` 展示到期。二维码为 `offer.qr`，包含候选地址、设备证书指纹、一次性邀约 ID、六位码和到期时间。关开关用 `setEnabled(false)`，清掉未完成邀约，历史配对保留，所有远程查询暂停。 |
| 扫码或手输 | 扫码用 `PairingOffer.fromQr`，把邀约 ID 传给 `pairingClient.beginAccept(address, code: ..., offerId: ...)`。手输先验证设备身份，再由客户端向桌面查询当次邀约 ID。同次重试复用尝试 ID，换邀约则创建新请求。手机记录两个 ID，配对码仅用于当次提交。等待 `result` 时保留 `PairingAttempt` 句柄供关闭、返回或 Esc 取消。手输请求 ID 从 `await attempt.result` 返回的 `pairingId` 读取。 |
| 确认范围 | 桌面以 `incomingAttempt` 读取等待中的尝试和设备，显式选择允许的项目 ID 后 `confirm(attemptId, ids)`。手机 `refresh(address)` 从 `awaitingComputer` 读到 `ready`，再用 `confirm(address)` 完成并得到 `paired`。只在 `paired` 时读取 `listProjects(address)`，返回项目 ID 和显示名称。关闭已完成的项目选择器只关闭界面。 |
| 退出未完成尝试 | 桌面调用 `cancel(offer.id)`。手机调用 `PairingAttempt.cancel()`，已恢复的未完成尝试调用 `pairingClient.cancel(deviceId)`。尝试句柄按创建时的身份和尝试 ID 落盘取消，即使界面已换号也有效。原身份恢复后，`refresh(address)` 先同步取消，迟到的确认回包无法恢复本地配对。电脑须等手机最终确认才落盘。最终确认回包丢失时，重试读取同一尝试，不生成第二条授权。 |
| 撤销与重新连接 | 二次确认后桌面调用 `revoke(pairingId)`，手机调用 `revoke(deviceId)`。取消确认框时不调用服务。离线撤销本端立即禁用访问，保留 `revocationPending` 来说明等待同步。重连调用 `refresh(address)`，待撤销记录先同步，再允许新配对。已配对后重连必须使用同一设备证书身份，端口可变化。 |

`PairingError` 区分格式错误、错码、次数耗尽、过期、取消、进行中、待确认、未开启、未授权、已撤销、不可达。邀请码五次错误后耗尽。连接不可达时保留身份相同的尝试 ID 和表单可重试；显示远端状态由页面处理。项目空列表是当前无可访问项目，和连接失败分开呈现。页面换电脑、换号或断开时清除当前选择，保留各设备自己的连接记录。

## 权限和取证范围

回环适配器的监听地址固定为 IPv4 loopback，使用 Dart TLS、双向证书和协议标识。手机在发出短码前比对该连接的电脑证书 SHA-256 指纹，电脑从 TLS 对端证书获取设备身份。手输地址自身不提供信任。账号代次、证书凭据的提供和项目授权表是由可信测试宿主注入的。生产证书引导、扫码、附近发现、局域网权限和 Tailscale 路径仍需接到平台。证书和信任锚的测试用例在临时目录生成。 [Dart TLS 客户端](https://api.dart.dev/dart-io/SecureSocket/connect.html) · [Dart TLS 服务端](https://api.dart.dev/dart-io/SecureServerSocket/bind.html)

桌面每次查项目都校验当前主机身份、客户端证书、同一账户或本地身份、授权记录及当前项目目录绑定。目录规范路径与当前授权版本的资源标识需要同时匹配，设备只接收项目 ID 与名称。本地身份可配对本地项目，账号项目还需匹配所属账号。客户端按本地身份代次隔离记录并丢弃换号后的迟到结果。后台远程 Work、审批、发现、中继、推送、保持唤醒均留待后续。Windows 的 V3 服务初始化仍是平台前置。

macOS 上安装现有 Flutter 和 OpenSSL 工具后可在隔离工作树执行：

```sh
flutter pub get --offline --enforce-lockfile
flutter test --no-pub --reporter expanded test/v3/pairing_test.dart
```

用例从桌面和移动的正常设置进入，使用不同的临时数据根、TLS 证书、测试身份与可控时钟。受控断网和延迟回包包裹真实回环通道。实体扫码和多端真机验收待继续。

## 桌面设置的应用装配

桌面通过 `V3AppServices.bootstrap(phoneAccessHost: ...)` 装配 `PhoneAccessHostOptions`，提供经授权的 TLS 上下文、账户代次、已校验设备和目录及可展示项目 ID。未配置时 `app.phoneAccessHost` 为空。设置页从应用服务读取 `LocalPhoneAccessHost`，无需从外层注入取证适配器。显式开启后才绑定回环，关闭共享或应用退出释放监听。启用只对这个应用进程有效。

`invitation` 是宿主权威状态，阶段为 `available`、`awaitingComputer`、`awaitingPhone`、`cancelled`、`expired` 和 `completed`。观察服务通知后投影有效二维码、可确认项目或等待提示。终态只带时间，邀约凭据和待确认请求均为空。远端撤回、计时器到期与账户代次切换会更新状态，取消或过期后可立即重建。单独的 `pairingHost` 注入仍用于直接调用底层事务的测试，设置页使用 `phoneAccessHost` 装配。

账户代次或已解析的宿主身份变化时，设置宿主立即关闭共享并清除上一身份的邀约及终态，再串行停止本机监听。下一身份须显式开启共享。换号前提交的开关操作不能为新身份开启监听，已建立的设备授权仍按原身份隔离。

## 手机端应用服务的当前操作

配置了受信任的 `PairingClientOptions` 时，移动端 `V3AppServices.bootstrap` 同时装配 `phoneAccessClient`。它订阅账户变化，并在 `display` 发布当前设备、尝试 ID、阶段、错误和进行中状态。页面可通过 `accept` 提交已验证地址，`resume` 读取该电脑的持久化尝试，`confirm` 确认观察到的尝试，或 `cancel` 关闭未完成操作。选中不同电脑或读取更新的状态会使之前的显示操作失效。已授权的另一台电脑仍按自己的尝试处理回执。断连时保留已确认的阶段，可用原尝试重试；终态不再发送确认。

退出或切换账号会立即清空配对显示。关闭该流程时，`cancel` 仍按原身份和尝试 ID 记录撤销。原身份恢复后，`resume` 先同步待撤销记录。重复提交被拒或手输查询失败后，仍可撤回已存在的待确认请求。

正常手机设置从「电脑 › 添加电脑」读取显式配置的受信任地址。未配置时入口维持禁用。本轮使用隔离账户、预置证书及真实双向 TLS 回环。发现、实体扫码、正式信任与真机单独验收。
