part of 'desktop.dart';

Future<bool> _confirmLogout(BuildContext context) async =>
    await showAideaDialog(
      context,
      title: '退出登录？',
      message: '退出此设备上的 AIdea 账户',
    ) ==
    true;

void showAccount(
  BuildContext context,
  V3AppServices app,
  VoidCallback byok, {
  bool reauth = false,
  bool purchase = false,
}) {
  showAideaGlassDialog<void>(
    context: context,
    builder: (_) => _Account(app, byok, reauth: reauth, purchase: purchase),
  );
}

class _Account extends StatefulWidget {
  const _Account(
    this.app,
    this.byok, {
    required this.reauth,
    required this.purchase,
  });
  final bool reauth, purchase;
  final V3AppServices app;
  final VoidCallback byok;
  @override
  State<_Account> createState() => _AccountState();
}

class _AccountState extends State<_Account> {
  late final account = widget.app.account;
  bool busy = false, newAccount = false;
  String? error, codeId, recipient;
  AideaAuthMode mode = AideaAuthMode.account;
  List<Widget> rows = [];
  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action();
    } catch (_) {
      error = '操作失败，请检查输入或网络后重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void unavailable(String provider) => setState(() {
    error = '$provider登录尚未配置，请使用手机号或邮箱，通过验证码或密码登录。';
  });
  void sendCode(String name, AideaAuthMode value) => run(() async {
    final type = name.contains('@') ? 'email' : 'sms';
    codeId = null;
    recipient = name;
    codeId = value == AideaAuthMode.reset
        ? await account.api.sendResetPasswordCode(name, verifyType: type)
        : await account.sendCode(
            name,
            verifyType: type,
            signup: value == AideaAuthMode.signup || newAccount,
          );
  });
  void submit(AideaAuthInput value) => run(() async {
    final name = value.account;
    if (value.mode == AideaAuthMode.account) {
      newAccount = !(await account.api.checkPhoneExists(name)).exist;
      mode = AideaAuthMode.verify;
      return;
    }
    if (value.code.isNotEmpty && (codeId == null || recipient != name)) {
      error = '请先获取验证码';
      return;
    }
    if (value.mode == AideaAuthMode.reset) {
      await account.api.resetPasswordByCode(
        username: name,
        password: value.password,
        verifyCodeId: codeId!,
        verifyCode: value.code,
      );
      mode = AideaAuthMode.account;
      return;
    }
    if (value.mode == AideaAuthMode.signup) {
      await account.authenticate(
        account.api.signupWithPassword(
          username: name,
          password: value.password,
          verifyCodeId: codeId!,
          verifyCode: value.code,
          inviteCode: value.invite,
        ),
      );
    } else if (value.code.isNotEmpty) {
      await account.verify(name, codeId!, value.code, inviteCode: value.invite);
    } else {
      await account.login(name, value.password);
    }
    await widget.app.models.refreshCatalog();
    if (mounted && widget.reauth) Navigator.pop(context);
  });
  @override
  void initState() {
    super.initState();
    if (widget.purchase && account.signedIn) products();
  }

  void usage() => run(() async {
    rows = [
      for (final item in await account.usage())
        AideaButtonListItem(
          item.date,
          value: item.usageLabel,
          chevron: true,
          onPressed: () => details(item.date, 0),
        ),
    ];
    if (rows.isEmpty) rows = [const Text('暂无使用记录')];
  });
  void details(String date, int offset) => run(() async {
    final data = await account.details(date, offset: offset, limit: 21);
    rows = [
      Text(date),
      for (final item in data.take(20))
        AideaButtonListItem(
          item.type,
          subtitle: item.createdAt,
          value: item.balanceChange,
        ),
      Wrap(
        spacing: gap,
        children: [
          if (offset > 0)
            AideaButton('上一页', onPressed: () => details(date, offset - 20)),
          if (data.length > 20)
            AideaButton('下一页', onPressed: () => details(date, offset + 20)),
        ],
      ),
    ];
  });
  void notifications([int start = 0]) => run(() async {
    final page = await account.notifications(startId: start);
    if (!mounted) return;
    rows = [
      if (page.data.isEmpty) const Text('暂无通知'),
      for (final n in page.data)
        AideaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(n.title),
              SelectableText(n.content, style: context.type.caption),
            ],
          ),
        ),
      if (page.data.length == page.perPage && page.lastId != start)
        AideaButton('下一页', onPressed: () => notifications(page.lastId)),
    ];
  });
  void products() => run(() async {
    final products = await account.products();
    rows = [
      if (products.consume.isEmpty) const Text('暂无套餐'),
      for (final product in products.consume)
        AideaButtonListItem(
          product.name,
          subtitle: product.expirePolicyText,
          value: products.preferUSD
              ? product.retailPriceUSDText
              : product.retailPriceText,
          onPressed: () => run(() async {
            if (await showAideaDialog(
                  context,
                  title: '创建订单？',
                  message: product.name,
                ) !=
                true) {
              return;
            }
            final order = await account.order(product.id);
            rows = [
              SelectableText(order.paymentId),
              AideaButton('查询支付状态', onPressed: () => payment(order.paymentId)),
            ];
          }),
        ),
    ];
  });
  void payment(String id) => run(() async {
    final status = await account.payment(id.trim());
    if (status.success) await account.refresh();
    rows = [
      Text(status.success ? '已支付' : status.note ?? '未支付'),
      AideaButton('重新查询', onPressed: () => payment(id)),
    ];
  });
  void legal(String page) => guard(context, () async {
    await MacSecretStore.channel.invokeMethod<bool>('legal', page);
  });
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: account,
    builder: (context, _) {
      if (!account.signedIn || widget.reauth) {
        final card = AideaAuthCard(
          mode: mode,
          newAccount: newAccount,
          busy: busy,
          error: error ?? account.error,
          socialUnavailable: true,
          onApple: () => unavailable('Apple '),
          onWechat: () => unavailable('微信'),
          onSubmit: submit,
          onSendCode: sendCode,
          onModeChanged: (v) => setState(() {
            mode = v;
            codeId = recipient = null;
            error = null;
            newAccount = false;
          }),
          onTerms: () => legal('terms-user'),
          onPrivacy: () => legal('privacy-policy'),
        );
        if (widget.reauth) {
          return Dialog(
            backgroundColor: Colors.transparent,
            elevation: 0,
            insetPadding: inset,
            child: SingleChildScrollView(
              child: Stack(
                children: [
                  card,
                  Positioned(
                    top: gap,
                    right: gap,
                    child: AideaIconButton.close(
                      onPressed: () => Navigator.pop(context),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        return Material(
          color: Colors.transparent,
          child: AideaAuthBackground(
            child: Stack(
              children: [
                Positioned.fill(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: inset,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        spacing: gap,
                        children: [
                          card,
                          AideaButton(
                            '使用自配模型',
                            onPressed: () {
                              Navigator.pop(context);
                              widget.byok();
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Positioned(
                  top: gap,
                  left: Theme.of(context).platform == TargetPlatform.macOS
                      ? AideaSpacing.macWindowControls
                      : gap,
                  child: AideaIconButton.close(
                    onPressed: () => Navigator.pop(context),
                  ),
                ),
              ],
            ),
          ),
        );
      }
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: SizedBox(
          width: 480,
          child: AideaOverlaySurface(
            tier: AideaGlassTier.thick,
            radius: BorderRadius.circular(context.aidea.radii.sheet),
            padding: inset,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: gap,
                children: [
                  Stack(
                    alignment: Alignment.center,
                    children: [
                      Text(
                        widget.purchase ? '选择套餐' : '智慧果',
                        style: context.type.heading,
                      ),
                      Row(
                        children: [
                          AideaIconButton.close(
                            onPressed: () => Navigator.pop(context),
                          ),
                          const Spacer(),
                          AideaIconButton(
                            LucideIcons.refreshCw,
                            tooltip: '刷新',
                            onPressed: widget.purchase
                                ? products
                                : () => run(account.refresh),
                          ),
                        ],
                      ),
                    ],
                  ),
                  if (!widget.purchase) ...[
                    AideaBalanceCard(
                      balance: account.quota?.total,
                      name: account.user?.user.displayName() ?? 'AIdea',
                      onBuy: products,
                      onHistory: usage,
                    ),
                    AideaGroupedSurface(
                      children: [
                        for (final item in account.quota?.details ?? [])
                          AideaButtonListItem(
                            item.note ?? '配额',
                            leading: AideaSettingIcon(
                              LucideIcons.gift,
                              color: context.colors.accentFill,
                            ),
                            value: '${item.rest} / ${item.quota}',
                          ),
                        AideaButtonListItem(
                          '系统通知',
                          leading: AideaSettingIcon(
                            LucideIcons.bell,
                            color: context.colors.critical,
                          ),
                          chevron: true,
                          onPressed: notifications,
                        ),
                      ],
                    ),
                  ],
                  if (widget.purchase) ...rows,
                  AideaTextField(
                    placeholder: '输入订单号，回车查询支付状态',
                    onSubmitted: payment,
                  ),
                  if (busy) const AideaProgressRing(),
                  if (error != null || account.error != null)
                    Text(error ?? account.error!),
                  if (!widget.purchase) ...rows,
                  if (!widget.purchase)
                    AideaButton(
                      '退出登录',
                      role: AideaButtonRole.danger,
                      onPressed: () => run(() async {
                        final epoch = account.sessionEpoch;
                        if (!await _confirmLogout(context) ||
                            !mounted ||
                            account.sessionEpoch != epoch) {
                          return;
                        }
                        await account.logout();
                        mode = AideaAuthMode.account;
                        rows = [];
                        newAccount = false;
                        codeId = null;
                      }),
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _PendingDeletion extends StatefulWidget {
  const _PendingDeletion(this.name);
  final String name;
  @override
  State<_PendingDeletion> createState() => _PendingDeletionState();
}

class _PendingDeletionState extends State<_PendingDeletion> {
  late final Timer timer;
  int seconds = 8;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (seconds > 1) {
        setState(() => seconds--);
      } else {
        t.cancel();
        if (ModalRoute.of(context)?.isCurrent == true) {
          Navigator.pop(context, true);
        }
      }
    });
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    spacing: gap,
    children: [
      Text('${widget.name} 将在 $seconds 秒后删除'),
      const Text('删除后使用此 Key 的应用将无法访问，且不可恢复。'),
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          AideaButton('立即删除', onPressed: () => Navigator.pop(context, true)),
          AideaButton(
            '撤销',
            role: AideaButtonRole.primary,
            onPressed: () => Navigator.pop(context, false),
          ),
        ],
      ),
    ],
  );
}

class _AccountSettings extends StatefulWidget {
  const _AccountSettings(
    this.app,
    this.tab,
    this.byok, {
    required this.onUsage,
    super.key,
  });
  final VoidCallback onUsage;
  final V3AppServices app;
  final int tab;
  final VoidCallback byok;
  @override
  State<_AccountSettings> createState() => _AccountSettingsState();
}

class _AccountSettingsState extends State<_AccountSettings> {
  late final account = widget.app.account;
  final name = TextEditingController();
  final input = TextEditingController(), code = TextEditingController();
  bool creating = false, managing = false;
  bool expanded = false, checking = false;
  String? release, updateError;
  bool probing = false;
  Map<String, String> latency = {};
  Future<void> recheck() async {
    if (probing || !account.signedIn) return;
    final epoch = account.sessionEpoch;
    setState(() {
      probing = true;
      latency = {};
    });
    final probes = <String, Future<Object?> Function()>{
      '账户资料': account.api.userInfo,
      '智慧果余额': account.api.quotaDetails,
      '模型列表': account.api.models,
      '使用统计': account.usage,
      '系统通知': () => account.api.notifications(perPage: 1),
    };
    final results = await Future.wait(
      probes.entries.map((entry) async {
        final timer = Stopwatch()..start();
        try {
          final response = await entry.value().timeout(
            const Duration(seconds: 12),
          );
          return MapEntry(
            entry.key,
            response == null ? '无数据' : '${timer.elapsedMilliseconds} ms',
          );
        } catch (_) {
          return MapEntry(entry.key, '检查失败');
        }
      }),
    );
    if (mounted) {
      setState(() {
        probing = false;
        if (epoch == account.sessionEpoch) latency = Map.fromEntries(results);
      });
    }
  }

  Future<void> rename() async {
    final next = input.text.trim();
    if (next.isEmpty || next.characters.length > 16) {
      setState(() => error = '昵称需要 1 到 16 个字符');
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      await account.api.updateUserRealname(realname: next);
      if (!mounted) return;
      await account.refresh();
      if (mounted) {
        setState(() {
          managing = false;
          action = null;
          input.clear();
        });
      }
    } catch (_) {
      if (mounted) setState(() => error = '昵称保存失败，请重试');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> checkRelease() async {
    if (checking) return;
    setState(() {
      checking = true;
      release = updateError = null;
    });
    try {
      release = await widget.app.latestRelease();
    } catch (e) {
      updateError = e is StateError ? e.message : '检查失败，请检查网络';
    } finally {
      if (mounted) setState(() => checking = false);
    }
  }

  String? action, verification;

  void manage(String? next) => setState(() {
    managing = true;
    rows = [];
    error = verification = null;
    input.clear();
    code.clear();
    action = next;
  });

  void notifications([int start = 0]) => load(() async {
    final page = await account.notifications(startId: start);
    return [
      if (page.data.isEmpty) const Text('暂无通知'),
      for (final item in page.data)
        AideaButtonListItem(item.title, subtitle: item.content),
      if (page.data.length == page.perPage && page.lastId != start)
        AideaButton('下一页', onPressed: () => notifications(page.lastId)),
    ];
  });

  Future<void> verifyAccount() async {
    final bind = action == '绑定手机号';
    final destroy = action == '注销账号';
    final epoch = account.sessionEpoch;
    final target = input.text.trim();
    final id = verification;
    if ((bind && target.isEmpty) ||
        (id != null &&
            (code.text.trim().isEmpty || (!destroy && target.isEmpty)))) {
      setState(() => error = '请填写完整信息');
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      if (id == null) {
        verification = destroy
            ? await account.api.sendDestroyAccountSMSCode()
            : bind
            ? await account.api.sendBindPhoneCode(target)
            : await account.api.sendResetPasswordCodeForSignedUser();
      } else {
        if (destroy) {
          final value = code.text.trim();
          if (await showAideaDialog(
                    context,
                    title: '永久注销此账号？',
                    message: '账号数据将无法恢复。确认注销后会退出登录。',
                    confirm: '永久注销',
                    danger: true,
                  ) !=
                  true ||
              !mounted ||
              epoch != account.sessionEpoch) {
            return;
          }
          await account.api.destroyAccount(verifyCodeId: id, verifyCode: value);
          if (epoch == account.sessionEpoch) await account.logout();
          return;
        }
        if (bind) {
          await account.authenticate(
            account.api.bindPhone(
              username: target,
              verifyCodeId: id,
              verifyCode: code.text.trim(),
            ),
          );
        } else {
          await account.api.resetPasswordByCodeSignedUser(
            password: input.text,
            verifyCodeId: id,
            verifyCode: code.text.trim(),
          );
        }
        if (mounted) {
          manage(null);
          AideaHudOverlay.of(context).show('已更新');
        }
      }
    } catch (_) {
      error = '操作失败，请检查输入和网络';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  List<Widget> rows = [];
  bool loading = false;
  String? error;
  @override
  void dispose() {
    input.dispose();
    code.dispose();
    name.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (account.signedIn) {
      if (widget.tab == 6) usage();
      if (widget.tab == 7) keys();
    }
  }

  Future<void> load(Future<List<Widget>> Function() fetch) async {
    if (loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      rows = await fetch();
    } catch (_) {
      error = '加载失败，请检查网络后重试';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void usage() => load(() async {
    String dateKey(String date) =>
        date.split('-').map((part) => part.padLeft(2, '0')).join('-');
    final quotas = <Widget>[];
    try {
      final counts = await account.api.userFreeStatistics();
      for (final item in counts.where((m) => m.maxCount > 0)) {
        quotas.add(
          AideaCard(
            child: Column(
              spacing: gap,
              children: [
                AideaButtonListItem(
                  item.name,
                  value: '剩余 ${item.leftCount} / ${item.maxCount}',
                ),
                LinearProgressIndicator(
                  value: (item.leftCount / item.maxCount).clamp(0.0, 1.0),
                ),
              ],
            ),
          ),
        );
      }
    } catch (_) {
      // The quota endpoint is optional on older deployments.
    }
    if (!mounted) return [];
    final days = await account.usage()
      ..sort((a, b) => dateKey(a.date).compareTo(dateKey(b.date)));
    if (!mounted) return [];
    if (days.isEmpty) return [...quotas, const Text('暂无使用记录')];
    final recent = days.reversed.take(7).toList().reversed;
    final peak = recent
        .where((d) => !d.pending)
        .fold<int>(1, (max, d) => math.max(max, d.used));
    return [
      ...quotas,
      if (days.length > 1)
        AideaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: gap,
            children: [
              const Text('近 7 天消耗'),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final day in recent)
                    Expanded(
                      child: Column(
                        children: [
                          Text(day.usageLabel, style: context.type.caption),
                          if (!day.pending)
                            Container(
                              width: 22,
                              height: math.max(2.0, day.used * 72 / peak),
                              decoration: BoxDecoration(
                                color: context.colors.accentFill,
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                          Text(
                            day.date.split('-').last,
                            style: context.type.caption,
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      const Text('支出 · 按日查看'),
      AideaGroupedSurface(
        children: [
          for (final d in days.reversed)
            AideaButtonListItem(
              d.date,
              value: d.usageLabel,
              chevron: true,
              onPressed: () => detail(d.date, 0),
            ),
        ],
      ),
    ];
  });
  void detail(String day, int offset) => load(() async {
    final items = await account.details(day, offset: offset, limit: 21);
    return [
      AideaButton('返回统计', onPressed: usage),
      Text(day),
      if (items.isEmpty) const Text('暂无消费明细'),
      for (final d in items.take(20))
        AideaButtonListItem(
          d.type,
          subtitle: d.createdAt,
          value: d.balanceChange,
        ),
      if (offset > 0)
        AideaButton('上一页', onPressed: () => detail(day, offset - 20)),
      if (items.length > 20)
        AideaButton('下一页', onPressed: () => detail(day, offset + 20)),
    ];
  });
  void keys() => load(() async {
    final items = await account.api.userAPIKeys();
    if (items.isEmpty) return [const Text('暂无 API Key')];
    return [
      for (final k in items)
        AideaButtonListItem(
          k.name,
          subtitle:
              '•••• ${k.token.length > 4 ? k.token.substring(k.token.length - 4) : ""} · ${k.createdAt == null ? "创建时间未知" : DateFormat("yyyy-MM-dd").format(k.createdAt!.toLocal())} · 最近使用时间未提供',
          trailing: AideaIconButton(
            LucideIcons.trash2,
            tooltip: '删除',
            onPressed: () => guard(context, () async {
              final epoch = account.sessionEpoch;
              if (await showAideaDialog(
                        context,
                        title: '删除 API Key？',
                        message: k.name,
                        danger: true,
                        confirm: '删除',
                      ) !=
                      true ||
                  !mounted) {
                return;
              }
              if (await modal<bool>(context, _PendingDeletion(k.name)) !=
                      true ||
                  !mounted ||
                  epoch != account.sessionEpoch ||
                  !account.signedIn) {
                return;
              }
              await account.api.deleteAPIKey(id: k.id);
              if (mounted && epoch == account.sessionEpoch) {
                AideaHudOverlay.of(context).show('API Key 已删除');
                keys();
              }
            }),
          ),
        ),
    ];
  });
  Future<void> create() async {
    final title = name.text.trim();
    if (title.isEmpty || loading) return;
    setState(() => loading = true);
    try {
      final token = await account.api.createAPIKey(name: title);
      if (!mounted) return;
      name.clear();
      creating = false;
      await modal<void>(
        context,
        Column(
          mainAxisSize: MainAxisSize.min,
          spacing: gap,
          children: [
            const Text('请保存 API Key，仅显示一次'),
            SelectableText(token),
            AideaButton(
              '复制并关闭',
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: token));
                if (mounted) Navigator.pop(context);
              },
            ),
          ],
        ),
      );
    } finally {
      if (mounted) setState(() => loading = false);
    }
    if (mounted) keys();
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final user = account.user?.user;
    void profile() => showAccount(context, app, widget.byok);
    if (widget.tab == 9) {
      return AideaGroupedSurface(
        children: [
          AideaButtonListItem(
            'AIdea',
            leading: Image.asset(
              'assets/aidea.webp',
              package: 'aidea_design',
              width: 32,
              height: 32,
            ),
            subtitle: 'Personal Agent · V3 · ${account.api.version}',
          ),
          for (final e in {
            '用户协议': 'terms-user',
            '隐私政策': 'privacy-policy',
          }.entries)
            AideaButtonListItem(
              e.key,
              chevron: true,
              onPressed: () => guard(context, () async {
                await MacSecretStore.channel.invokeMethod<bool>(
                  'legal',
                  e.value,
                );
              }),
            ),
          AideaButtonListItem(
            '开源许可',
            chevron: true,
            onPressed: () => showLicensePage(
              context: context,
              applicationName: 'AIdea',
              applicationVersion: account.api.version,
            ),
          ),

          AideaButtonListItem('运行平台', value: Platform.operatingSystem),
        ],
      );
    }
    if (widget.tab == 8) {
      final report =
          'AIdea V3\n${Platform.operatingSystemVersion}\n工作区授权异常 ${app.failedDirectories.value.length}\n自配服务商 ${app.settings.providers.length}\nMCP 服务器 ${app.settings.servers.length}';
      return AideaCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: gap,
          children: [
            AideaButtonListItem(
              '服务状态',
              value: account.error ?? (account.signedIn ? '已登录' : '未登录'),
              chevron: true,
              onPressed: () => setState(() => expanded = !expanded),
            ),
            if (expanded) ...[
              if (account.signedIn) ...[
                AideaButton('重新检查', loading: probing, onPressed: recheck),
                for (final item in latency.entries)
                  AideaButtonListItem(item.key, value: item.value),
              ],
              AideaButtonListItem(
                '账户服务',
                subtitle: account.signedIn ? (account.error ?? '已登录') : '未登录',
                trailing: account.signedIn
                    ? AideaButton('刷新', onPressed: account.refresh)
                    : null,
              ),
              AideaButtonListItem(
                '本地模型目录',
                value: '${app.settings.catalog.length} 个',
                trailing: account.signedIn
                    ? AideaButton(
                        '更新目录',
                        onPressed: () => guard(context, () async {
                          await app.models.refreshCatalog();
                        }),
                      )
                    : null,
              ),
              for (final server in app.settings.servers)
                AideaButtonListItem(
                  server.id,
                  value: !server.enabled
                      ? '已停用'
                      : app.settings.loginRequired(server.id)
                      ? '需要登录'
                      : '已启用 · 在 MCP 页探测',
                ),
              AideaButtonListItem(
                '工作区权限',
                value: '${app.failedDirectories.value.length} 项异常',
              ),
            ],
            AideaButtonListItem(
              '清除缓存',
              subtitle:
                  '图片与预览 · ${(PaintingBinding.instance.imageCache.currentSizeBytes / 1048576).toStringAsFixed(1)} MB',
              trailing: AideaButton(
                '清除',
                onPressed: () async {
                  if (await showAideaDialog(
                            context,
                            title: '清除缓存？',
                            message: '清除图片和预览内存缓存。保留对话、原始附件和工作区文件。',
                            confirm: '确认清除',
                          ) !=
                          true ||
                      !context.mounted) {
                    return;
                  }
                  PaintingBinding.instance.imageCache.clear();
                  setState(() {});
                  AideaHudOverlay.of(context).show('已清除图片缓存');
                },
              ),
            ),
            AideaButtonListItem(
              '检查更新',
              subtitle:
                  '当前 ${account.api.version} · ${updateError ?? (release == null ? "GitHub Releases" : "最新发布 $release")}',
              trailing: AideaButton(
                release == null ? '检查' : '查看发布页',
                loading: checking,
                onPressed: release == null
                    ? checkRelease
                    : () => guard(context, () async {
                        if (await MacSecretStore.channel.invokeMethod<bool>(
                              'releases',
                            ) !=
                            true) {
                          throw StateError('无法打开发布页');
                        }
                      }),
              ),
            ),
            Text('故障诊断', style: context.type.heading),
            AideaButtonListItem(
              '错误日志',
              subtitle: '本次运行 · 账户、会话与服务检查',
              chevron: true,
              onPressed: () {
                final logs = [
                  ...account.errors,
                  if (updateError != null) '检查更新失败',
                  if (app.failedDirectories.value.isNotEmpty)
                    '工作区授权异常 ${app.failedDirectories.value.length} 项',
                  for (final item in latency.entries)
                    if (item.value == '检查失败') '${item.key}检查失败',
                  for (final server in app.settings.servers)
                    if (app.settings.loginRequired(server.id)) 'MCP 服务器需要重新授权',
                  for (final info in app.agent.sessions)
                    if (app.agent.loaded(info.id)?.error != null)
                      '会话请求失败，请查看对应会话',
                ];
                modal<void>(
                  context,
                  SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      spacing: gap,
                      children: [
                        const Text('错误日志'),
                        if (logs.isEmpty) const Text('暂无错误'),
                        for (final line in logs) Text(line),
                        AideaButton(
                          '返回',
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            AideaButtonListItem(
              '重置系统设置',
              subtitle: '恢复通用偏好与面板布局',
              danger: true,
              onPressed: () => guard(context, () async {
                if (await showAideaDialog(
                          context,
                          title: '恢复默认设置？',
                          message: '清除图片缓存并重置通用偏好和面板。保留对话、工作区、服务商、授权与凭据。',
                          confirm: '重置',
                          danger: true,
                        ) !=
                        true ||
                    !context.mounted) {
                  return;
                }
                await app.settings.resetPreferences();
                PaintingBinding.instance.imageCache.clear();
                if (context.mounted) {
                  AideaHudOverlay.of(context).show('已恢复默认设置');
                }
              }),
            ),
            SelectableText(report),
            AideaButton(
              '复制诊断信息',
              onPressed: () => Clipboard.setData(ClipboardData(text: report)),
            ),
            if (account.signedIn)
              AideaButton(
                '上传诊断信息',
                onPressed: () => guard(context, () async {
                  if (await showAideaDialog(
                            context,
                            title: '上传以下诊断信息？',
                            message: report,
                          ) !=
                          true ||
                      !mounted) {
                    return;
                  }
                  await account.api.diagnosisUpload(data: report);
                  if (context.mounted) AideaHudOverlay.of(context).show('已上传');
                }),
              ),
          ],
        ),
      );
    }
    if (!account.signedIn) return AideaButton('登录 AIdea', onPressed: profile);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: gap,
      children: [
        if (widget.tab == 5 && managing) ...[
          AideaButton(
            '返回账户',
            onPressed: loading
                ? null
                : () => setState(() {
                    managing = false;
                    rows = [];
                    input.clear();
                    code.clear();
                  }),
          ),
          AideaSection(
            title: '安全',
            child: AideaGroupedSurface(
              children: [
                for (final label in [
                  '修改昵称',
                  '修改密码',
                  if (user?.needBindPhone == true) '绑定手机号',
                  '注销账号',
                ])
                  AideaButtonListItem(
                    label,
                    danger: label == '注销账号',
                    chevron: true,
                    onPressed: loading ? null : () => manage(label),
                  ),
                AideaButtonListItem(
                  '系统通知',
                  chevron: true,
                  onPressed: loading
                      ? null
                      : () {
                          manage(null);
                          notifications();
                        },
                ),
              ],
            ),
          ),
          if (action == '修改昵称') ...[
            AideaTextField(
              controller: input,
              label: '昵称',
              placeholder: user?.name,
              enabled: !loading,
            ),
            AideaButton(
              '保存昵称',
              loading: loading,
              onPressed: loading ? null : rename,
            ),
          ] else if (action != null) ...[
            if (action == '注销账号')
              const Text('注销不可恢复，请先验证当前账号。')
            else if (action == '绑定手机号' || verification != null)
              AideaTextField(
                controller: input,
                label: action == '绑定手机号' ? '手机号' : '新密码',
                obscureText: action != '绑定手机号',
                enabled:
                    !loading && (verification == null || action != '绑定手机号'),
              ),
            if (verification != null)
              AideaTextField(controller: code, label: '验证码', enabled: !loading),
            if (action == '注销账号' && verification != null)
              AideaButton(
                '重新获取验证码',
                onPressed: loading
                    ? null
                    : () {
                        manage('注销账号');
                        verifyAccount();
                      },
              ),
            AideaButton(
              verification == null ? '发送验证码' : '确认',
              onPressed: loading ? null : verifyAccount,
            ),
          ],
        ],
        if (widget.tab == 5 && !managing)
          AideaGroupedSurface(
            children: [
              AideaButtonListItem(
                user?.displayName() ?? 'AIdea',
                subtitle: user == null ? '已登录' : '已登录 · ID ${user.id}',
                chevron: true,
                onPressed: () => manage(null),
              ),
              AideaButtonListItem(
                '手机号',
                value: user?.needBindPhone == false ? '已绑定' : '未绑定',
                onPressed: () =>
                    manage(user?.needBindPhone == true ? '绑定手机号' : null),
              ),
              AideaButtonListItem(
                '微信',
                value: user?.unionId?.isNotEmpty == true ? '已绑定' : '未绑定',
              ),
              AideaButtonListItem(
                '邮箱',
                value: user?.email?.isNotEmpty == true ? '已绑定' : '未绑定',
              ),
              AideaButtonListItem(
                '使用明细',
                chevron: true,
                onPressed: widget.onUsage,
              ),
              AideaButtonListItem(
                '系统通知与账户管理',
                chevron: true,
                onPressed: () {
                  manage(null);
                  notifications();
                },
              ),
              AideaButtonListItem(
                '退出登录',
                danger: true,
                onPressed: () => guard(context, () async {
                  final epoch = account.sessionEpoch;
                  if (await _confirmLogout(context) &&
                      context.mounted &&
                      epoch == account.sessionEpoch) {
                    await account.logout();
                  }
                }),
              ),
            ],
          ),
        if (widget.tab == 6) ...[
          AideaBalanceCard(
            balance: account.quota?.total,
            name: user?.displayName() ?? 'AIdea',
            onBuy: () => showAccount(context, app, widget.byok, purchase: true),
            onHistory: usage,
          ),
          if (account.user?.quota case final daily?)
            AideaButtonListItem(
              '每日免费额度',
              value: '${daily.rest} / ${daily.quota}',
            ),
          if (account.quota?.details.isNotEmpty == true)
            AideaSection(
              title: '收入 · 已获额度',
              child: AideaGroupedSurface(
                children: [
                  for (final entry in account.quota!.details)
                    AideaButtonListItem(
                      entry.note ?? '智慧果',
                      subtitle: DateFormat(
                        'yyyy-MM-dd',
                      ).format(entry.createdAt),
                      value: '+${entry.quota}',
                    ),
                ],
              ),
            ),
          if (user?.inviteCode case final String code when code.isNotEmpty)
            AideaButtonListItem(
              '邀请码',
              subtitle: '服务未提供邀请人数',
              value: code,
              trailing: AideaIconButton(
                LucideIcons.copy,
                tooltip: '复制邀请码',
                onPressed: () => Clipboard.setData(ClipboardData(text: code)),
              ),
            ),
          if (account.user?.control.inviteMessage case final String msg
              when msg.isNotEmpty)
            Text(msg),
          AideaButtonListItem(
            '使用统计',
            trailing: AideaIconButton(
              LucideIcons.refreshCw,
              tooltip: '刷新',
              onPressed: usage,
            ),
          ),
        ],
        if (widget.tab == 7) ...[
          const Text('用于从其他应用调用 AIdea 服务。密钥仅在创建时完整显示，请妥善保存。'),
          if (creating)
            AideaTextField(controller: name, placeholder: 'API Key 名称'),
          Row(
            children: [
              AideaButton(
                creating ? '创建 API Key' : '新建 API Key',
                onPressed: loading
                    ? null
                    : () => creating
                          ? guard(context, create)
                          : setState(() => creating = true),
              ),
              const Spacer(),
              AideaButton('刷新', onPressed: keys),
            ],
          ),
        ],
        if (loading) const Center(child: AideaProgressRing()),
        if (error != null) Text(error!),
        ...rows,
      ],
    );
  }
}
