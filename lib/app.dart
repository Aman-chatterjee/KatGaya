import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'core/session.dart';
import 'core/taglines.dart';
import 'ui/lock/lock_screen.dart';
import 'ui/lock/setup_screen.dart';
import 'ui/motion.dart';
import 'ui/style.dart';
import 'ui/scopes.dart';
import 'ui/shell.dart';
import 'ui/splash_screen.dart';

class KatGayaApp extends StatefulWidget {
  const KatGayaApp({super.key, required this.session});

  final Session session;

  @override
  State<KatGayaApp> createState() => _KatGayaAppState();
}

class _KatGayaAppState extends State<KatGayaApp> {
  // Long enough to read the tagline, which fades in last.
  static const _minSplash = Duration(milliseconds: 3000);

  final _navigatorKey = GlobalKey<NavigatorState>();
  final _tagline = randomTagline();
  late final AppLifecycleListener _lifecycle;
  bool _splashDone = false;
  AuthState? _lastState;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_onSession);
    _lifecycle = AppLifecycleListener(
      onHide: widget.session.appHidden,
      onShow: widget.session.appShown,
    );
    Future.wait([widget.session.init(), Future.delayed(_minSplash)])
        .whenComplete(() {
      if (mounted) setState(() => _splashDone = true);
    });
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSession);
    _lifecycle.dispose();
    super.dispose();
  }

  /// When the app locks, close every open form and dialog so nothing is
  /// left showing above the lock screen.
  void _onSession() {
    final state = widget.session.state;
    if (state == AuthState.locked && _lastState == AuthState.unlocked) {
      _navigatorKey.currentState?.popUntil((r) => r.isFirst);
    }
    _lastState = state;
  }

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF00897B);
    return SessionScope(
      session: widget.session,
      child: MaterialApp(
        title: 'KatGaya',
        navigatorKey: _navigatorKey,
        debugShowCheckedModeBanner: false,
        themeMode: ThemeMode.system,
        theme: _theme(ColorScheme.fromSeed(seedColor: seed)),
        darkTheme: _theme(ColorScheme.fromSeed(
            seedColor: seed, brightness: Brightness.dark)),
        home: _Gate(splashDone: _splashDone, tagline: _tagline),
      ),
    );
  }

  ThemeData _theme(ColorScheme scheme) => ThemeData(
        colorScheme: scheme,
        // Poppins everywhere (bundled in assets/fonts; nothing downloaded).
        fontFamily: 'Poppins',
        inputDecorationTheme:
            const InputDecorationTheme(border: OutlineInputBorder()),
        cardTheme: const CardThemeData(elevation: 0, margin: EdgeInsets.zero),
        // Pop-ups 20% larger than Material's (280 px min width, 28 px
        // corners); text and buttons are scaled in widgets/dialogs.dart.
        dialogTheme: DialogThemeData(
          constraints: const BoxConstraints(minWidth: 336, maxWidth: 600),
          insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
          actionsPadding: const EdgeInsets.fromLTRB(28, 0, 28, 28),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
          // Sizes before the 1.2× pop-up scale: title shows at 24, text at 16.
          titleTextStyle: TextStyle(
              fontSize: 20, fontWeight: FontWeight.w600, color: scheme.onSurface),
          contentTextStyle: TextStyle(
              fontSize: 13.5, height: 1.4, color: scheme.onSurfaceVariant),
        ),
        // One button shape everywhere: slightly rounded, never pill-shaped.
        filledButtonTheme: FilledButtonThemeData(style: Shapes.buttonStyle),
        elevatedButtonTheme: ElevatedButtonThemeData(style: Shapes.buttonStyle),
        outlinedButtonTheme: OutlinedButtonThemeData(style: Shapes.buttonStyle),
        textButtonTheme: TextButtonThemeData(style: Shapes.buttonStyle),
        segmentedButtonTheme: SegmentedButtonThemeData(style: Shapes.buttonStyle),
        floatingActionButtonTheme:
            FloatingActionButtonThemeData(shape: Shapes.button),
        chipTheme: ChipThemeData(shape: Shapes.button),
        // The bar keeps one colour while content scrolls under it, so it
        // matches the status-bar strip above it (see HidingAppBarScaffold).
        appBarTheme: const AppBarTheme(
            scrolledUnderElevation: 0, surfaceTintColor: Colors.transparent),
        // No ink ripples or tap highlights anywhere in the app.
        splashFactory: NoSplash.splashFactory,
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
        // One transition for every screen that is pushed (see ui/motion.dart).
        pageTransitionsTheme: const PageTransitionsTheme(builders: {
          TargetPlatform.android: KatPageTransitionsBuilder(),
          TargetPlatform.iOS: KatPageTransitionsBuilder(),
          TargetPlatform.windows: KatPageTransitionsBuilder(),
        }),
      );
}

class _Gate extends StatelessWidget {
  const _Gate({required this.splashDone, required this.tagline});

  final bool splashDone;
  final String tagline;

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final Widget child;
    if (!splashDone || session.state == AuthState.starting) {
      child = SplashScreen(key: const ValueKey('splash'), tagline: tagline);
    } else {
      child = switch (session.state) {
        AuthState.needsSetup => const SetupScreen(key: ValueKey('setup')),
        AuthState.locked => const LockScreen(key: ValueKey('lock')),
        AuthState.unlocked => RepoScope(
            key: const ValueKey('app'),
            repo: session.repo,
            child: const HomeShell(),
          ),
        AuthState.starting => const SizedBox.shrink(),
      };
    }
    return AnimatedSwitcher(
      duration: Motion.of(context, Motion.medium),
      switchInCurve: Motion.enter,
      switchOutCurve: Motion.exit,
      transitionBuilder: fadeScaleTransition,
      child: child,
    );
  }
}
