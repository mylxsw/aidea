# AIdea V3 设计系统

[定稿 HTML](../design/AIdea-V3-LiquidGlass.html) 的 `.app`、`.app.dark`、`.touch` 与 `dsPage()` 是视觉基准。先调整定稿，再同步 [aidea_design](../packages/aidea_design/) 和 Gallery。根工程直接引用本地设计包。设计包使用 Flutter SDK 和纯 Dart 的 `markdown` 解析 GFM 语法，绘制、交互和代码着色由包内组件完成。

## 分层与依赖方向

| 层 | 包内目录 | 对外约定 |
| --- | --- | --- |
| Tokens → Theme → Foundation | `lib/src/{tokens,theme,foundation}` | 颜色、排版、间距、几何、动效和玻璃参数。主题解析有效密度，基础层统一输入反馈、玻璃作用域和厂商标识 |
| Surfaces & Glass | `widgets/surface` | 内容放在 Card、Section、GroupedSurface，悬浮功能放在 GlassSurface |
| Core Controls | `widgets/controls` | 按钮、组、列表、分段、表单、选择、徽章和进度均读取当前主题 |
| Layout Framework | `widgets/layout` | ResponsiveBuilder 按父约束分档，AppShell 管理导航、工具栏、主舞台、停靠栏和检视面板 |
| Overlays & Feedback | `widgets/overlays` | Sheet、Dialog、Menu、Popover 使用最近的 Navigator。HUD 由宿主的控制器管理 |
| Personal Agent Primitives | `widgets/agent` | 模型选择、输入、消息、任务、授权、成果物和空状态。只接收展示数据和回调 |
| Gallery | `lib/src/gallery` | 只通过组件组合示例。预览、状态与代码共享参数定义。独立 Navigator 将示例弹层限制在模拟视口内 |

表中的 `widgets/` 位于 `lib/src/`。基础包入口为 `package:aidea_design/aidea_design.dart`，可选组件库入口为 `package:aidea_design/gallery.dart`。基础包不依赖 Gallery，也不导入业务仓库、BLoC 或网络客户端。

## 尺寸与布局边界

间距用 `AideaSpacing.s1/s2/s3/s4/s5/s6/s8`，对应 4、8、12、16、20、24、32 pt。描边、图标和控件内部的光学间距由组件负责。

| 项目 | Pointer | Touch |
| --- | ---: | ---: |
| 常规 / 小号高度 | 30 / 24 | 44 / 34 |
| 控件字号 | 13 | 15 |
| 胶囊 / 卡片圆角 | 999 / 16 | 999 / 22 |
| Sheet / Composer 圆角 | 26 / 24 | 38 / 28 |
| Menu / 多行圆角 | 14 / 20 | 14 / 20 |
| 分组行最小高度 | 44 | 52 |
| 发丝线 | 0.5 | 0.5 |

- `AideaDensity.auto` 按 Flutter 目标平台选择，iOS、Android 和 Fuchsia 用触屏，其余用指针。宿主可以显式覆盖。Gallery 模拟手机、平板时 Auto 使用触屏，模拟桌面时用指针。
- `compact` 小于 640 pt。主舞台占满窗口，导航为带遮罩的左抽屉，检视面板浮出。
- `medium` 为 640 至 1023 pt。导航按需滑出。主区可用宽度达到 720 pt 时允许分栏，否则检视面板浮出。
- `expanded` 从 1024 pt 开始。左侧栏默认 236 pt，可收起或拖动。右栏可拖动，主区不足时保留检视按钮切换浮层。
- 宽度看父组件的可用空间。窄桌面窗口依然可用指针尺寸。用 `AideaPageContainer` 限制正文宽度和滚动范围。传入 AppShell 的工具栏内容无需再包玻璃。
- 单独使用 `AideaSplitPane` 时，宽度不足 `minContentWidth + 10 + minWidth` 就折叠右栏。默认边界为 610 pt，空间恢复后沿用用户上次拖动的宽度。
- 侧栏抽屉和浮出检视面板打开时，Tab 在当前面板内循环。按 Escape 或点击遮罩关闭后，焦点回到先前仍可用的控件。固定侧栏和分栏不限制焦点。
- Sheet 在窄屏贴底，其余宽度居中。Touch 密度下可从抓手或标题下拉关闭，两侧按钮和正文滚动区独立响应。

## 材质与可访问性

内容不透底。对话、卡片、成果物、分组列表和表单字段使用语义底色。功能层只用以下三档。

| 档位 | 模糊 σ | 亮 / 暗染色透明度 | 位置 |
| --- | ---: | ---: | --- |
| clear | 22 | 28% / 30% | 图片和地图上的小控件 |
| regular | 22 | 60% / 58% | 工具栏、输入栏、浮动按钮、HUD |
| thick | 34 | 86% / 86% | 侧栏、抽屉、Sheet、菜单和弹层 |

`AideaGlassSurface` 先限定圆角或椭圆边界，再对背景做 clamp 模糊和 190% 饱和度处理。顶部镜面光、底部内高光、0.5 pt 边线和外阴影与前景文字分开绘制。`AideaGlassScope` 内部只绘制 lens 染色，禁止再次模糊。打开 `reducedTransparency` 后，外层使用实色，厚玻璃有独立回退色。宿主可把系统偏好映射到主题。

`reducedMotion` 或系统 `disableAnimations` 会关闭组件过渡，未定进度环保持静态。交互项支持键盘焦点、悬停和按压。图标动作提供 tooltip，状态同时提供图形和文字或语义标签。数字对齐用 `AideaTypography.tabularFigures`。

## 组装规则

- 一个业务视图最多一个 primary。次要操作用 secondary，浮动操作用 glass，轻操作用 text，破坏性操作用 danger。关闭按钮放左上角，使用 `AideaIconButton.close`。
- 按钮 `loading` 期间保留按钮名称和加载中提示，禁止重复触发。列表行省略 `onPressed` 时仍可操作行内开关，指定 `disabled: true` 则同时禁用整行和子控件。Touch 下复选框与单选框图形为 18 pt，点击区和焦点框为 44 pt。
- 强调色为亮色 `#D4572C`、暗色 `#F0703F`。主要按钮底色统一为 `#B8461F`。暖橙用于主要操作、选中、进行中和待确认。
- 工具栏用 glassToolbar，同组相邻动作用 joined，独立动作用 spaced。横向等宽组需要父级提供有限宽度。
- 设置项按语义用 `AideaSection` 和 `AideaButtonList` 分组。组内 0.5 pt 分割线从左侧缩进 14 pt。标题、副标题各一行。值、开关、勾选、徽章和导航箭头按用途选择。侧栏和菜单用平铺模式。危险操作单独成组。
- 对外操作交给业务层判断授权。传入 `AideaConfirmCard` 的详情必须描述实际影响。点击批准后由业务层执行并回传状态，拒绝不得执行。Gallery 只模拟本地变化。
- 厂商图形使用随包分发的本地图标，模型名由调用方传入。灯泡图标取自本仓库定稿。示例不绑定具体模型版本。

## 定稿审计与组件边界

以 `design/AIdea-V3-LiquidGlass.html` 为准。Gallery 的「对话与设置」分组可切换预览、状态与代码。参数仅修改当前示例，测试连接与第三方授权不调用线上服务。

| 原型区域 | 现有组件与补齐项 | 页面宿主负责 |
| --- | --- | --- |
| 登录、注册、找回密码、微信授权（1790–1818、2142） | 新增 `AideaAuthCard`。桌面卡宽 392、圆角 28，手机独立图标区，厚玻璃。手机号和邮箱共用账号框，验证码和密码分开提交 | 账号查重、验证码 ID、Apple 授权、微信扫码与绑定、协议跳转、登录结果 |
| 三栏、会话搜索、新对话 | `AideaAppShell`、`AideaSplitPane`、`AideaSidebar`、`AideaNavItem`、`AideaTextField`、`AideaEmptyState`、`AideaStarter` | 会话排序、检索、重命名、删除与选中项 |
| 消息、流式思考（372–402、1524–1544） | 用户消息用 `AideaMessageBubble`。助手回复按顺序组合新增的 `AideaThinkingBlock`、`AideaMarkdownBody`，外层用 `AideaMessageActions`。正文行高 1.72，段间距 10，思考正文左侧 2 pt 线和 12 pt 缩进 | 以消息 ID 固定 key，传累计文本、耗时与 live 状态。完成时折叠，悬停或键盘聚焦显示动作。链接只回调，由宿主判断是否打开 |
| 附件、输入与模型（1419、1710、2077–2081） | `AideaComposer` 上方放新增的 `AideaAttachmentBar` 和 `AideaAttachmentChip`，32 pt 缩略图。新增 `AideaModelPicker` 组合已有胶囊与锚定 Popover，按通道和厂商分组。输入可筛选模型或服务商 | 传可用模型、厂商与通道，按官方优先分组。上下键移动高亮，回车选中，点击后关闭。空档位表示不支持，单档固定，多档沿用原型权重，等距保留声明顺序。附件预览、删除和实际发送交由回调 |
| 任务进度、工具展开、授权、成果物 | `AideaTaskCard`、`AideaTaskStep`、`AideaConfirmCard`、`AideaArtifactCard` 与检视栏 | 任务状态、确认结果、版本、实际预览和导出 |
| 模型厂商、工具、Skills、MCP | 新增 `AideaProviderCard` 支持遮蔽输入、连接状态、测试和额外配置字段。新增 `AideaCapabilityCard` 支持权限、来源、信任、stdio / HTTP 标签及工具展开 | BYOK 仅交给本地钥匙串。组件不保存密钥，不能向账户 API 传入厂商密钥。宿主处理连接结果、授权策略与工具清单 |
| 账号、安全、智慧果、账户 API Key、通知、诊断、外观（1848–1939） | `AideaSection`、`AideaButtonList`、`AideaSwitch`、`AideaSegmentedControl`、`AideaDialog`、`AideaSheet`、`AideaHud` | 账号操作、充值确认、通知分页、诊断数据脱敏与主题持久化 |

根入口 `AideaApp` 当前挂载 Gallery。根 SDK 声明为 `^3.8.0`，实际工具链还须符合设计包 Dart 3.13、Flutter 3.47 下限。macOS Debug 使用本地临时签名，不含 Apple 登录授权。带授权的 Profile 和 Release 需有效签名配置。

`lib/v3/account/api.dart` 的 `AideaAccountApi` 由宿主注入 HTTP 客户端、服务根地址、版本和当前会话读取函数。沿用 V2 的 multipart 字段、请求头和路径，不跨账号缓存。宿主关闭客户端，处理超时和 `AideaApiException`。登录、用户、配额、支付、通知、账户密钥和官方模型的数据对象位于同目录。Agent 运行时、设备授权与持久化在应用接入阶段实现。

### 复合组件与宿主约定

- `AideaModelPicker` 的 `onManage` 交给宿主跳转。模型选项用 `isDefault`、`contextWindow`、`tag`、`vision` 和 `tools` 展示元数据。同名模型的计费通道以回调中的完整模型为准。原型强度为关闭 0、最少 0.5、低 1、自动 1.5、中 / 开启 / 始终开启 2、高 3。无历史值按中处理。
- `AideaAuthCard` 受控模式传 `mode` 和 `onModeChanged`。首次继续只提交账号。宿主将 `busy` 设为真，查重成功后传入 `verify` 及 `newAccount`，失败保留原步骤并显示 `error`。验证码重发由卡片单独计时 60 秒，协议入口分别绑定 `onTerms`、`onPrivacy`。
- `UserInfo.quota` 为空时展示余额不可用。免费模型列表降级返回 `AideaApiException`，HTTP 200 也可能出现。桌面 Stripe 和微信支付默认来源为 pc。通过 `onAlert` 接收按最近 ID 去重的全局告警。
- `api.forRequest(timeout: duration, cancel: completer.future).models()` 限定单次调用。取消时正常完成 completer，超时和取消分别抛出 `TimeoutException`、`http.RequestAbortedException`。请注入支持 Abortable 的客户端，宿主继续管理共享连接。
- 根工程、设计包、示例分别在各自目录执行 `flutter pub get` 与 `flutter analyze --no-pub`。外层分析排除独立子包。

## V3 接入

根工程声明本包的 path 依赖并开启 Material Icons。在 MaterialApp 设置 `AideaThemeData(...).toMaterialTheme()`，或用 `AideaTheme(data: ..., child: ...)` 局部覆盖。页面通过 `AideaTheme.of(context)` 读取主题。禁止在业务页硬编码色值、圆角、间距、控件高度和模糊参数。缺少样式就为对应组件补语义参数和 Gallery 示例。

```dart
Widget buildChat({
  required String reply,
  required bool busy,
  required ValueChanged<String> send,
  required VoidCallback stop,
}) {
  return AideaAppShell(
    toolbar: const Center(child: Text('对话')),
    dock: AideaComposer(busy: busy, onSend: send, onStop: stop),
    child: AideaPageContainer(child: AideaMessageBubble(reply)),
  );
}
```

在点击目标上用 `Builder` 获取局部 context 传给 `showAideaMenu` 或 `showAideaPopover`。Sheet 和 Dialog 返回 Future，外部关闭可能返回 null。宿主如需 HUD，在页面上方包 `AideaHudOverlay`，持有并释放 `AideaHudController`。输入控制器、网络请求和持久化也由业务层管理。

### 输入栏快捷键

将用户偏好传给 `AideaComposer(sendMode: AideaSendMode.modifierEnter, onSend: send)`。快捷键仅在输入框获得焦点时生效。

| `sendMode` | 发送 | 换行 |
| --- | --- | --- |
| `AideaSendMode.enter`（默认） | Enter | Shift+Enter |
| `AideaSendMode.modifierEnter` | ⌘+Enter 或 Ctrl+Enter | Enter 或 Shift+Enter |

输入法选词期间，回车由输入法处理，组件保留草稿。快捷键和发送按钮共用同一判断，生成中或没有正文和附件时不会发送。仅有附件时允许发送，软件键盘保留多行编辑行为。

## Gallery 与验证

1240 × 820 组件预览（Flutter 测试渲染，macOS 平台、指针密度、苹方字体） · [登录与注册](images/AideaAuthCard.png) · [模型与思考级别](images/AideaModelPicker.png) · [附件预览条](images/AideaAttachmentBar.png) · [暗色富文本](images/AideaMarkdownBody.png)

在 MaterialApp 内挂载 `const AideaDesignGallery()`，或用 `initialComponent: 'AideaAppShell'` 直达布局沙盒。可用名称由 `AideaDesignGallery.components` 提供。⌘K / Ctrl+K 打开搜索。Full 跟随宿主，Desktop、Tablet、Mobile 分别模拟 1400×900、820×1100、393×852 逻辑尺寸，空间不足时等比缩小。

从仓库根目录进入独立包运行下列命令。运行示例时可用 `flutter run -d macos` 或 `flutter run -d chrome`。

```sh
cd packages/aidea_design
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test test/personal_test.dart test/fidelity_test.dart test/input_alignment_test.dart test/design_test.dart test/focus_and_layout_test.dart test/interaction_test.dart test/gallery_test.dart test/gallery_matrix_test.dart
cd example
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test test/widget_test.dart
flutter build macos --debug
flutter build web --debug
```
