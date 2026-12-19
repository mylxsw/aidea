import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../foundation/action.dart';
import '../../theme/aidea_theme.dart';
import '../../tokens/metrics.dart';
import '../controls/buttons.dart';
import '../controls/selection.dart';
import '../controls/text_field.dart';
import '../overlays/presentation.dart';

enum AideaAuthMode { account, verify, signup, reset }

typedef AideaAuthInput = ({AideaAuthMode mode, String account, String code, String password, String invite});

class AideaAuthCard extends StatefulWidget {
  const AideaAuthCard({
    super.key,
    this.mode,
    this.onModeChanged,
    this.initialMode = AideaAuthMode.account,
    required this.onSubmit,
    required this.onSendCode,
    this.onApple,
    this.socialUnavailable = false,
    this.onWechat,
    this.onTerms,
    this.onPrivacy,
    this.error,
    this.newAccount = false,
    this.busy = false,
  });

  /// When controlled, the host advances from account to verify only after
  /// onSubmit has completed account discovery. Navigation emits onModeChanged.
  final AideaAuthMode? mode;
  final ValueChanged<AideaAuthMode>? onModeChanged;
  final AideaAuthMode initialMode;
  final ValueChanged<AideaAuthInput> onSubmit;
  final void Function(String, AideaAuthMode) onSendCode;
  final VoidCallback? onApple, onWechat;
  final VoidCallback? onTerms, onPrivacy;
  final String? error;
  final bool newAccount, busy, socialUnavailable;
  @override
  State<AideaAuthCard> createState() => _AuthState();
}

class _AuthState extends State<AideaAuthCard> {
  late AideaAuthMode localMode = widget.initialMode;
  AideaAuthMode get mode => widget.mode ?? localMode;
  Timer? countdown, submitGuard;
  int seconds = 0;
  @override
  void didUpdateWidget(AideaAuthCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.mode != widget.mode) resetFields();
    if (oldWidget.busy && !widget.busy) {
      submitGuard?.cancel();
      if (widget.error != null && widget.error != oldWidget.error) resetCountdown();
    }
  }

  final account = TextEditingController(),
      password = TextEditingController(),
      code = TextEditingController(),
      invite = TextEditingController();
  bool agreed = false, usePassword = false;
  String? error;
  bool get first => mode == AideaAuthMode.account;
  bool get verify => mode == AideaAuthMode.verify;
  bool get signup => mode == AideaAuthMode.signup;
  bool get needsCode => !first && (!verify || !usePassword || widget.newAccount);
  bool get needsPassword => !first && (!verify || usePassword && !widget.newAccount);
  @override
  void dispose() {
    countdown?.cancel();
    submitGuard?.cancel();
    for (final c in [account, password, code, invite]) {
      c.dispose();
    }
    super.dispose();
  }

  void go(AideaAuthMode next) {
    if (widget.busy) return;
    if (widget.mode == null) {
      setState(() {
        localMode = next;
        resetFields();
      });
    }
    widget.onModeChanged?.call(next);
  }

  void resetCountdown() {
    countdown?.cancel();
    seconds = 0;
  }

  void resetFields() {
    resetCountdown();
    submitGuard?.cancel();
    error = null;
    usePassword = false;
    password.clear();
    code.clear();
    invite.clear();
  }

  void sendCode() {
    if (widget.busy || seconds > 0 || !validAccount()) return;
    setState(() {
      seconds = 60;
      error = null;
    });
    countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => seconds = (60 - timer.tick).clamp(0, 60));
      if (seconds == 0) timer.cancel();
    });
    widget.onSendCode(account.text.trim(), mode);
  }

  bool fail(String text) {
    setState(() => error = text);
    return false;
  }

  bool validAccount() {
    if (!RegExp(r'^(?:1\d{10}|[^\s@]+@[^\s@]+\.[^\s@]+)$').hasMatch(account.text.trim())) {
      return fail('请输入 11 位手机号或邮箱地址');
    }
    return true;
  }

  bool consent() => agreed || fail('请先阅读并同意用户协议与隐私政策');
  void submit() {
    if (widget.busy || (submitGuard?.isActive ?? false) || !validAccount()) return;
    if ((first || signup) && !consent()) return;
    if (needsCode && !RegExp(r'^\d{6}$').hasMatch(code.text)) {
      fail('请输入 6 位验证码');
      return;
    }
    final pwd = password.text;
    if (needsPassword) {
      if (pwd.isEmpty) {
        fail('请输入密码');
        return;
      }
      if (!verify &&
          (pwd.length < 8 ||
              pwd.length > 20 ||
              !pwd.contains(RegExp('[a-zA-Z]')) ||
              !pwd.contains(RegExp('[0-9]')))) {
        fail('密码须为 8–20 位，含字母和数字');
        return;
      }
    }
    setState(() => error = null);
    submitGuard = Timer(const Duration(milliseconds: 400), () => submitGuard = null);
    widget.onSubmit((
      mode: mode,
      account: account.text.trim(),
      code: needsCode ? code.text : '',
      password: needsPassword ? pwd : '',
      invite: invite.text,
    ));
    if (mounted && first && widget.mode == null) go(AideaAuthMode.verify);
  }

  @override
  Widget build(BuildContext context) {
    final t = context.aidea;
    final phone = t.touch && MediaQuery.sizeOf(context).width < 640;
    final title = switch (mode) {
      AideaAuthMode.account => '登录 AIdea',
      AideaAuthMode.verify => widget.newAccount ? '验证并注册' : '验证账号',
      AideaAuthMode.signup => '创建账号',
      AideaAuthMode.reset => '重置密码',
    };
    Widget link(String label, VoidCallback? action) =>
        AideaButton(label, size: AideaSize.small, role: AideaButtonRole.text, onPressed: action);
    Widget social(IconData icon, String label, VoidCallback action, Color background, Color ink) => Tooltip(
      message: label,
      child: AideaAction(
        label: label,
        disabled: widget.busy,
        onPressed: () {
          if (widget.socialUnavailable || consent()) {
            setState(() => error = null);
            action();
          }
        },
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: background,
            border: Border.all(width: .5, color: t.colors.hairline),
            boxShadow: const [BoxShadow(color: Color(0x0f000000), offset: Offset(0, 2), blurRadius: 6)],
          ),
          child: Icon(icon, color: ink, size: 24),
        ),
      ),
    );
    final hero = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(phone ? 21 : 14),
          child: Image.asset(
            'assets/aidea.webp',
            package: 'aidea_design',
            width: phone ? 92 : 60,
            height: phone ? 92 : 60,
          ),
        ),
        const SizedBox(height: 8),
        Text(title, style: phone ? t.typography.display : t.typography.title.copyWith(fontSize: 22)),
        const SizedBox(height: 2),
        Text('对话、做任务，都在这里', style: t.typography.body.copyWith(color: t.colors.labelSecondary)),
      ],
    );
    return Center(
      widthFactor: 1,
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 392),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 20,
          children: [
            if (phone && first)
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 240),
                child: Center(child: hero),
              ),
            AideaOverlaySurface(
              tier: AideaGlassTier.thick,
              radius: phone
                  ? const BorderRadius.vertical(top: Radius.circular(38), bottom: Radius.circular(46))
                  : BorderRadius.circular(28),
              padding: phone
                  // The consent row already brings its own touch-target spacing.
                  ? EdgeInsets.fromLTRB(20, 22, 20, first ? 12 : 26)
                  : const EdgeInsets.fromLTRB(26, 26, 26, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  if (first && !phone) Padding(padding: const EdgeInsets.only(bottom: 4), child: hero),
                  if (!first)
                    Row(
                      children: [
                        AideaIconButton(
                          LucideIcons.chevronLeft,
                          tooltip: '返回',
                          onPressed: () => go(AideaAuthMode.account),
                        ),
                        Expanded(
                          child: Text(
                            title,
                            style: t.typography.heading.copyWith(
                              fontSize: t.touch ? 19 : 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  if (error ?? widget.error case final message?)
                    Semantics(
                      liveRegion: true,
                      child: Text(message, style: t.typography.caption.copyWith(color: t.colors.critical)),
                    ),
                  if (!verify)
                    AideaTextField(
                      controller: account,
                      enabled: !widget.busy,
                      placeholder: '手机号或邮箱',
                      leading: const Icon(LucideIcons.user),
                      onSubmitted: first ? (_) => submit() : null,
                      onChanged: (_) => setState(() {
                        resetCountdown();
                        code.clear();
                        error = null;
                      }),
                    )
                  else ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: t.colors.glassLens,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        spacing: 8,
                        children: [
                          Expanded(
                            child: Text(
                              account.text,
                              style: t.typography.control,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          link(
                            '更换',
                            widget.busy
                                ? null
                                : () {
                                    account.clear();
                                    go(AideaAuthMode.account);
                                  },
                          ),
                        ],
                      ),
                    ),
                    if (widget.newAccount)
                      Text('这个账号还没注册，验证后自动创建', style: t.typography.caption)
                    else
                      AideaSegmentedControl(
                        items: const {false: '验证码登录', true: '密码登录'},
                        value: usePassword,
                        style: AideaSegmentStyle.flat,
                        expanded: true,
                        onChanged: (v) => setState(() {
                          if (widget.busy) return;
                          usePassword = v;
                          password.clear();
                          code.clear();
                          error = null;
                        }),
                      ),
                  ],
                  if (needsCode)
                    AideaTextField(
                      key: const ValueKey('code'),
                      controller: code,
                      enabled: !widget.busy,
                      leading: const Icon(LucideIcons.shieldCheck),
                      placeholder: '验证码',
                      onSubmitted: (_) => submit(),
                      trailing: link(
                        seconds == 0 ? '获取验证码' : '$seconds 秒后重发',
                        widget.busy || seconds > 0 ? null : sendCode,
                      ),
                    ),
                  if (needsPassword)
                    AideaTextField(
                      key: const ValueKey('password'),
                      controller: password,
                      enabled: !widget.busy,
                      leading: const Icon(LucideIcons.lockKeyhole),
                      placeholder: verify
                          ? '密码'
                          : signup
                          ? '设置密码（8–20 位，含字母和数字）'
                          : '新密码',
                      obscureText: true,
                      revealable: true,
                      onSubmitted: (_) => submit(),
                    ),
                  if (signup || verify && widget.newAccount)
                    AideaTextField(
                      controller: invite,
                      enabled: !widget.busy,
                      leading: const Icon(LucideIcons.ticket),
                      placeholder: '邀请码（选填）',
                      onSubmitted: (_) => submit(),
                    ),
                  AideaButton(
                    first
                        ? '继续'
                        : verify
                        ? widget.newAccount
                              ? '注册并登录'
                              : '登录'
                        : title,
                    expanded: true,
                    role: AideaButtonRole.primary,
                    loading: widget.busy,
                    onPressed: submit,
                  ),
                  if (first || verify && usePassword)
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      children: [
                        if (first) link('创建账号', () => go(AideaAuthMode.signup)),
                        link('忘记密码', () => go(AideaAuthMode.reset)),
                      ],
                    ),
                  if (first && (widget.onApple != null || widget.onWechat != null)) ...[
                    Row(
                      children: [
                        const Expanded(child: Divider()),
                        Text('  其它登录方式  ', style: t.typography.caption),
                        const Expanded(child: Divider()),
                      ],
                    ),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 14,
                      children: [
                        if (widget.onApple != null)
                          social(
                            LucideIcons.apple,
                            '通过 Apple 登录',
                            widget.onApple!,
                            t.colors.label,
                            t.colors.bg,
                          ),
                        if (widget.onWechat != null)
                          social(
                            LucideIcons.messagesSquare,
                            '微信登录',
                            widget.onWechat!,
                            t.colors.card,
                            const Color(0xff07c160),
                          ),
                      ],
                    ),
                  ],
                  if (first || signup)
                    // Line the 18pt box up with the fields, not its larger touch target.
                    Transform.translate(
                      offset: Offset(t.touch ? (18 - t.metrics.control) / 2 : 0, 0),
                      child: Row(
                        children: [
                          AideaCheckbox(
                            label: '同意协议',
                            value: agreed,
                            onChanged: (v) => setState(() {
                              agreed = v;
                              error = null;
                            }),
                          ),
                          SizedBox(width: t.touch ? 0 : 6),
                          Expanded(
                            child: Wrap(
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 3,
                              children: [
                                Text('已阅读并同意', style: t.typography.caption),
                                AideaAction(
                                  onPressed: widget.onTerms,
                                  child: Text(
                                    '用户协议',
                                    style: t.typography.caption.copyWith(color: t.colors.accentInk),
                                  ),
                                ),
                                Text('和', style: t.typography.caption),
                                AideaAction(
                                  onPressed: widget.onPrivacy,
                                  child: Text(
                                    '隐私政策',
                                    style: t.typography.caption.copyWith(color: t.colors.accentInk),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  if (signup)
                    Center(child: link('已有账号？直接登录', widget.busy ? null : () => go(AideaAuthMode.account))),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AideaAuthBackground extends StatelessWidget {
  const AideaAuthBackground({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ColoredBox(
      color: context.colors.bgSecondary,
      child: LayoutBuilder(
        builder: (_, box) => Stack(
          fit: StackFit.expand,
          children: [
            for (final (center, w, h, color) in [
              (
                const Alignment(-.64, -.76),
                520,
                380,
                dark ? const Color(0x38ff8c3c) : const Color(0x6bffb05c),
              ),
              (
                const Alignment(.76, -.56),
                460,
                400,
                dark ? const Color(0x24ff468c) : const Color(0x38ff5ea0),
              ),
              (const Alignment(.4, .84), 520, 420, dark ? const Color(0x293c8cff) : const Color(0x385cb6ff)),
              if (!dark) (const Alignment(-.84, .76), 420, 360, const Color(0x4dffd65a)),
            ])
              Positioned.fromRect(
                rect: Rect.fromCenter(center: center.alongSize(box.biggest), width: h * 2.0, height: h * 2.0),
                child: Transform.scale(
                  scaleX: w / h,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(radius: .31, colors: [color, color.withValues(alpha: 0)]),
                    ),
                  ),
                ),
              ),
            child,
          ],
        ),
      ),
    );
  }
}

class AideaAccountAvatar extends StatelessWidget {
  const AideaAccountAvatar({super.key, this.name, this.image});
  final String? name;
  final ImageProvider? image;
  @override
  Widget build(BuildContext context) {
    final initial = name?.trim().characters.firstOrNull;
    return DecoratedBox(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xfff08a5d), Color(0xffc4512a)],
        ),
      ),
      child: CircleAvatar(
        radius: context.aidea.touch ? 17 : 14,
        backgroundColor: Colors.transparent,
        foregroundImage: image,
        child: initial == null
            ? Icon(LucideIcons.user, color: context.colors.onAccent)
            : Text(
                initial,
                style: context.type.caption.copyWith(
                  fontWeight: FontWeight.w700,
                  color: context.colors.onAccent,
                ),
              ),
      ),
    );
  }
}

class AideaBalanceCard extends StatelessWidget {
  const AideaBalanceCard({
    super.key,
    required this.name,
    required this.balance,
    required this.onBuy,
    required this.onHistory,
  });
  final String name;
  final int? balance;
  final VoidCallback onBuy, onHistory;
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
    foregroundDecoration: const BoxDecoration(
      gradient: RadialGradient(
        center: Alignment(.7, -.9),
        radius: .44,
        colors: [Color(0x60ffdc96), Color(0x00ffdc96)],
      ),
    ),
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(16),
      boxShadow: const [BoxShadow(color: Color(0x40b8461f), blurRadius: 30, offset: Offset(0, 10))],
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xffe8784a), Color(0xffc9472a), Color(0xff9e3a2a)],
        stops: [0, .6, 1],
      ),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '智慧果余额 · $name',
          style: context.type.body.copyWith(color: Colors.white),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        Text(
          balance?.toString() ?? '—',
          style: const TextStyle(color: Colors.white, fontSize: 38, fontWeight: FontWeight.bold),
        ),
        Text(
          '托管模型按用量扣除 · 自有 Key 的模型不消耗',
          style: context.type.caption.copyWith(color: Colors.white.withValues(alpha: .85)),
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xffac3928),
              ),
              onPressed: onBuy,
              child: const Text('购买智慧果'),
            ),
            const SizedBox(width: 8),
            TextButton(
              style: TextButton.styleFrom(backgroundColor: Colors.white24, foregroundColor: Colors.white),
              onPressed: onHistory,
              child: const Text('使用明细'),
            ),
          ],
        ),
      ],
    ),
  );
}
