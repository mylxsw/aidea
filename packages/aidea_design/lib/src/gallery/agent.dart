part of 'gallery.dart';

const _thinking = _Param('thinking', '思考', [true, false]);
const _sendMode = _Param('sendMode', '发送快捷键', AideaSendMode.values);
const _busy = _Param('busy', '生成中', [false, true]);
const _tools = _Param('tools', '工具', [true, false]);
const _drag = _Param('dragging', '拖拽高亮', [false, true]);
const _attachment = _Param('attachments', '附件', [true, false]);
const _quote = _Param('quote', '引用', [true, false]);
const _user = _Param('user', '用户消息', [false, true]);
const _decision = _Param('decision', '处理状态', AideaDecision.values);
const _updated = _Param('updated', '新更新', [true, false]);
const _prompts = _Param('prompts', '提示卡', [4, 2, 1]);
const _steps = [
  AideaTaskStep('整理行程', AideaTaskStatus.done, detail: '京都 · 5 天'),
  AideaTaskStep('检查日程冲突', AideaTaskStatus.done, detail: '没有冲突'),
  AideaTaskStep('写入日历', AideaTaskStatus.waitingConfirm, detail: '5 个全天事项'),
];
const _details = {'日历': '个人', '时间': '12 月 18 日至 22 日', '地点': '日本 · 京都'};
const _suggestions = ['帮我规划一次旅行', '整理本周工作进展', '分析一份数据', '安排明天的日程'];
const _art = _MapPreview();

final _agent = [
  _Demo('模型选择', 'AideaModelPickerPill', Icons.auto_awesome_outlined, [_provider, _thinking], (context, a) {
    final p = a.get(_provider), think = a.get(_thinking);
    return (
      view: Builder(
        builder: (anchor) => AideaModelPickerPill(
          provider: p,
          model: p.label,
          thinking: think ? '思考 中' : null,
          onPressed: () async {
            final selected = await showAideaPopover<AideaProvider>(
              anchor,
              builder: (context) => AideaButtonList(
                grouped: false,
                items: [
                  for (final provider in AideaProvider.values)
                    AideaButtonListItem(
                      provider.label,
                      leading: AideaProviderMark(provider),
                      checked: p == provider,
                      onPressed: () => Navigator.pop(context, provider),
                    ),
                ],
              ),
            );
            if (anchor.mounted && selected != null) a.set(_provider, selected);
          },
        ),
      ),
      code:
          """AideaModelPickerPill(
  provider: AideaProvider.${p.name},
  model: '${p.label}',
  thinking: ${think ? "'思考 中'" : "null"},
  onPressed: () {},
)""",
    );
  }),
  _Demo(
    '输入栏',
    'AideaComposer',
    Icons.edit_note_rounded,
    [_sendMode, _attachment, _quote, _tools, _thinking, _busy, _drag],
    (context, a) {
      final sendMode = a.get(_sendMode),
          busy = a.get(_busy),
          tools = a.get(_tools),
          think = a.get(_thinking),
          files = a.get(_attachment),
          quote = a.get(_quote),
          drag = a.get(_drag);
      return (
        view: AideaComposer(
          sendMode: sendMode,
          busy: busy,
          tools: tools,
          thinking: think,
          attachments: files ? const ['京都行程.pdf'] : const [],
          quote: quote ? '第三天去岚山' : null,
          dragging: drag,
          onTools: (v) => a.set(_tools, v),
          onThinking: (v) => a.set(_thinking, v),
          onSend: (_) => a.set(_busy, true),
          onStop: () => a.set(_busy, false),
          onAttach: () => a.set(_attachment, true),
          onRemove: (_) => a.set(_attachment, false),
          onClearQuote: () => a.set(_quote, false),
        ),
        code:
            """AideaComposer(
  sendMode: AideaSendMode.${sendMode.name},
  attachments: ${files ? "const ['京都行程.pdf']" : "const []"},
  quote: ${quote ? "'第三天去岚山'" : "null"},
  tools: $tools, thinking: $think, busy: $busy, dragging: $drag,
  onTools: (value) {}, onThinking: (value) {},
  onAttach: () {}, onRemove: (name) {}, onClearQuote: () {},
  onSend: (text) {}, onStop: () {},
)""",
      );
    },
  ),
  _Demo('消息气泡', 'AideaMessageBubble', Icons.forum_outlined, [_user, _thinking], (context, a) {
    final user = a.get(_user), think = a.get(_thinking) && !user;
    final text = user ? '把京都行程加入我的日历。' : '已整理好 5 天的行程，和现有日程没有冲突。确认后，我会写入你的个人日历。';
    return (
      view: AideaMessageBubble(text, user: user, thinking: think ? '核对了日期和现有日程。' : null),
      code:
          "AideaMessageBubble(\n  '$text',\n  user: $user,\n  thinking: ${think ? "'核对了日期和现有日程。'" : "null"},\n)",
    );
  }),
  _Demo('任务状态', 'AideaTaskStatusGlyph', Icons.timelapse, [_status, _progress], (context, a) {
    final status = a.get(_status), p = a.get(_progress);
    return (
      view: AideaTaskStatusGlyph(status, progress: p),
      code: 'AideaTaskStatusGlyph(AideaTaskStatus.${status.name}, progress: $p)',
    );
  }),
  _Demo('任务卡片', 'AideaTaskCard', Icons.checklist_rounded, [_status, _progress], (context, a) {
    final s = a.get(_status), p = a.get(_progress);
    return (
      view: AideaTaskCard(
        title: '同步京都行程',
        status: s,
        progress: p,
        steps: [..._steps.take(2), AideaTaskStep('写入日历', s)],
      ),
      code:
          """AideaTaskCard(
  title: '同步京都行程',
  status: AideaTaskStatus.${s.name}, progress: $p,
  steps: const [
    AideaTaskStep('整理行程', AideaTaskStatus.done),
    AideaTaskStep('检查日程冲突', AideaTaskStatus.done),
    AideaTaskStep('写入日历', AideaTaskStatus.${s.name}),
  ],
)""",
    );
  }),
  _Demo('授权确认', 'AideaConfirmCard', Icons.shield_outlined, [_decision], (context, a) {
    final v = a.get(_decision);
    return (
      view: AideaConfirmCard(
        title: '将 5 个事项写入日历？',
        decision: v,
        details: _details,
        onDecision: (d) => a.set(_decision, d),
      ),
      code:
          """AideaConfirmCard(
  title: '将 5 个事项写入日历？',
  decision: AideaDecision.${v.name},
  details: const {'日历': '个人', '时间': '12 月 18 日至 22 日', '地点': '日本 · 京都'},
  onDecision: (decision) {},
)""",
    );
  }),
  _Demo('成果物', 'AideaArtifactCard', Icons.article_outlined, [_selected, _updated], (context, a) {
    final selected = a.get(_selected), updated = a.get(_updated);
    return (
      view: AideaArtifactCard(
        title: '京都五日行程',
        subtitle: '5 天 · 12 个地点',
        preview: _art,
        selected: selected,
        updated: updated,
        onPressed: () => a.set(_selected, !selected),
      ),
      code:
          """AideaArtifactCard(
  title: '京都五日行程', subtitle: '5 天 · 12 个地点',
  preview: const Icon(Icons.map_outlined),
  selected: $selected, updated: $updated, onPressed: () {},
)""",
    );
  }),
  _Demo('欢迎页', 'AideaEmptyState', Icons.lightbulb_outline, [_prompts], (context, a) {
    final prompts = _suggestions.take(a.get(_prompts)).toList();
    return (
      view: AideaEmptyState(prompts: prompts, onPrompt: (v) => _notice(context, v)),
      code: "AideaEmptyState(\n  prompts: const ['${prompts.join("', '")}'],\n  onPrompt: (text) {},\n)",
    );
  }, aliases: '空状态'),
];

class _MapPreview extends StatelessWidget {
  const _MapPreview();
  @override
  Widget build(BuildContext context) => Semantics(
    image: true,
    label: '京都行程示意图',
    child: ClipRRect(
      borderRadius: BorderRadius.circular(context.aidea.radii.menu),
      child: CustomPaint(painter: _TripMap(context.colors.isDark)),
    ),
  );
}

// Miniature of the itinerary in the HTML prototype. Coordinates are local
// illustration data, never a geographic or routing source.
class _TripMap extends CustomPainter {
  const _TripMap(this.dark);
  final bool dark;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 520, size.height / 330);
    final paint = Paint();
    canvas.drawPaint(paint..color = dark ? const Color(0xff262523) : const Color(0xfff5f1e9));
    paint.color = dark ? const Color(0xff2c3428) : const Color(0xffdce6d2);
    canvas.drawPath(
      Path()
        ..lineTo(176, 0)
        ..cubicTo(132, 80, 50, 100, 0, 190)
        ..close(),
      paint,
    );
    canvas.drawPath(
      Path()
        ..moveTo(468, 0)
        ..lineTo(520, 0)
        ..lineTo(520, 330)
        ..lineTo(502, 330)
        ..cubicTo(416, 205, 500, 160, 468, 0),
      paint,
    );
    paint
      ..color = dark ? const Color(0x0fffffff) : const Color(0x1a786450)
      ..strokeWidth = 1.5;
    for (double x = 182; x <= 446; x += 24) {
      canvas.drawLine(Offset(x, 36), Offset(x, 318), paint);
    }
    for (double y = 44; y <= 316; y += 24) {
      canvas.drawLine(Offset(168, y), Offset(452, y), paint);
    }
    paint
      ..color = dark ? const Color(0xff2f4e66) : const Color(0xff9cc3df)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    canvas.drawPath(
      Path()
        ..moveTo(356, 0)
        ..cubicTo(360, 70, 366, 230, 388, 330)
        ..moveTo(30, 0)
        ..cubicTo(68, 124, 116, 268, 236, 330),
      paint,
    );
    const origin = Offset(318, 268);
    const routes = [
      (Color(0xff3e8e6e), [origin, Offset(96, 135), Offset(142, 102)]),
      (Color(0xff4c7bb5), [origin, Offset(322, 172), Offset(408, 111), Offset(432, 60)]),
      (Color(0xffd4572c), [origin, Offset(418, 212), Offset(394, 156), Offset(285, 109)]),
    ];
    for (final (color, points) in routes) {
      paint
        ..color = color
        ..strokeWidth = 4
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = Path()..moveTo(origin.dx, origin.dy);
      for (var i = 1; i < points.length; i++) {
        final mid = Offset.lerp(points[i - 1], points[i], .5)!;
        path.quadraticBezierTo(mid.dx - 24, mid.dy - 8, points[i].dx, points[i].dy);
      }
      canvas.drawPath(path, paint);
      for (final point in points.skip(1)) {
        canvas.drawCircle(
          point,
          7,
          paint
            ..style = PaintingStyle.fill
            ..color = Colors.white,
        );
        canvas.drawCircle(
          point,
          7,
          paint
            ..style = PaintingStyle.stroke
            ..color = color,
        );
      }
    }
    canvas.drawCircle(
      origin,
      11,
      paint
        ..style = PaintingStyle.fill
        ..color = const Color(0xff1d1d1f),
    );
    canvas.drawCircle(origin, 4, paint..color = Colors.white);
  }

  @override
  bool shouldRepaint(_TripMap old) => old.dark != dark;
}
