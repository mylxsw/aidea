part of 'gallery.dart';

const _live = _Param('live', '思考中', [false, true]);
const _markdown = _Param('source', '内容', ['行程', '代码']);
const _remove = _Param('onRemove', '可移除', [true, false]);
const _visible = _Param('alwaysVisible', '常显', [true, false]);
const _state = _Param('status', '连接状态', AideaConnection.values);
const _kind = _Param('tags', '能力', ['MCP', 'Tools', 'Skills']);
const _auth = _Param('initialMode', '表单', [AideaAuthMode.account, AideaAuthMode.signup, AideaAuthMode.reset]);
const _model = _Param('model', '模型', ['Sonnet', 'GPT-5', 'R1', 'Kimi']);
const _options = [
  AideaModelOption(
    'sonnet',
    'Claude Sonnet 5.5',
    AideaProvider.claude,
    levels: [AideaReasoning.off, AideaReasoning.low, AideaReasoning.medium, AideaReasoning.high],
  ),
  AideaModelOption(
    'gpt',
    'GPT-5',
    AideaProvider.gpt,
    byok: true,
    levels: [AideaReasoning.minimal, AideaReasoning.low, AideaReasoning.medium, AideaReasoning.high],
  ),
  AideaModelOption('r1', 'DeepSeek R1', AideaProvider.deepSeek, levels: [AideaReasoning.always]),
  AideaModelOption('kimi', 'Kimi K2', AideaProvider.kimi, byok: true),
];
const _trip =
    '## 京都 · 5 天\n\n**第一天** 抵达京都站，入住后步行去 *鸭川*。\n\n> 建议提前预约\n\n日期 | 地点\n--- | ---\n11/20 | 京都站\n11/21 | 清水寺';
const _snippet = '```dart\nfinal days = 5;\nprint(days);\n```';

final _personal = [
  _Demo('思考过程', 'AideaThinkingBlock', Icons.speed, [_live], (context, a) {
    final live = a.get(_live);
    const text = '先核对往返时间，再按地理位置分组，尽量减少每天的换乘。';
    return (
      view: AideaThinkingBlock(text, elapsed: const Duration(seconds: 8), summary: '整理行程', live: live),
      code: "AideaThinkingBlock('$text', elapsed: const Duration(seconds: 8), summary: '整理行程', live: $live)",
    );
  }),
  _Demo('富文本', 'AideaMarkdownBody', Icons.article_outlined, [_markdown], (context, a) {
    final source = a.get(_markdown) == '代码' ? _snippet : _trip;
    return (view: AideaMarkdownBody(source), code: "AideaMarkdownBody('''$source''')");
  }),
  _Demo('消息操作', 'AideaMessageActions', Icons.copy, [_visible], (context, a) {
    final v = a.get(_visible);
    return (
      view: AideaMessageActions(
        alwaysVisible: v,
        actions: {
          AideaMessageAction.copy: () => Clipboard.setData(const ClipboardData(text: '京都 · 5 天')),
          AideaMessageAction.retry: () => _notice(context, '已请求重新生成'),
        },
        child: const Text('京都 · 5 天'),
      ),
      code:
          "AideaMessageActions(alwaysVisible: $v, actions: {AideaMessageAction.copy: copy, AideaMessageAction.retry: retry}, child: const Text('京都 · 5 天'))",
    );
  }),
  for (final bar in [false, true])
    _Demo(bar ? '附件预览条' : '附件', 'AideaAttachment${bar ? 'Bar' : 'Chip'}', Icons.attach_file, [_remove], (
      context,
      a,
    ) {
      final remove = a.get(_remove);
      final chip = AideaAttachmentChip(
        '行程.pdf',
        detail: '1.2 MB',
        onPreview: () => showAideaPopover<void>(context, builder: (_) => const AideaMarkdownBody(_trip)),
        onRemove: remove ? () => a.set(_remove, false) : null,
      );
      final code =
          "AideaAttachmentChip('行程.pdf', detail: '1.2 MB', onPreview: preview, onRemove: ${remove ? 'remove' : 'null'})";
      return (
        view: bar
            ? AideaAttachmentBar([chip, const AideaAttachmentChip('route.dart', detail: '12 KB')])
            : chip,
        code: bar
            ? "AideaAttachmentBar([$code, const AideaAttachmentChip('route.dart', detail: '12 KB')])"
            : code,
      );
    }),
  _Demo('模型与思考级别', 'AideaModelPicker', Icons.tune, [_model], (context, a) {
    final i = _model.options.indexOf(a.get(_model));
    final l = a.values['effort'] as AideaReasoning? ?? AideaReasoning.medium;
    return (
      view: AideaModelPicker(
        models: _options,
        model: _options[i],
        level: l,
        onChanged: (v) {
          a.set(_model, _model.options[_options.indexOf(v.model)]);
          a.change('effort', v.level ?? AideaReasoning.medium);
        },
      ),
      code:
          'AideaModelPicker(models: models, model: models[$i], level: AideaReasoning.${l.name}, onChanged: select)',
    );
  }),
  _Demo('厂商与密钥', 'AideaProviderCard', Icons.key, [_provider, _state], (context, a) {
    final p = a.get(_provider), s = a.get(_state);
    return (
      view: AideaProviderCard(
        provider: p,
        status: s,
        onChanged: (_) {},
        onTest: () => a.set(_state, AideaConnection.connected),
      ),
      code:
          'AideaProviderCard(provider: AideaProvider.${p.name}, status: AideaConnection.${s.name}, onChanged: edit, onTest: test)',
    );
  }),
  _Demo('能力与权限', 'AideaCapabilityCard', Icons.extension_outlined, [_kind, _checkValue, _state], (context, a) {
    final v = a.get(_checkValue), s = a.get(_state);
    final (title, tags) = switch (a.get(_kind)) {
      'Tools' => ('写入日历', ['每次确认']),
      'Skills' => ('整理周报', ['本地', '已信任']),
      _ => ('Calendar', ['stdio']),
    };
    final mcp = a.get(_kind) == 'MCP';
    return (
      view: AideaCapabilityCard(
        title,
        enabled: v,
        tags: tags,
        onChanged: (b) => a.set(_checkValue, b),
        tools: mcp ? const ['list_events', 'create_event'] : null,
        status: mcp ? s : null,
        onTest: () => a.set(_state, AideaConnection.connected),
      ),
      code:
          "AideaCapabilityCard('$title', enabled: $v, tags: ['${tags.join("', '")}'], onChanged: toggle${mcp ? ", status: AideaConnection.${s.name}, onTest: test, tools: ['list_events', 'create_event']" : ''})",
    );
  }),
  _Demo('登录与注册', 'AideaAuthCard', Icons.person_outline, [_auth, _error], (context, a) {
    final mode = a.get(_auth), error = a.get(_error) ? "'验证码不正确'" : 'null';
    return (
      view: AideaAuthCard(
        key: ValueKey(mode),
        initialMode: mode,
        error: a.get(_error) ? '验证码不正确' : null,
        onSubmit: (input) {
          if (input.mode != AideaAuthMode.account) _notice(context, '演示表单校验通过');
        },
        onSendCode: (_, _) => _notice(context, '演示模式，不发送验证码'),
        onApple: () => _notice(context, 'Apple 授权演示'),
        onWechat: () => _notice(context, '微信授权演示'),
        onTerms: () => _notice(context, '用户协议与隐私政策'),
      ),
      code:
          'AideaAuthCard(initialMode: AideaAuthMode.${mode.name}, error: $error, onSubmit: submit, onSendCode: sendCode, onApple: apple, onWechat: wechat)',
    );
  }),
];
