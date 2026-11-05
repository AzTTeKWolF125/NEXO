import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../utils/logger.dart';

class AppBackHandler extends StatefulWidget {
  static FutureOr<bool> Function()? _legacyRouteInterceptor;
  static final _routeInterceptors = <Object, FutureOr<bool> Function()>{};

  static FutureOr<bool> Function()? get routeInterceptor =>
      _routeInterceptors.values.lastOrNull ?? _legacyRouteInterceptor;

  static set routeInterceptor(FutureOr<bool> Function()? interceptor) {
    _routeInterceptors.clear();
    _legacyRouteInterceptor = interceptor;
  }

  /// Route transitions may dispose an older player after its replacement has
  /// registered. That old route must never clear the new player's Back handler.
  static void registerRouteInterceptor(
    Object owner,
    FutureOr<bool> Function() interceptor,
  ) {
    _routeInterceptors.remove(owner);
    _routeInterceptors[owner] = interceptor;
  }

  static void unregisterRouteInterceptor(Object owner) {
    _routeInterceptors.remove(owner);
  }

  final Widget child;
  final GlobalKey<NavigatorState> navigatorKey;

  const AppBackHandler({
    super.key,
    required this.child,
    required this.navigatorKey,
  });

  @override
  State<AppBackHandler> createState() => _AppBackHandlerState();
}

class _AppBackHandlerState extends State<AppBackHandler>
    with WidgetsBindingObserver {
  static const MethodChannel _nativeBackChannel = MethodChannel('nexo/back');
  final Stopwatch _backClock = Stopwatch()..start();
  Duration? _lastBackEventAt;
  Duration? _lastExitRequestAt;
  bool _backInFlight = false;
  // Suppress duplicate dispatch of one key, not the user's next deliberate
  // press (hide controls, then return to the catalog).
  static const _duplicateBackWindow = Duration(milliseconds: 150);
  static const _exitConfirmMinDelay = Duration(milliseconds: 1200);
  static const _exitConfirmWindow = Duration(seconds: 4);

  bool _isBackKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.browserBack;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _nativeBackChannel.setMethodCallHandler((call) async {
      if (call.method == 'back') {
        await _handleBack(source: 'native');
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _nativeBackChannel.setMethodCallHandler(null);
    super.dispose();
  }

  @override
  Future<bool> didPopRoute() async {
    await _handleBack(source: 'route');
    return true;
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || !_isBackKey(event.logicalKey)) {
      return KeyEventResult.ignored;
    }

    unawaited(_handleBack(source: 'key'));
    return KeyEventResult.handled;
  }

  Future<void> _handleBack({required String source}) async {
    if (_backInFlight) return;

    final now = _backClock.elapsed;
    if (_lastBackEventAt != null &&
        now - _lastBackEventAt! < _duplicateBackWindow) {
      Logger.debug('back_action=ignored_duplicate source=$source');
      return;
    }
    _lastBackEventAt = now;
    _backInFlight = true;

    try {
      final interceptor = AppBackHandler.routeInterceptor;
      if (interceptor != null && await interceptor()) {
        Logger.info('back_action=intercepted source=$source');
        return;
      }

      final navigator = widget.navigatorKey.currentState;
      if (navigator != null && navigator.canPop()) {
        Logger.info('back_action=pop_route source=$source');
        await navigator.maybePop();
        return;
      }

      if (_lastExitRequestAt != null) {
        final sinceExitRequest = now - _lastExitRequestAt!;
        if (sinceExitRequest >= _exitConfirmMinDelay &&
            sinceExitRequest < _exitConfirmWindow) {
          Logger.info('back_action=exit_app source=$source');
          SystemNavigator.pop();
          return;
        }

        if (sinceExitRequest < _exitConfirmMinDelay) {
          Logger.debug('back_action=ignored_fast_exit source=$source');
          return;
        }
      }

      _lastExitRequestAt = now;
      Logger.info('back_action=confirm_exit source=$source');
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(
            content: Text('Pulsa atras otra vez para salir'),
            duration: Duration(seconds: 3),
          ),
        );
    } finally {
      await Future<void>.delayed(_duplicateBackWindow);
      _backInFlight = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_handleBack(source: 'pop_scope'));
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: _handleKey,
        child: widget.child,
      ),
    );
  }
}
