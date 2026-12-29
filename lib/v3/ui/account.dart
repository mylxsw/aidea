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
    // The touch login page paints under the system bars and insets itself.
    useSafeArea: !context.aidea.touch,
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
  bool committing = false;
  bool dismissed = false;
  bool manualLogin = false;

  void restoreLogin() => run(() async {
    await widget.app.retryKeychainAccess(
      AccountController.sessionKey,
      beginRestore: beginCommit,
    );
    if (mounted &&
        committing &&
        !dismissed &&
        account.signedIn &&
        widget.reauth) {
      Navigator.pop(context);
    }
  });

  bool beginCommit() {
    // A popped route can stay mounted until its exit animation completes.
    if (!mounted || dismissed || ModalRoute.of(context)?.isCurrent != true) {
      return false;
    }
    setState(() => committing = true);
    return true;
  }

  void dismiss({bool byok = false}) {
    if (committing || dismissed) return;
    dismissed = true;
    Navigator.pop(context);
    if (byok) widget.byok();
  }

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
    } on KeychainUnavailable catch (failure) {
      error = failure.message;
    } catch (_) {
      error = '操作失败，请检查输入或网络后重试';
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          committing = false;
        });
      }
    }
  }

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
        beginCommit: beginCommit,
      );
    } else if (value.code.isNotEmpty) {
      await account.verify(
        name,
        codeId!,
        value.code,
        inviteCode: value.invite,
        beginCommit: beginCommit,
      );
    } else {
      await account.login(name, value.password, beginCommit: beginCommit);
    }
    if (!mounted || !committing) return;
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
  Widget build(BuildContext context) => PopScope(
    canPop: !committing,
    onPopInvokedWithResult: (popped, _) {
      if (popped) dismissed = true;
    },
    child: accountContent(),
  );

  /// Later steps have their own back button; closing belongs to the first one.
  /// Back is locked while a request is pending, so closing returns as the way out.
  bool get firstStep => mode == AideaAuthMode.account;
  bool get showClose => context.aidea.touch || firstStep || busy;

  /// Keep the auth group centred, with BYOK directly below the card.
  /// Short viewports and the keyboard scroll the whole group together.
  Widget loginBody(Widget card) {
    final byok = widget.reauth
        ? null
        : AideaAuthAlternative(
            '使用自配模型',
            onPressed: committing ? null : () => dismiss(byok: true),
          );
    if (!context.aidea.touch || MediaQuery.sizeOf(context).width >= 640) {
      return Center(
        child: SingleChildScrollView(
          padding: inset,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: gap,
            children: [card, ?byok],
          ),
        ),
      );
    }
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      child: card,
    );
  }

  Widget accountContent() => ListenableBuilder(
    listenable: Listenable.merge([account, ?widget.app.keychain]),
    builder: (context, _) {
      if (!account.signedIn || widget.reauth) {
        final phone =
            context.aidea.touch && MediaQuery.sizeOf(context).width < 640;
        final notice = manualLogin
            ? null
            : _KeychainNotices(widget.app).account(onAccess: restoreLogin);
        final card = notice != null
            ? SizedBox(
                width: 388,
                child: AideaCard(
                  padding: const EdgeInsets.fromLTRB(18, 46, 18, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    spacing: gap,
                    children: [
                      Text('登录 AIdea', style: context.type.heading),
                      AideaGroupedSurface(children: [notice]),
                      if (error != null)
                        Text(error!, style: context.type.caption),
                      AideaButton(
                        '使用其他方式登录',
                        onPressed: busy
                            ? null
                            : () => setState(() {
                                manualLogin = true;
                                error = null;
                              }),
                      ),
                    ],
                  ),
                ),
              )
            : AideaAuthCard(
                phoneMinHeight: phone
                    ? MediaQuery.sizeOf(context).height -
                          MediaQuery.viewInsetsOf(context).bottom
                    : 0,
                alternative: phone && !widget.reauth
                    ? AideaAuthAlternative(
                        '使用自配模型',
                        onPressed: committing
                            ? null
                            : () => dismiss(byok: true),
                      )
                    : null,
                mode: mode,
                newAccount: newAccount,
                busy: busy,
                // These providers have no production authorization integration yet.
                socialUnavailable: true,
                error: error ?? account.error,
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
        if (widget.reauth && !context.aidea.touch) {
          return Dialog(
            backgroundColor: Colors.transparent,
            elevation: 0,
            insetPadding: inset,
            child: SingleChildScrollView(
              child: Stack(
                children: [
                  card,
                  if (showClose)
                    Positioned(
                      top: gap,
                      left: gap,
                      child: AideaIconButton.close(
                        onPressed: committing ? null : dismiss,
                      ),
                    ),
                ],
              ),
            ),
          );
        }
        return Material(
          color: context.colors.bgSecondary,
          child: AideaAuthBackground(
            child: Padding(
              padding: MediaQuery.viewInsetsOf(context),
              child: SafeArea(
                top: !phone,
                bottom: !phone,
                child: Stack(
                  children: [
                    Positioned.fill(child: loginBody(card)),
                    if (showClose)
                      Positioned(
                        top: phone
                            ? math.max(
                                56.0,
                                MediaQuery.viewPaddingOf(context).top,
                              )
                            : gap,
                        left: phone
                            ? 14
                            : !context.aidea.touch &&
                                  Theme.of(context).platform ==
                                      TargetPlatform.macOS
                            ? AideaSpacing.macWindowControls
                            : gap,
                        child: AideaIconButton.close(
                          onPressed: committing ? null : dismiss,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      }
      final panel = Dialog(
        insetPadding: context.aidea.touch ? inset : null,
        backgroundColor: Colors.transparent,
        elevation: 0,
        child: SizedBox(
          width: 480,
          child: AideaOverlaySurface(
            tier: AideaGlassTier.thick,
            radius: context.aidea.radii.sheetBorder(
              MediaQuery.sizeOf(context).width,
            ),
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
                            onPressed: committing ? null : dismiss,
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
      return context.aidea.touch ? SafeArea(child: panel) : panel;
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

enum _SystemPage { home, status, diagnostics }

class _AccountSettingsState extends State<_AccountSettings> {
  late final account = widget.app.account;
  final name = TextEditingController();
  final input = TextEditingController(), code = TextEditingController();
  bool creating = false, managing = false;
  _SystemPage systemPage = _SystemPage.home;
  DateTime? checkedAt;
  bool checking = false;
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
        if (epoch == account.sessionEpoch) {
          latency = Map.fromEntries(results);
          checkedAt = DateTime.now();
        }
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
      if (mounted) backToAccount();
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
    managing = next != '修改昵称';
    rows = [];
    error = verification = null;
    input.clear();
    code.clear();
    action = next;
    if (next == '修改昵称') input.text = account.user?.user.name ?? '';
  });

  void backToAccount() => setState(() {
    managing = false;
    action = verification = error = null;
    rows = [];
    input.clear();
    code.clear();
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
            beginCommit: () =>
                mounted && ModalRoute.of(context)?.isCurrent == true,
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

  Widget? usageChart;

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
    usageChart = null;
    if (days.isEmpty) return [...quotas, const Text('暂无使用记录')];
    if (days.length > 1) {
      final recent = days.reversed.take(7).toList().reversed;
      final peak = recent
          .where((d) => !d.pending)
          .fold<int>(1, (max, d) => math.max(max, d.used));
      usageChart = AideaCard(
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
      );
    }
    return [
      ...quotas,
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
    usageChart = null;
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
    if (!mounted) return [];
    if (items.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            spacing: gap,
            children: [
              Icon(LucideIcons.keyRound, color: context.colors.labelSecondary),
              const Text('还没有 API Key'),
            ],
          ),
        ),
      ];
    }
    String created(DateTime? value) => value == null
        ? '创建时间未知'
        : '创建于 ${DateFormat('yyyy-MM-dd').format(value.toLocal())}';
    return [
      for (final k in items)
        AideaButtonListItem(
          k.name,
          leading: const AideaSettingIcon(
            LucideIcons.keyRound,
            color: Color(0xffc9962b),
          ),
          subtitle:
              '•••• ${k.token.length > 4 ? k.token.substring(k.token.length - 4) : ""} · ${created(k.createdAt)} · 最近使用时间未提供',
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

  Widget systemHome() => AideaGroupedSurface(
    children: [
      AideaButtonListItem(
        '服务状态',
        value: account.error ?? (account.signedIn ? '已登录' : '未登录'),
        chevron: true,
        onPressed: () => setState(() => systemPage = _SystemPage.status),
      ),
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
                !mounted) {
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
            '当前 ${account.api.version} · ${updateError ?? (release == null ? "从官方发布页检查" : "最新发布 $release")}',
        trailing: AideaButton(
          release == null ? '检查更新' : '查看发布页',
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

      AideaButtonListItem(
        '故障诊断',
        subtitle: '错误日志、上报、重置',
        chevron: true,
        onPressed: () => setState(() => systemPage = _SystemPage.diagnostics),
      ),
    ],
  );

  Widget _keyActions(List<Widget> children) => context.aidea.touch
      ? Wrap(spacing: gap, runSpacing: gap, children: children)
      : Row(spacing: gap, children: children);

  Widget systemHeader(String title) => Row(
    spacing: gap,
    children: [
      AideaButton(
        '返回',
        leading: const Icon(LucideIcons.chevronLeft),
        role: AideaButtonRole.text,
        onPressed: () => setState(() => systemPage = _SystemPage.home),
      ),
      Text(title, style: context.type.heading),
    ],
  );

  Widget serviceStatus() {
    final app = widget.app;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: gap,
      children: [
        systemHeader('服务状态'),
        AideaGroupedSurface(
          children: [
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
            for (final item in latency.entries)
              AideaButtonListItem(item.key, value: item.value),
          ],
        ),
        if (account.signedIn)
          Row(
            children: [
              Expanded(
                child: Text(
                  checkedAt == null
                      ? '尚未检查'
                      : '上次检查：${DateFormat('HH:mm:ss').format(checkedAt!)}',
                  style: context.type.caption,
                ),
              ),
              AideaButton('重新检查', loading: probing, onPressed: recheck),
            ],
          ),
      ],
    );
  }

  Widget diagnostics() {
    final app = widget.app;
    final report =
        'AIdea V3\n${Platform.operatingSystemVersion}\n工作区授权异常 ${app.failedDirectories.value.length}\n自配服务商 ${app.settings.providers.length}\nMCP 服务器 ${app.settings.servers.length}';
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
        if (app.agent.loaded(info.id)?.error != null) '会话请求失败，请查看对应会话',
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: gap,
      children: [
        systemHeader('故障诊断'),
        AideaSection(
          title: '最近错误日志',
          child: AideaCard(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 180),
              child: SingleChildScrollView(
                child: SelectableText(logs.isEmpty ? '暂无错误' : logs.join('\n')),
              ),
            ),
          ),
        ),
        AideaCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: gap,
            children: [
              SelectableText(report),
              Wrap(
                spacing: gap,
                runSpacing: gap,
                children: [
                  AideaButton(
                    '复制诊断信息',
                    onPressed: () =>
                        Clipboard.setData(ClipboardData(text: report)),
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
                        if (mounted) {
                          AideaHudOverlay.of(context).show('已上传');
                        }
                      }),
                    ),
                ],
              ),
            ],
          ),
        ),
        AideaSection(
          title: '重置',
          child: AideaGroupedSurface(
            children: [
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
                      !mounted) {
                    return;
                  }
                  await app.settings.resetPreferences();
                  PaintingBinding.instance.imageCache.clear();
                  if (mounted) {
                    AideaHudOverlay.of(context).show('已恢复默认设置');
                  }
                }),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final user = account.user?.user;
    void profile() => showAccount(context, app, widget.byok);
    if (widget.tab == 9) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: gap,
        children: [
          Padding(
            // The prototype's about header: 84 pt bulb, 20 pt title, 12 pt count.
            padding: const EdgeInsets.only(top: 18, bottom: 14),
            child: Column(
              children: [
                const AideaAppIcon(size: 84),
                const SizedBox(height: 6),
                Text(
                  'AIdea',
                  style: context.type.body.copyWith(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  '版本 ${account.api.version}',
                  style: context.type.caption.copyWith(
                    fontSize: 12,
                    color: context.colors.labelTertiary,
                    fontFeatures: AideaTypography.tabularFigures,
                  ),
                ),
              ],
            ),
          ),
          AideaGroupedSurface(
            children: [
              for (final e in {
                '用户协议': 'terms-user',
                '隐私政策': 'privacy-policy',
              }.entries)
                AideaButtonListItem(
                  e.key,
                  chevron: true,
                  onPressed: () => guard(context, () async {
                    if (await MacSecretStore.channel.invokeMethod<bool>(
                          'legal',
                          e.value,
                        ) !=
                        true) {
                      throw StateError('无法打开${e.key}');
                    }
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
            ],
          ),
          Text(
            'V3 Personal Agent 预览版',
            style: context.type.caption.copyWith(
              color: context.colors.labelSecondary,
            ),
            textAlign: TextAlign.center,
          ),
        ],
      );
    }
    if (widget.tab == 8) {
      return switch (systemPage) {
        _SystemPage.home => systemHome(),
        _SystemPage.status => serviceStatus(),
        _SystemPage.diagnostics => diagnostics(),
      };
    }
    if (!account.signedIn) {
      final (description, title, icon) = switch (widget.tab) {
        6 => (
          '托管模型按用量扣除智慧果，自配模型不消耗。登录后可查看余额、使用明细与邀请码。',
          '登录后查看智慧果',
          LucideIcons.gift,
        ),
        7 => (
          '供脚本和快捷指令调用你的 AIdea 账户。模型厂商的密钥请在「模型与服务商」中配置。',
          '登录后管理 API Key',
          LucideIcons.keyRound,
        ),
        _ => (
          '登录 AIdea 后可管理账户资料、绑定方式与安全设置；也可以继续使用自配模型。',
          '还未登录 AIdea',
          LucideIcons.userRound,
        ),
      };
      final notice = widget.tab == 5 ? _KeychainNotices(app).account() : null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: gap,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Text(
              description,
              style: context.type.caption.copyWith(
                color: context.colors.labelTertiary,
                height: 1.6,
              ),
            ),
          ),
          AideaCard(
            elevated: false,
            padding: const EdgeInsets.all(28),
            child: Column(
              spacing: gap,
              children: [
                Icon(icon, size: 32, color: context.colors.labelTertiary),
                Text(
                  title,
                  style: context.type.heading,
                  textAlign: TextAlign.center,
                ),
                Text(
                  widget.tab == 7 ? '暂无可查看的 API Key' : '账户数据仅在登录后显示',
                  style: context.type.caption,
                  textAlign: TextAlign.center,
                ),
                if (notice != null) AideaGroupedSurface(children: [notice]),
                AideaButton(
                  '登录 AIdea',
                  role: notice == null
                      ? AideaButtonRole.primary
                      : AideaButtonRole.secondary,
                  onPressed: profile,
                ),
              ],
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: gap,
      children: [
        if (widget.tab == 5 && managing) ...[
          AideaButton('返回账户', onPressed: loading ? null : backToAccount),
          if (action != null)
            Text(action!, style: context.type.heading)
          else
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
          if (action != null) ...[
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
        if (widget.tab == 5 && !managing) ...[
          AideaCard(
            child: Row(
              spacing: gap,
              children: [
                if (!context.aidea.touch || action != '修改昵称')
                  SizedBox.square(
                    dimension: 44,
                    child: AideaAccountAvatar(
                      name: user?.displayName(),
                      image: user?.avatar?.startsWith('https://') == true
                          ? NetworkImage(user!.avatar!)
                          : null,
                    ),
                  ),
                if (action == '修改昵称') ...[
                  Expanded(
                    child: AideaTextField(
                      controller: input,
                      placeholder: '昵称',
                      enabled: !loading,
                    ),
                  ),
                  AideaButton(
                    '保存昵称',
                    role: AideaButtonRole.primary,
                    loading: loading,
                    onPressed: loading ? null : rename,
                  ),
                  AideaButton('取消', onPressed: loading ? null : backToAccount),
                ] else ...[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          user?.displayName() ?? 'AIdea',
                          style: context.type.heading,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (user != null)
                          Text('账号 ID ${user.id}', style: context.type.caption),
                      ],
                    ),
                  ),
                  AideaButton(
                    '修改昵称',
                    size: AideaSize.small,
                    onPressed: loading ? null : () => manage('修改昵称'),
                  ),
                ],
              ],
            ),
          ),
          if (error != null)
            Text(error!, style: TextStyle(color: context.colors.critical)),
          AideaSection(
            title: '登录与绑定',
            child: AideaGroupedSurface(
              children: [
                AideaButtonListItem(
                  '手机号',
                  leading: AideaSettingIcon(
                    LucideIcons.phone,
                    color: context.colors.positive,
                  ),
                  subtitle: user == null
                      ? '未获取'
                      : user.needBindPhone
                      ? '未绑定'
                      : user.phone,
                  trailing: user?.needBindPhone == true
                      ? AideaButton(
                          '绑定手机号',
                          size: AideaSize.small,
                          onPressed: loading ? null : () => manage('绑定手机号'),
                        )
                      : null,
                ),
                AideaButtonListItem(
                  '微信',
                  leading: AideaSettingIcon(
                    LucideIcons.messageCircle,
                    color: context.colors.positive,
                  ),
                  subtitle: user == null
                      ? '未获取'
                      : user.unionId?.isNotEmpty == true
                      ? '已绑定'
                      : '未绑定',
                ),
                AideaButtonListItem(
                  '邮箱',
                  leading: AideaSettingIcon(
                    LucideIcons.mail,
                    color: context.colors.blue,
                  ),
                  subtitle: user == null
                      ? '未获取'
                      : user.email?.isNotEmpty == true
                      ? user.email
                      : '未绑定',
                ),
              ],
            ),
          ),
          AideaSection(
            title: '安全',
            child: AideaGroupedSurface(
              children: [
                AideaButtonListItem(
                  '修改密码',
                  subtitle: '通过验证码重设',
                  chevron: true,
                  onPressed: loading ? null : () => manage('修改密码'),
                ),
              ],
            ),
          ),
          AideaGroupedSurface(
            children: [
              AideaButtonListItem(
                '使用明细',
                chevron: true,
                onPressed: widget.onUsage,
              ),
              AideaButtonListItem(
                '系统通知与账户管理',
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
          AideaGroupedSurface(
            children: [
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
          AideaGroupedSurface(
            children: [
              AideaButtonListItem(
                '注销账号',
                subtitle: '删除账户与全部数据，不可恢复',
                danger: true,
                chevron: true,
                onPressed: loading ? null : () => manage('注销账号'),
              ),
            ],
          ),
        ],
        if (widget.tab == 6) ...[
          AideaBalanceCard(
            balance: account.quota?.total,
            name: user?.displayName() ?? 'AIdea',
            onBuy: () => showAccount(context, app, widget.byok, purchase: true),
            onHistory: usage,
          ),
          ?usageChart,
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
          const Text('供脚本和快捷指令调用你的 AIdea 账户。模型厂商的密钥请在「模型与服务商」中配置。'),
          if (rows.isNotEmpty) AideaGroupedSurface(children: rows),
          if (creating)
            AideaTextField(controller: name, placeholder: 'API Key 名称'),
          _keyActions([
            AideaButton(
              creating ? '创建 API Key' : '新建 API Key',
              role: AideaButtonRole.primary,
              leading: creating ? null : const Icon(LucideIcons.plus),
              onPressed: loading
                  ? null
                  : () => creating
                        ? guard(context, create)
                        : setState(() => creating = true),
            ),
            if (creating)
              AideaButton(
                '取消',
                onPressed: loading
                    ? null
                    : () => setState(() {
                        creating = false;
                        name.clear();
                      }),
              ),
            if (!context.aidea.touch) const Spacer(),
            AideaButton('刷新', onPressed: loading ? null : keys),
          ]),
        ],
        if (loading) const Center(child: AideaProgressRing()),
        if (error != null && (widget.tab != 5 || managing)) Text(error!),
        if (widget.tab != 7) ...rows,
        if (widget.tab == 6) ...[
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
        ],
      ],
    );
  }
}
