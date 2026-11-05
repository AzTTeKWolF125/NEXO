import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../config/device_mode.dart';
import '../services/local_media_service.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/tv_controls.dart';
import '../widgets/mobile_chrome.dart';
import 'account_selection_screen.dart';
import 'login_screen.dart';
import 'player_screen.dart';

class LocalFilesScreen extends StatefulWidget {
  final AppState appState;

  const LocalFilesScreen({super.key, required this.appState});

  @override
  State<LocalFilesScreen> createState() => _LocalFilesScreenState();
}

class _LocalFilesScreenState extends State<LocalFilesScreen> {
  late Future<List<LocalMediaItem>> _future;
  bool _busy = false;
  bool _initialAccessPromptShown = false;

  @override
  void initState() {
    super.initState();
    _future = LocalMediaService.list();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _offerInitialFileAccess();
    });
  }

  Future<void> _offerInitialFileAccess() async {
    if (_initialAccessPromptShown || !mounted) return;
    _initialAccessPromptShown = true;
    final items = await _future;
    if (!mounted || items.isNotEmpty) return;

    final shouldOpen = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (dialogContext) => AlertDialog(
            backgroundColor: AppColors.card,
            title: const Text(
              'Permitir acceso a archivos',
              style: TextStyle(color: AppColors.textPrimary),
            ),
            content: const Text(
              'Selecciona los videos, audios o imágenes que quieres usar. '
              'Android otorgará acceso únicamente a los archivos elegidos.',
              style: TextStyle(color: AppColors.textSecondary),
            ),
            actions: [
              SizedBox(
                width: 120,
                child: TvFocusButton(
                  label: 'Ahora no',
                  onPressed: () => Navigator.pop(dialogContext, false),
                ),
              ),
              SizedBox(
                width: 270,
                child: TvFocusButton(
                  autofocus: true,
                  icon: Icons.folder_open_rounded,
                  label: 'Seleccionar archivos',
                  filled: true,
                  onPressed: () => Navigator.pop(dialogContext, true),
                ),
              ),
            ],
          ),
        ) ??
        false;
    if (shouldOpen && mounted) await _pickFiles();
  }

  void _reload() {
    setState(() => _future = LocalMediaService.list());
  }

  Future<void> _pickFiles() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await LocalMediaService.pick();
      _reload();
    } catch (_) {
      _showSnack('No se pudo abrir archivos locales');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _remove(LocalMediaItem item) async {
    await LocalMediaService.remove(item.uri);
    _reload();
  }

  void _open(LocalMediaItem item) {
    if (!item.canPlay) {
      _showImageDialog(item);
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          title: item.name,
          primaryUrl: item.uri,
          isLive: false,
          itemId: item.uri,
          itemType: item.isAudio ? 'audio' : 'local',
          appState: widget.appState,
          playlist: [
            {
              'id': item.uri,
              'title': item.name,
              'url': item.uri,
            },
          ],
        ),
      ),
    );
  }

  Future<void> _showImageDialog(LocalMediaItem item) async {
    final bytes = await LocalMediaService.thumbnail(item.uri);
    if (!mounted) return;
    if (bytes == null || bytes.isEmpty) {
      _showSnack('No se pudo abrir esta imagen');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(16),
        child: Stack(
          children: [
            InteractiveViewer(
              child: Image.memory(bytes, fit: BoxFit.contain),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: IconButton.filledTonal(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _leaveLocalFiles() {
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => widget.appState.accounts.isEmpty
            ? const LoginScreen()
            : const AccountSelectionScreen(),
      ),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTv = DeviceMode.isTv(context);
    return MobileChromeScope(
        child: PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leaveLocalFiles();
      },
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          leading: BackButton(onPressed: _leaveLocalFiles),
          title: const Text('Archivos locales'),
          actions: [
            IconButton(
              tooltip: 'Agregar',
              onPressed: _busy ? null : _pickFiles,
              icon: const Icon(Icons.add_photo_alternate_outlined),
            ),
            IconButton(
              tooltip: 'Recargar',
              onPressed: _reload,
              icon: const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        body: MobileCanvas(
            child: FutureBuilder<List<LocalMediaItem>>(
          future: _future,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            final items = snapshot.data ?? const [];
            if (items.isEmpty) {
              return _EmptyLocalFiles(
                onPick: _busy ? null : _pickFiles,
                isTv: isTv,
              );
            }
            return GridView.builder(
              padding: const EdgeInsets.all(14),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: isTv ? 5 : 2,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: isTv ? 0.95 : 0.82,
              ),
              itemCount: items.length,
              itemBuilder: (_, index) => _LocalFileTile(
                item: items[index],
                autofocus: index == 0,
                onTap: () => _open(items[index]),
                onDelete: () => _remove(items[index]),
              ),
            );
          },
        )),
        floatingActionButton: _busy
            ? null
            : FloatingActionButton.extended(
                onPressed: _pickFiles,
                icon: const Icon(Icons.folder_open_rounded),
                label: const Text('Agregar'),
              ),
      ),
    ));
  }
}

class _EmptyLocalFiles extends StatelessWidget {
  final VoidCallback? onPick;
  final bool isTv;

  const _EmptyLocalFiles({required this.onPick, required this.isTv});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.photo_library_outlined,
              color: AppColors.accent,
              size: 58,
            ),
            const SizedBox(height: 14),
            const Text(
              'Sin archivos locales',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Agrega fotos, videos o audios desde la galeria o el explorador del dispositivo.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textSecondary,
                fontSize: 14,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: isTv ? 240 : null,
              child: TvFocusButton(
                autofocus: true,
                icon: Icons.folder_open_rounded,
                label: 'Agregar archivos',
                filled: true,
                onPressed: onPick,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LocalFileTile extends StatelessWidget {
  final LocalMediaItem item;
  final bool autofocus;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _LocalFileTile({
    required this.item,
    required this.autofocus,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusableAction(
      autofocus: autofocus,
      onPressed: onTap,
      onLongPress: onDelete,
      builder: (context, focused) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: focused ? Colors.white : AppColors.border,
              width: focused ? 2 : 0.7,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(14)),
                  child: _LocalThumbnail(item: item),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                child: Text(
                  item.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 9),
                child: Row(
                  children: [
                    Icon(_iconFor(item), size: 14, color: AppColors.accent),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        _sizeLabel(item.sizeBytes),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textHint,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Quitar',
                      visualDensity: VisualDensity.compact,
                      onPressed: onDelete,
                      icon: const Icon(Icons.close_rounded, size: 17),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  static IconData _iconFor(LocalMediaItem item) {
    if (item.isVideo) return Icons.movie_outlined;
    if (item.isAudio) return Icons.audiotrack_rounded;
    if (item.isImage) return Icons.image_outlined;
    return Icons.insert_drive_file_outlined;
  }

  static String _sizeLabel(int bytes) {
    if (bytes <= 0) return 'Archivo local';
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(0)} KB';
  }
}

class _LocalThumbnail extends StatelessWidget {
  final LocalMediaItem item;

  const _LocalThumbnail({required this.item});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: LocalMediaService.thumbnail(item.uri),
      builder: (context, snapshot) {
        final bytes = snapshot.data;
        if (bytes != null && bytes.isNotEmpty) {
          return Image.memory(bytes, fit: BoxFit.cover);
        }
        return Container(
          color: AppColors.surface,
          child: Center(
            child: Icon(
              _LocalFileTile._iconFor(item),
              color: AppColors.accent,
              size: 46,
            ),
          ),
        );
      },
    );
  }
}
