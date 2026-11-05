import 'dart:async';

import 'package:flutter/material.dart';

import '../state/app_state.dart';
import 'player_screen_native.dart';

class PlayerScreen extends StatefulWidget {
  final String title;
  final String primaryUrl;
  final String? fallbackUrl;
  final bool isLive;
  final String? itemId;
  final String? itemType;
  final AppState? appState;
  final List<Map<String, String>>? playlist;
  final int playlistIndex;
  final int resumePositionSeconds;
  final Future<void> Function(Map<String, String> recommendation)?
      onEndRecommendationSelected;

  const PlayerScreen({
    super.key,
    required this.title,
    required this.primaryUrl,
    this.fallbackUrl,
    required this.isLive,
    this.itemId,
    this.itemType,
    this.appState,
    this.playlist,
    this.playlistIndex = 0,
    this.resumePositionSeconds = 0,
    this.onEndRecommendationSelected,
  });

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  bool _authorized = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_authorizePlayback());
  }

  Future<void> _authorizePlayback() async {
    final appState = widget.appState;
    if (appState != null && !appState.activeSessionAuthorized) {
      final authorized = await appState.validateActiveAccount(force: true);
      if (!authorized) {
        if (!mounted) return;
        setState(() {
          _error = appState.activeSessionMessage ??
              'Su cuenta no esta autorizada. Consulte con soporte tecnico.';
        });
        return;
      }
    }
    if (mounted) setState(() => _authorized = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_authorized) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: _error == null
              ? const SizedBox(
                  width: 44,
                  height: 44,
                  child: CircularProgressIndicator(strokeWidth: 3),
                )
              : Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _error!,
                        style: const TextStyle(color: Colors.white70),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      TextButton(
                        onPressed: () => Navigator.of(context).maybePop(),
                        child: const Text('Volver'),
                      ),
                    ],
                  ),
                ),
        ),
      );
    }

    return PlayerScreenNative(
      title: widget.title,
      primaryUrl: widget.primaryUrl,
      fallbackUrl: widget.fallbackUrl,
      isLive: widget.isLive,
      itemId: widget.itemId,
      itemType: widget.itemType,
      appState: widget.appState,
      playlist: widget.playlist,
      playlistIndex: widget.playlistIndex,
      resumePositionSeconds: widget.resumePositionSeconds,
      onEndRecommendationSelected: widget.onEndRecommendationSelected,
    );
  }
}
