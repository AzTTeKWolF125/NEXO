import 'dart:async';

import 'package:nexo_player/core/bootstrap/app_bootstrap.dart';
import 'package:nexo_player/features/auth/data/source_repository.dart';
import 'package:nexo_player/shared/models/app_source.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'session_controller.freezed.dart';

final sessionControllerProvider =
    StateNotifierProvider<SessionController, SessionState>((ref) {
  return SessionController(
    ref.read(appBootstrapProvider).sourceRepository,
  );
});

@freezed
class SessionState with _$SessionState {
  const SessionState._();

  const factory SessionState({
    @Default(true) bool isLoading,
    @Default(<AppSource>[]) List<AppSource> sources,
    AppSource? activeSource,
    String? errorMessage,
  }) = _SessionState;

  bool get isAuthenticated => activeSource != null;
}

class SessionController extends StateNotifier<SessionState> {
  SessionController(this._sourceRepository) : super(const SessionState()) {
    unawaited(load());
  }

  final SourceRepository _sourceRepository;

  Future<void> load() async {
    state = state.copyWith(isLoading: true, errorMessage: null);

    try {
      final sources = await _sourceRepository.getAllSources();
      final active = await _sourceRepository.getActiveSource();
      state = state.copyWith(
        isLoading: false,
        sources: sources,
        activeSource: active,
      );
    } catch (error) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: '$error',
      );
    }
  }

  Future<void> activateSource(String sourceId) async {
    await _sourceRepository.setActiveSource(sourceId);
    await load();
  }

  Future<void> signOut() async {
    await _sourceRepository.clearActiveSource();
    await load();
  }
}
