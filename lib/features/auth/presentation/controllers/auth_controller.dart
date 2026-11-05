import 'package:nexo_player/core/bootstrap/app_bootstrap.dart';
import 'package:nexo_player/features/auth/presentation/controllers/session_controller.dart';
import 'package:nexo_player/shared/models/m3u_playlist_preview.dart';
import 'package:nexo_player/shared/models/xtream_account_profile.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

part 'auth_controller.freezed.dart';

final authControllerProvider =
    StateNotifierProvider<AuthController, AuthState>((ref) {
  return AuthController(ref);
});

@freezed
class AuthState with _$AuthState {
  const factory AuthState({
    @Default(false) bool isSubmitting,
    String? errorMessage,
    XtreamAccountProfile? xtreamPreview,
    M3uPlaylistPreview? m3uPreview,
  }) = _AuthState;
}

class AuthController extends StateNotifier<AuthState> {
  AuthController(this._ref) : super(const AuthState());

  final Ref _ref;

  Future<bool> submitXtream({
    required String name,
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    state = state.copyWith(
      isSubmitting: true,
      errorMessage: null,
      m3uPreview: null,
    );

    try {
      final repository = _ref.read(appBootstrapProvider).authRepository;
      final preview = await repository.previewXtream(
        serverUrl: serverUrl,
        username: username,
        password: password,
      );

      await repository.signInXtream(
        name: name,
        serverUrl: serverUrl,
        username: username,
        password: password,
      );

      state = state.copyWith(
        isSubmitting: false,
        xtreamPreview: preview,
      );
      await _ref.read(sessionControllerProvider.notifier).load();
      return true;
    } catch (error) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: _describeError(error),
      );
      return false;
    }
  }

  Future<bool> submitM3u({
    required String name,
    required String playlistUrl,
    String? epgUrl,
  }) async {
    state = state.copyWith(
      isSubmitting: true,
      errorMessage: null,
      xtreamPreview: null,
    );

    try {
      final repository = _ref.read(appBootstrapProvider).authRepository;
      final preview = await repository.previewM3u(
        playlistUrl: playlistUrl,
        epgUrl: epgUrl,
      );

      await repository.importM3u(
        name: name,
        playlistUrl: playlistUrl,
        epgUrl: epgUrl,
      );

      state = state.copyWith(
        isSubmitting: false,
        m3uPreview: preview,
      );
      await _ref.read(sessionControllerProvider.notifier).load();
      return true;
    } catch (error) {
      state = state.copyWith(
        isSubmitting: false,
        errorMessage: _describeError(error),
      );
      return false;
    }
  }

  void clearMessages() {
    state = state.copyWith(errorMessage: null);
  }

  String _describeError(Object error) {
    final message = '$error'.replaceFirst('Exception: ', '').trim();
    if (message.isEmpty) {
      return 'The source could not be validated.';
    }
    return message;
  }
}
