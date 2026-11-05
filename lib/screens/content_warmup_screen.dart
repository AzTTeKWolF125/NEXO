import 'dart:async';

import 'package:flutter/material.dart';

import '../config/device_mode.dart';
import '../models/models.dart';
import '../services/content_refresh_service.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'dashboard_screen.dart';
import 'home_screen.dart';
import 'local_files_screen.dart';

class ContentWarmupScreen extends StatefulWidget {
  final Account account;
  final AppState state;

  const ContentWarmupScreen({
    super.key,
    required this.account,
    required this.state,
  });

  @override
  State<ContentWarmupScreen> createState() => _ContentWarmupScreenState();
}

class _ContentWarmupScreenState extends State<ContentWarmupScreen> {
  final FocusNode _enterFocus = FocusNode(debugLabel: 'warmup_enter_now');

  final Map<_WarmupScope, _WarmupItem> _items = {
    _WarmupScope.live: _WarmupItem(label: 'Canales'),
    _WarmupScope.vod: _WarmupItem(label: 'Peliculas'),
    _WarmupScope.series: _WarmupItem(label: 'Series'),
  };

  _WarmupScope _activeScope = _WarmupScope.live;
  String _message = 'Validando catalogo...';
  bool _running = true;

  int get _finishedCount => _items.values
      .where((item) =>
          item.status == _WarmupStatus.done ||
          item.status == _WarmupStatus.failed)
      .length;

  double get _progress =>
      !_running ? 1.0 : (_items.isEmpty ? 0 : _finishedCount / _items.length);

  @override
  void initState() {
    super.initState();
    unawaited(_runWarmup());
  }

  @override
  void dispose() {
    _enterFocus.dispose();
    super.dispose();
  }

  Future<void> _runWarmup() async {
    try {
      setState(() {
        _activeScope = _WarmupScope.live;
        _items[_WarmupScope.live]!.status = _WarmupStatus.running;
      });
      await ContentRefreshService.refreshLive(
        account: widget.account,
        state: widget.state,
        onProgress: _setProgressMessage,
      );
      if (mounted) {
        final liveStreams = widget.state.getAccountCache(
              widget.account,
              'live_streams',
              allowExpired: true,
            ) ??
            const [];
        setState(() {
          _items[_WarmupScope.live]!
            ..status = _WarmupStatus.done
            ..count = liveStreams.length;
          _items[_WarmupScope.vod]!.status = _WarmupStatus.pending;
          _items[_WarmupScope.series]!.status = _WarmupStatus.pending;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _message = 'El servidor no respondio, se usara el cache disponible';
          _items[_WarmupScope.live]!.status = _WarmupStatus.failed;
        });
      }
    }

    if (!mounted) return;
    setState(() {
      _running = false;
      _message = _items[_WarmupScope.live]!.status == _WarmupStatus.done
          ? 'TV lista. Cine y series se cargaran al abrirlos'
          : 'Contenido preparado parcialmente';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _enterFocus.requestFocus();
    });
  }

  void _setProgressMessage(String message) {
    if (!mounted) return;
    setState(() => _message = message);
  }

  void _enterApp() {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) {
          final isTv = widget.state.uiMode == 'tv' ||
              (widget.state.uiMode == 'auto' && DeviceMode.isTv(context));
          if (widget.account.isLocal) {
            return LocalFilesScreen(appState: widget.state);
          }
          if (isTv) return const HomeScreen();
          return DashboardScreen(account: widget.account, state: widget.state);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final percent = (_progress * 100).round();

    return PopScope(
      canPop: !_running,
      child: Scaffold(
        backgroundColor: AppColors.bg,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 500),
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 20),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 26,
                          vertical: 28,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.card,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: AppColors.border),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x66000000),
                              blurRadius: 34,
                              offset: Offset(0, 18),
                            ),
                          ],
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              'Preparando contenido',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Esto puede tardar unos minutos la primera vez',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 26),
                            Text(
                              _message,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 20),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: LinearProgressIndicator(
                                value: _running
                                    ? _progress.clamp(0.05, 1.0).toDouble()
                                    : 1.0,
                                minHeight: 12,
                                backgroundColor: AppColors.surface,
                                valueColor: const AlwaysStoppedAnimation<Color>(
                                  AppColors.accent,
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              '$percent%',
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 18),
                            ..._items.entries.map(
                              (entry) => _WarmupRow(
                                item: entry.value,
                                active: _running && entry.key == _activeScope,
                              ),
                            ),
                            const SizedBox(height: 22),
                            SizedBox(
                              width: 220,
                              height: 58,
                              child: ElevatedButton(
                                focusNode: _enterFocus,
                                autofocus: true,
                                onPressed: _running ? null : _enterApp,
                                child: const Text(
                                  'Entrar ahora',
                                  style: TextStyle(fontSize: 18),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _WarmupRow extends StatelessWidget {
  final _WarmupItem item;
  final bool active;

  const _WarmupRow({
    required this.item,
    required this.active,
  });

  @override
  Widget build(BuildContext context) {
    final color = switch (item.status) {
      _WarmupStatus.done => AppColors.success,
      _WarmupStatus.failed => AppColors.warning,
      _WarmupStatus.running => AppColors.accent,
      _WarmupStatus.pending => AppColors.textSecondary,
    };
    final value = switch (item.status) {
      _WarmupStatus.done => '${item.count}',
      _WarmupStatus.failed => 'Pendiente',
      _WarmupStatus.running => '...',
      _WarmupStatus.pending => 'Al abrir',
    };

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 140,
            child: Text(
              item.label,
              textAlign: TextAlign.right,
              style: TextStyle(
                color: active ? AppColors.textPrimary : AppColors.textSecondary,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 28),
          SizedBox(
            width: 110,
            child: Text(
              value,
              style: TextStyle(
                color: color,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _WarmupItem {
  final String label;
  _WarmupStatus status;
  int count;

  _WarmupItem({required this.label})
      : status = _WarmupStatus.pending,
        count = 0;
}

enum _WarmupScope { vod, series, live }

enum _WarmupStatus { pending, running, done, failed }
