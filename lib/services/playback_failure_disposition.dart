/// Shared across opening, runtime fallback and screen retry paths.
/// A transport close is observable; it does not identify who closed it.
class PlaybackFailureDisposition {
  PlaybackFailureDisposition._();

  static bool authorizationDenied(String? code) =>
      code == 'http_401' || code == 'http_403';

  static bool requiresManualRetry(String? code) =>
      authorizationDenied(code) ||
      const {
        'http_410',
        'live_stream_ended',
        'stream_interrupted',
        'resume_seek_unverified',
        'resume_seek_rejected',
        'playback_rate_unstable',
      }.contains(code);

  static bool preventsEngineFallback(String? code) =>
      requiresManualRetry(code) ||
      (code?.startsWith('native_release_') ?? false);

  static String message(String? code) {
    if (authorizationDenied(code)) {
      return 'El servidor rechazó el acceso a este contenido. '
          'Revisa la cuenta e inténtalo de nuevo.';
    }
    if (code == 'resume_seek_unverified' || code == 'resume_seek_rejected') {
      return 'No se pudo confirmar la posición de reproducción. '
          'Pulsa Recargar para volver a intentarlo.';
    }
    if (code == 'http_410') {
      return 'El servidor ya no ofrece esta señal. '
          'Pulsa Recargar para volver a intentarlo.';
    }
    if (code == 'playback_rate_unstable') {
      return 'La reproducción no pudo mantener la velocidad normal. '
          'Pulsa Recargar para volver a intentarlo.';
    }
    return 'La señal se cerró o se interrumpió. '
        'Pulsa Recargar para volver a intentarlo.';
  }
}
