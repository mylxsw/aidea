# AIdea V3 设计系统

[定稿 HTML](../design/AIdea-V3-LiquidGlass.html) 的 `.app`、`.app.dark`、`.touch` 与 `dsPage()` 是视觉基准。先调整定稿，再同步 [aidea_design](../packages/aidea_design/) 和 Gallery。V2 和 V3 独立解析依赖，V3 运行时只依赖 Flutter SDK。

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
- 厂商图形使用 Flutter 矢量绘制，模型名由调用方传入。灯泡图标取自本仓库定稿。示例不绑定具体模型版本。

## V3 接入

在后续 V3 宿主声明本包的 path 依赖并开启 Material Icons。在 MaterialApp 设置 `AideaThemeData(...).toMaterialTheme()`，或用 `AideaTheme(data: ..., child: ...)` 局部覆盖。页面通过 `AideaTheme.of(context)` 读取主题。禁止在业务页硬编码色值、圆角、间距、控件高度和模糊参数。缺少样式就为对应组件补语义参数和 Gallery 示例。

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

在 MaterialApp 内挂载 `const AideaDesignGallery()`，或用 `initialComponent: 'AideaAppShell'` 直达布局沙盒。可用名称由 `AideaDesignGallery.components` 提供。⌘K / Ctrl+K 打开搜索。Full 跟随宿主，Desktop、Tablet、Mobile 分别模拟 1400×900、820×1100、393×852 逻辑尺寸，空间不足时等比缩小。

从仓库根目录进入独立包运行下列命令。运行示例时可用 `flutter run -d macos` 或 `flutter run -d chrome`。

```sh
cd packages/aidea_design
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test test/design_test.dart test/focus_and_layout_test.dart test/interaction_test.dart test/gallery_test.dart test/gallery_matrix_test.dart
cd example
flutter pub get
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test test/widget_test.dart
flutter build macos --debug
flutter build web --debug
```
