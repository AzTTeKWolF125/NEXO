import 'dart:async';
import 'dart:collection';

import '../config/device_mode.dart';
import 'image_cache_manager.dart';

/// Precarga masiva de caratulas, replicando el resultado de las apps nativas
/// de referencia (IPTV Smarters usa Picasso + OkHttp: sus hilos de descarga
/// siempre estan ocupados solo con lo visible y todo lo bajado queda en un
/// disco LRU, por eso "todo aparece ya"). Aqui, al abrir una seccion con la
/// cache fria, el catalogo completo se baja a disco en segundo plano con un
/// numero fijo de conexiones, en el mismo orden del catalogo.
///
/// Importante para equipos de bajos recursos: esto es SOLO red -> disco.
/// Ninguna imagen se decodifica aqui, asi que el costo de RAM y CPU es
/// practicamente nulo; la decodificacion sigue ocurriendo unicamente para
/// las caratulas que llegan a pantalla.
class ArtworkPrefetchService {
  ArtworkPrefetchService._();

  static final ArtworkPrefetchService instance = ArtworkPrefetchService._();

  /// La precarga usa un grupo pequeño. En un TV box de 1-2 GB una sola tarea
  /// es suficiente; los slots restantes quedan libres para la fila visible.
  static int get _maxParallel => DeviceMode.isLowResourceDevice
      ? 1
      : DeviceMode.hasTvHardwareHint
          ? 2
          : 3;

  /// Tope por sesion alineado al presupuesto LRU de objetos en disco del
  /// gestor de imagenes (400/600/900 segun equipo): precargar mas que eso
  /// solo expulsaria de la cache lo recien bajado (red desperdiciada). Se
  /// usa ~60% del presupuesto porque las variantes redimensionadas que
  /// genera la grilla al mostrar tambien cuentan como objetos. En catalogos
  /// gigantes se precargan los primeros del orden del catalogo (lo primero
  /// que el usuario ve); el resto se baja al verse, como hasta ahora.
  static int get _maxQueued => DeviceMode.isLowResourceDevice
      ? 180
      : DeviceMode.hasTvHardwareHint
          ? 300
          : 450;

  static const List<String> _fallbackImageKeys = [
    'stream_icon',
    'cover',
    'movie_image',
    'image',
    'icon',
    'logo',
    'tvg_logo',
    'tvg-logo',
    'imageUrl',
  ];

  final Queue<String> _queue = Queue<String>();
  final Set<String> _seen = <String>{};
  final Set<String> _sectionsDone = <String>{};
  int _inFlight = 0;
  bool _paused = false;

  /// Ventana rodante de "pantalla ocupada": mientras haya tarjetas visibles
  /// bajando su caratula de la red, la precarga cede TODAS las conexiones
  /// (mismo criterio de prioridad que Picasso/Glide: lo visible primero,
  /// siempre). Cada aviso extiende la ventana; al quedar la pantalla quieta
  /// y servida, la precarga continua sola donde quedo.
  static const Duration _displayBurstWindow = Duration(seconds: 3);
  DateTime _displayBusyUntil = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _resumeTimer;

  bool get _displayBusy => DateTime.now().isBefore(_displayBusyUntil);

  /// Lo llama cada tarjeta visible que va a resolver su caratula por red.
  void notifyDisplayNetworkLoad() {
    _displayBusyUntil = DateTime.now().add(_displayBurstWindow);
    _resumeTimer?.cancel();
    _resumeTimer = Timer(
      _displayBurstWindow + const Duration(milliseconds: 200),
      _pump,
    );
  }

  /// Mismo criterio de resolucion de imagen que usa la grilla, para que lo
  /// precargado coincida exactamente con lo que la tarjeta pedira despues.
  static String imageUrlOf(dynamic item, String preferredKey) {
    if (item is! Map) return '';
    final preferred = item[preferredKey]?.toString().trim() ?? '';
    if (preferred.isNotEmpty) return preferred;
    for (final key in _fallbackImageKeys) {
      final value = item[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  /// Durante la reproduccion se pausa por completo para no robarle ancho de
  /// banda al stream; al salir del player continua donde quedo.
  void setPlaybackActive(bool active) {
    _paused = active;
    if (!active) _pump();
  }

  /// Encola las caratulas de una seccion (una sola vez por catalogo; el
  /// sectionKey debe incluir el tamano de la lista para re-precargar si el
  /// catalogo cambio tras un refresh).
  void warmSection(
    String sectionKey,
    Iterable<dynamic> items,
    String preferredKey,
  ) {
    if (_sectionsDone.contains(sectionKey)) return;
    _sectionsDone.add(sectionKey);
    var added = 0;
    for (final item in items) {
      if (_seen.length >= _maxQueued) break;
      final url = NexoImageCacheManager.thumbnailUrl(
        imageUrlOf(item, preferredKey),
      );
      if (url.isEmpty || !url.startsWith('http')) continue;
      if (!_seen.add(url)) continue;
      _queue.add(url);
      added++;
    }
    if (added > 0) _pump();
  }

  void _pump() {
    while (!_paused &&
        !_displayBusy &&
        _inFlight < _maxParallel &&
        _queue.isNotEmpty) {
      final url = _queue.removeFirst();
      _inFlight++;
      unawaited(_fetch(url));
    }
  }

  Future<void> _fetch(String url) async {
    try {
      final cached =
          await NexoImageCacheManager.instance.getFileFromCache(url);
      if (cached == null) {
        await NexoImageCacheManager.instance.downloadFile(url);
      }
    } catch (_) {
      // Una caratula que falle no debe frenar la precarga del resto.
    } finally {
      _inFlight--;
      _pump();
    }
  }
}
