import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'
    show
        MethodChannel,
        MissingPluginException,
        PlatformException,
        SystemUiOverlayStyle;
import 'package:aidea_design/aidea_design.dart';

import '../ui/desktop.dart';
import '../ui/schedule_service.dart';
import 'services.dart';

Future<V3AppServices>? services;
AppLifecycleListener? _lifecycle;

void bootstrap() {
  if (!Platform.isMacOS && !Platform.isAndroid && !Platform.isIOS) return;
  services = Future<V3AppServices>.microtask(V3AppServices.bootstrap);
  services!.then<void>(
    (_) {},
    onError: (Object error, StackTrace stack) {
      if (kDebugMode) debugPrint('AIdea bootstrap failed: $error\n$stack');
    },
  );
  _lifecycle ??= AppLifecycleListener(
    onResume: () async {
      try {
        final app = await services;
        if (Platform.isMacOS) {
          app?.localSchedules?.wake();
        } else {
          app?.settings.refresh();
        }
      } catch (_) {
        debugPrint('AIdea settings unavailable on resume');
      }
    },
    onExitRequested: () async {
      try {
        await (await services)?.dispose();
      } catch (_) {
        debugPrint('AIdea service shutdown failed');
      } finally {
        _lifecycle?.dispose();
      }
      return AppExitResponse.exit;
    },
  );
}

/// Defers the first engine frame before runApp can start drawing on iOS.
Widget createLaunchApp() =>
    defaultTargetPlatform == TargetPlatform.iOS &&
        !WidgetsBinding.instance.firstFrameRasterized
    ? AideaApp._withHandoff(_IosLaunchHandoff())
    : const AideaApp();

class _IosLaunchHandoff {
  _IosLaunchHandoff() {
    _binding.deferFirstFrame();
    _deadline = Timer(const Duration(seconds: 1), release);
  }

  final _binding = WidgetsBinding.instance;
  Timer? _deadline;
  bool _releaseScheduled = false;

  Future<void> waitForNativeSplash() async {
    await _binding.waitUntilFirstFrameRasterized;
    // The engine can rasterize Flutter while the iOS launch view still fades.
    // Give the recovery screen a bounded fallback if the host cannot signal.
    try {
      final visible = await const MethodChannel('cc.aicode.aidea/v3')
          .invokeMethod<bool>('waitForLaunchHandoff')
          .timeout(const Duration(seconds: 1));
      if (visible == true) return;
    } on TimeoutException {
      return;
    } on MissingPluginException {
      // Older or headless hosts have no launch handoff callback.
    } on PlatformException {
      // The launch view may already have been detached.
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }

  void releaseAfterBuild() {
    if (_deadline == null || _releaseScheduled) return;
    _releaseScheduled = true;
    _binding.addPostFrameCallback((_) => release());
  }

  void release() {
    final deadline = _deadline;
    if (deadline == null) return;
    _deadline = null;
    deadline.cancel();
    _binding.allowFirstFrame();
  }
}

class AideaApp extends StatefulWidget {
  const AideaApp({super.key, this.schedules}) : _handoff = null;
  const AideaApp._withHandoff(this._handoff) : schedules = null;

  final _IosLaunchHandoff? _handoff;
  final SchedulePageService? schedules;
  @override
  State<AideaApp> createState() => _AppState();
}

class _AppState extends State<AideaApp> {
  bool _launchHandoffComplete = false;
  Future<void>? _launchHandoffWait;

  Future<void> _waitForLaunchHandoff(_IosLaunchHandoff handoff) async {
    await handoff.waitForNativeSplash();
    if (mounted) setState(() => _launchHandoffComplete = true);
  }

  @override
  void dispose() {
    widget._handoff?.releaseAfterBuild();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _buildAttempt(services);

  Widget _buildAttempt(
    Future<V3AppServices>? attempt,
  ) => FutureBuilder<V3AppServices>(
    future: attempt,
    builder: (context, snapshot) {
      final app = snapshot.data;
      if (app == null) {
        ThemeData launchTheme(Brightness brightness) => AideaThemeData(
          brightness: brightness,
          density: AideaDensity.auto,
        ).toMaterialTheme();
        final handoff = widget._handoff;
        final waitingForSplash =
            snapshot.hasError && handoff != null && !_launchHandoffComplete;
        if (waitingForSplash) {
          unawaited(_launchHandoffWait ??= _waitForLaunchHandoff(handoff));
        }
        if (defaultTargetPlatform == TargetPlatform.iOS &&
            attempt != null &&
            (!snapshot.hasError || waitingForSplash)) {
          return MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: launchTheme(Brightness.light),
            darkTheme: launchTheme(Brightness.dark),
            themeAnimationDuration: Duration.zero,
            home: Builder(
              builder: (context) => Material(
                color: Theme.of(context).scaffoldBackgroundColor,
                animationDuration: Duration.zero,
                child: Center(child: _IosLoading(handoff: widget._handoff)),
              ),
            ),
          );
        }
        widget._handoff?.releaseAfterBuild();
        // FutureBuilder retains the previous error while a new future waits.
        final failed =
            snapshot.hasError &&
            snapshot.connectionState == ConnectionState.done;
        final retrying = snapshot.hasError && !failed;
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: snapshot.hasError ? launchTheme(Brightness.light) : null,
          darkTheme: snapshot.hasError ? launchTheme(Brightness.dark) : null,
          home: Scaffold(
            body: failed || retrying
                ? _LaunchRecovery(
                    onRetry: failed
                        ? () {
                            // Stale pointer, keyboard and semantics actions
                            // must not start another request before repaint.
                            if (!mounted || !identical(services, attempt)) {
                              return;
                            }
                            setState(bootstrap);
                          }
                        : null,
                  )
                : Center(
                    child: attempt == null
                        ? const Text('请使用 AIdea macOS 客户端')
                        : const AideaProgressRing(),
                  ),
          ),
        );
      }
      widget._handoff?.releaseAfterBuild();
      return ListenableBuilder(
        listenable: app.settings,
        builder: (context, _) {
          ThemeData theme(Brightness brightness) => AideaThemeData(
            brightness: brightness,
            density: app.capabilities.mobile
                ? AideaDensity.touch
                : AideaDensity.pointer,
            reducedTransparency: app.settings.reducedTransparency,
          ).toMaterialTheme();
          return MaterialApp(
            title: 'AIdea',
            debugShowCheckedModeBanner: false,
            theme: theme(Brightness.light),
            darkTheme: theme(Brightness.dark),
            themeMode: ThemeMode.values.byName(app.settings.appearance.name),
            // No AppBar sets this, so follow the app theme rather than the system.
            builder: (context, child) {
              final media = MediaQuery.of(context);
              final insets = media.viewInsets;
              // iOS keyboard dismissal can report a small negative inset.
              // Both Material dialogs and our overlays use these as padding.
              final content = insets.isNonNegative
                  ? child!
                  : MediaQuery(
                      data: media.copyWith(
                        viewInsets: EdgeInsets.fromLTRB(
                          insets.left.clamp(0, double.infinity),
                          insets.top.clamp(0, double.infinity),
                          insets.right.clamp(0, double.infinity),
                          insets.bottom.clamp(0, double.infinity),
                        ),
                      ),
                      child: child!,
                    );
              return AnnotatedRegion<SystemUiOverlayStyle>(
                value: Theme.of(context).brightness == Brightness.dark
                    ? SystemUiOverlayStyle.light
                    : SystemUiOverlayStyle.dark,
                child: content,
              );
            },
            home: Desktop(app, schedules: widget.schedules),
          );
        },
      );
    },
  );
}

class _LaunchRecovery extends StatelessWidget {
  const _LaunchRecovery({required this.onRetry});

  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.all(AideaSpacing.s5),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            spacing: AideaSpacing.s3,
            children: [
              if (onRetry == null) const AideaProgressRing(),
              Flexible(
                child: SingleChildScrollView(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      onRetry == null ? '正在重试…' : 'AIdea 初始化失败，请重试。',
                      textAlign: TextAlign.center,
                      style: context.type.heading,
                    ),
                  ),
                ),
              ),
              if (onRetry != null) AideaButton('重试', onPressed: onRetry),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Mirrors the native launch storyboard until the application is ready.
class _IosLoading extends StatefulWidget {
  const _IosLoading({required this.handoff});

  final _IosLaunchHandoff? handoff;

  @override
  State<_IosLoading> createState() => _IosLoadingState();
}

class _IosLoadingState extends State<_IosLoading> with WidgetsBindingObserver {
  static const _handoffDuration = Duration(milliseconds: 240);

  final _binding = WidgetsBinding.instance;
  Timer? _captionTimer;
  bool _resolvedArtwork = false;
  late bool _scaleCaption;
  late bool _reduceMotion;

  @override
  void initState() {
    super.initState();
    _binding.addObserver(this);
    _reduceMotion =
        _binding.platformDispatcher.accessibilityFeatures.reduceMotion;
    // A retry is already inside Flutter and has no native launch screen.
    _scaleCaption = widget.handoff == null || _binding.firstFrameRasterized;
  }

  void _resolveArtwork({required bool loaded}) {
    if (_resolvedArtwork) return;
    _resolvedArtwork = true;
    widget.handoff?.releaseAfterBuild();
    if (loaded && !_scaleCaption) unawaited(_restoreCaptionScale());
  }

  Future<void> _restoreCaptionScale() async {
    await _binding.waitUntilFirstFrameRasterized;
    if (!mounted) return;
    // Start at the storyboard's type size while UIKit fades the launch view.
    // Then adapt to Dynamic Type without moving the caption in a single frame.
    _captionTimer = Timer(_handoffDuration, () {
      setState(() => _scaleCaption = true);
    });
  }

  @override
  void didChangeAccessibilityFeatures() {
    final reduceMotion =
        _binding.platformDispatcher.accessibilityFeatures.reduceMotion;
    if (reduceMotion != _reduceMotion) {
      setState(() => _reduceMotion = reduceMotion);
    }
  }

  @override
  void dispose() {
    _binding.removeObserver(this);
    _captionTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    label: '正在加载 AIdea',
    excludeSemantics: true,
    child: Image.asset(
      'assets/app-256-transparent.png',
      width: 128,
      height: 128,
      frameBuilder: (context, mark, frame, _) {
        if (frame == null) {
          return const AideaProgressRing();
        }
        _resolveArtwork(loaded: true);
        const initialSize = AideaLaunchCaption.initialFontSize;
        final captionSize = _scaleCaption
            ? MediaQuery.textScalerOf(context).scale(initialSize)
            : initialSize;
        return Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 14,
          children: [
            mark,
            if (_reduceMotion || MediaQuery.disableAnimationsOf(context))
              AideaLaunchCaption(fontSize: captionSize)
            else
              TweenAnimationBuilder<double>(
                tween: Tween(begin: captionSize, end: captionSize),
                duration: _handoffDuration,
                curve: Curves.easeInOut,
                builder: (context, size, _) =>
                    AideaLaunchCaption(fontSize: size),
              ),
          ],
        );
      },
      errorBuilder: (context, error, stack) {
        _resolveArtwork(loaded: false);
        return const AideaProgressRing();
      },
    ),
  );
}
