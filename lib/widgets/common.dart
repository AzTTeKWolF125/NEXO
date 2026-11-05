import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:shimmer/shimmer.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import '../config/device_mode.dart';
import '../config/platform_ui.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../services/image_cache_manager.dart';
import '../services/visible_artwork_loader.dart';
import '../theme/app_theme.dart';
import 'tv_keyboard_dialog.dart';
import 'tv_controls.dart';
import 'account_profile.dart';
import 'account_editor.dart';
import 'desktop_effects.dart';
import 'tv_motion.dart';
import 'mobile_chrome.dart';

/// Search the catalog consistently regardless of accents or repeated spaces.
String normalizeCatalogSearch(String value) {
  const accents = 'áàäâãåéèëêíìïîóòöôõúùüûñç';
  const plain = 'aaaaaaeeeeiiiiooooouuuunc';
  var result = value.toLowerCase().trim();
  for (var i = 0; i < accents.length; i++) {
    result = result.replaceAll(accents[i], plain[i]);
  }
  return result
      .replaceAll(RegExp(r'[\u0300-\u036f]'), '')
      .replaceAll(RegExp(r'\s+'), ' ');
}

String contentBackdrop(Map info, {String fallback = ''}) {
  final candidates = info['backdrop_path'];
  if (candidates is List) {
    for (final candidate in candidates) {
      final value = '$candidate'.trim();
      if (value.startsWith('http://') || value.startsWith('https://')) {
        return value;
      }
    }
  } else if (candidates is String && candidates.trim().isNotEmpty) {
    final value = candidates.trim();
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return value;
    }
  }
  return fallback;
}

enum ArtworkRole { thumbnail, poster, backdrop }

/// Decode for displayed physical pixels without rewriting the provider URL.
/// Width-only resizing preserves the source aspect ratio for cover/contain.
int artworkDecodeWidth({
  required double logicalWidth,
  required double devicePixelRatio,
  ArtworkRole role = ArtworkRole.thumbnail,
  bool lowResource = false,
  bool liveLogo = false,
}) {
  final cap = liveLogo
      ? 640
      : switch (role) {
          ArtworkRole.thumbnail => 640,
          ArtworkRole.poster => lowResource ? 420 : 512,
          ArtworkRole.backdrop => lowResource ? 960 : 1280,
        };
  final logical =
      logicalWidth.isFinite && logicalWidth > 0 ? logicalWidth : 240.0;
  final ratio = devicePixelRatio.isFinite && devicePixelRatio > 0
      ? devicePixelRatio
      : 1.0;
  return (logical * ratio).round().clamp(48, cap);
}

/// A readable focus stop for text that can extend beyond a TV viewport.
class ContentSynopsis extends StatelessWidget {
  final String text;
  final KeyEventResult Function(FocusNode, KeyEvent)? onKeyEvent;

  const ContentSynopsis({super.key, required this.text, this.onKeyEvent});

  @override
  Widget build(BuildContext context) {
    final label = Text(text,
        style: const TextStyle(
            color: AppColors.textSecondary, fontSize: 16, height: 1.55));
    if (PlatformUi.isDesktop || !DeviceMode.isTv(context)) return label;
    return Focus(
      onKeyEvent: onKeyEvent,
      onFocusChange: (focused) {
        if (!focused) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (context.mounted) {
            unawaited(Scrollable.ensureVisible(context, alignment: 0));
          }
        });
      },
      child: Builder(
          builder: (context) => Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                      color: Focus.of(context).hasFocus
                          ? AppColors.accent
                          : Colors.transparent),
                ),
                child: label,
              )),
    );
  }
}

/// Explicit states keep remote/keyboard focus visible after hover ends.
ButtonStyle topNavigationButtonStyle({Color? foreground}) {
  bool highlighted(Set<WidgetState> states) =>
      !states.contains(WidgetState.disabled) &&
      (states.contains(WidgetState.focused) ||
          states.contains(WidgetState.hovered) ||
          states.contains(WidgetState.pressed));
  Color ink(Set<WidgetState> states) => states.contains(WidgetState.disabled)
      ? AppColors.textHint
      : highlighted(states)
          ? AppColors.bg
          : foreground ?? AppColors.textPrimary;
  return ButtonStyle(
    animationDuration: const Duration(milliseconds: 80),
    minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
    padding: const WidgetStatePropertyAll(EdgeInsets.all(8)),
    visualDensity: VisualDensity.standard,
    backgroundColor: WidgetStateProperty.resolveWith((states) =>
        highlighted(states) ? AppColors.accent : Colors.transparent),
    foregroundColor: WidgetStateProperty.resolveWith(ink),
    iconColor: WidgetStateProperty.resolveWith(ink),
    overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    side: WidgetStateProperty.resolveWith((states) => BorderSide(
        color: highlighted(states) ? Colors.white : Colors.transparent,
        width: 2.5)),
    shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
  );
}

class TopNavigationSurface extends StatefulWidget {
  final Widget Function(BuildContext, bool) builder;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;
  final String tooltip;

  const TopNavigationSurface(
      {super.key,
      required this.builder,
      required this.onPressed,
      required this.tooltip,
      this.onLongPress});

  @override
  State<TopNavigationSurface> createState() => _TopNavigationSurfaceState();
}

class _TopNavigationSurfaceState extends State<TopNavigationSurface> {
  bool _hovered = false;
  final _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Tooltip(
        message: widget.tooltip,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: TvFocusableAction(
            focusNode: _focusNode,
            onLongPress: widget.onLongPress,
            onPressed: () {
              _focusNode.requestFocus();
              widget.onPressed();
            },
            builder: (context, focused) =>
                widget.builder(context, focused || _hovered),
          ),
        ),
      );
}

class ContentDetailToolbar extends StatelessWidget
    implements PreferredSizeWidget {
  final Account account;
  final VoidCallback? onSearch;
  final VoidCallback? onFocusEntered;
  final AppState? appState;

  const ContentDetailToolbar(
      {super.key,
      required this.account,
      this.onSearch,
      this.onFocusEntered,
      this.appState});

  @override
  Size get preferredSize => const Size.fromHeight(64);

  @override
  Widget build(BuildContext context) => Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        if (focused) onFocusEntered?.call();
      },
      child: AppBar(
        toolbarHeight: 64,
        backgroundColor: AppColors.bg,
        leading: const SafeBackButton(),
        title: const Text('NEXO',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20)),
        actions: [
          IconButton(
            style: topNavigationButtonStyle(),
            tooltip: 'Inicio',
            icon: const Icon(Icons.home_rounded),
            onPressed: () =>
                Navigator.of(context).popUntil((route) => route.isFirst),
          ),
          if (onSearch != null)
            IconButton(
              style: topNavigationButtonStyle(),
              tooltip: 'Buscar contenido',
              icon: const Icon(Icons.search_rounded),
              onPressed: onSearch,
            ),
          IconButton(
            style: topNavigationButtonStyle(),
            tooltip: 'Perfil: ${account.name}',
            icon: Row(mainAxisSize: MainAxisSize.min, children: [
              AccountExpiryBadge(account: account, compact: true),
              const SizedBox(width: 6),
              AccountAvatar(account: account, size: 32)
            ]),
            onPressed: appState != null
                ? () => editAccountProfile(context, appState!, account: account)
                : () => showDialog<void>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: const Text('Perfil activo'),
                        content: Text(
                            '${account.name}\n${accountRemainingShort(account)}'),
                        actions: [
                          TextButton(
                            autofocus: true,
                            onPressed: () => Navigator.pop(dialogContext),
                            child: const Text('Cerrar'),
                          ),
                        ],
                      ),
                    ),
          ),
          const SizedBox(width: 8),
        ],
      ));
}

/// One bounded backdrop and poster, shared by movie and series details.
class ContentDetailHero extends StatelessWidget {
  final String title;
  final String posterUrl;
  final String backdropUrl;
  final List<String> metadata;
  final List<Widget> actions;
  final Widget? actionFooter;
  final VoidCallback? onFocusEntered;

  const ContentDetailHero({
    super.key,
    required this.title,
    required this.posterUrl,
    required this.backdropUrl,
    this.metadata = const [],
    this.actions = const [],
    this.actionFooter,
    this.onFocusEntered,
  });

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, constraints) {
          if (MobileUi.isActive(context)) {
            return _MobileDetailHero(hero: this);
          }
          final wide = constraints.maxWidth >= 760;
          final poster = Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border:
                  Border.all(color: AppColors.accent.withValues(alpha: 0.65)),
            ),
            child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: wide ? 168 : 112,
                  height: wide ? 252 : 168,
                  child: CachedImage(
                    url: posterUrl,
                    artworkRole: ArtworkRole.poster,
                    fit: BoxFit.cover,
                  ),
                )),
          );
          final details = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                    width: 3,
                    height: wide ? 36 : 30,
                    decoration: BoxDecoration(
                        gradient: const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [AppColors.accent, AppColors.gradient2]),
                        borderRadius: BorderRadius.circular(2))),
                const SizedBox(width: 12),
                Expanded(
                    child: Text(title,
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: wide ? 30 : 25,
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                        ))),
              ]),
              if (metadata.isNotEmpty) ...[
                const SizedBox(height: 16),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: metadata
                      .where((value) => value.trim().isNotEmpty)
                      .map((value) => Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 7),
                            decoration: BoxDecoration(
                              color: AppColors.surface.withValues(alpha: 0.9),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                  color:
                                      AppColors.accent.withValues(alpha: 0.22)),
                            ),
                            child: Text(value,
                                style: const TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 14)),
                          ))
                      .toList(),
                ),
              ],
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 24),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.surface.withValues(alpha: 0.88),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                        color: AppColors.accent.withValues(alpha: 0.25)),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(spacing: 12, runSpacing: 12, children: actions),
                      if (actionFooter != null) ...[
                        const SizedBox(height: 12),
                        actionFooter!,
                      ],
                    ],
                  ),
                ),
              ],
            ],
          );
          return Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onFocusChange: (focused) {
                if (focused) onFocusEntered?.call();
              },
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ExcludeSemantics(
                      child: CachedImage(
                        url: backdropUrl,
                        artworkRole: ArtworkRole.backdrop,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            AppColors.bg.withValues(alpha: 0.62),
                            AppColors.bg
                          ],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.all(wide ? 28 : 20),
                    child: wide
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                                poster,
                                const SizedBox(width: 28),
                                Expanded(child: details),
                              ])
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                                poster,
                                const SizedBox(height: 20),
                                details,
                              ]),
                  ),
                  const Positioned.fill(
                      child: IgnorePointer(
                          child: CustomPaint(painter: _DetailFramePainter()))),
                ],
              ));
        },
      );
}

class _MobileDetailHero extends StatelessWidget {
  final ContentDetailHero hero;
  const _MobileDetailHero({required this.hero});

  Widget _action(BuildContext context, Widget original) {
    final child = original is SizedBox ? original.child ?? original : original;
    if (child is! TvFocusButton) return child;
    final extra =
        (MediaQuery.textScalerOf(context).scale(15) - 15).clamp(0.0, 40.0);
    final style = ButtonStyle(
      minimumSize:
          WidgetStatePropertyAll(Size(double.infinity, 54 + extra * 1.6)),
      padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 18, vertical: 13)),
      shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
      textStyle: const WidgetStatePropertyAll(TextStyle(
          fontFamily: 'Roboto', fontSize: 15, fontWeight: FontWeight.w800)),
      foregroundColor: WidgetStatePropertyAll(
          child.filled ? AppColors.bg : AppColors.textPrimary),
      backgroundColor: child.filled
          ? WidgetStatePropertyAll(child.accentColor)
          : const WidgetStatePropertyAll(Color(0xFF142233)),
      side: child.filled
          ? null
          : const WidgetStatePropertyAll(BorderSide(color: Color(0xFF345066))),
      animationDuration: MobileUi.duration(context, 120),
    );
    final label = Text(child.label,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.center);
    return child.filled
        ? FilledButton.icon(
            focusNode: child.focusNode,
            autofocus: child.autofocus,
            onPressed: child.onPressed,
            style: style,
            icon: Icon(child.icon ?? Icons.play_arrow_rounded),
            label: label)
        : OutlinedButton.icon(
            focusNode: child.focusNode,
            autofocus: child.autofocus,
            onPressed: child.onPressed,
            style: style,
            icon: Icon(child.icon ?? Icons.arrow_forward_rounded,
                color: AppColors.accent),
            label: label);
  }

  @override
  Widget build(BuildContext context) => Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) {
          if (focused) hero.onFocusEntered?.call();
        },
        child: LayoutBuilder(builder: (context, constraints) {
          final stacked = constraints.maxWidth < 340 ||
              MediaQuery.textScalerOf(context).scale(14) > 21;
          final poster = Container(
            padding: const EdgeInsets.all(3),
            decoration: BoxDecoration(
              color: const Color(0xFF142639),
              borderRadius: BorderRadius.circular(17),
              border:
                  Border.all(color: AppColors.accent.withValues(alpha: .45)),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(13),
              child: SizedBox(
                  width: 110,
                  height: 165,
                  child: CachedImage(
                      url: hero.posterUrl,
                      artworkRole: ArtworkRole.poster,
                      fit: BoxFit.cover)),
            ),
          );
          final title =
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(hero.title,
                style: const TextStyle(
                    fontSize: 25,
                    height: 1.15,
                    fontWeight: FontWeight.w900,
                    color: AppColors.textPrimary)),
            if (hero.metadata.any((value) => value.trim().isNotEmpty)) ...[
              const SizedBox(height: 14),
              Wrap(spacing: 7, runSpacing: 8, children: [
                for (final value
                    in hero.metadata.where((value) => value.trim().isNotEmpty))
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                    decoration: BoxDecoration(
                        color: const Color(0xFF132638),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: AppColors.accent.withValues(alpha: .16))),
                    child: value.trimLeft().startsWith('★')
                        ? Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.star_rounded,
                                color: AppColors.warning, size: 15),
                            const SizedBox(width: 4),
                            Text(value.replaceFirst('★', '').trim(),
                                style: const TextStyle(
                                    color: Color(0xFFC3D9E8),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600)),
                          ])
                        : Text(value,
                            style: const TextStyle(
                                color: Color(0xFFC3D9E8),
                                fontSize: 12,
                                fontWeight: FontWeight.w600)),
                  ),
              ]),
            ],
          ]);
          return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Stack(children: [
                  Positioned.fill(
                      child: Stack(fit: StackFit.expand, children: [
                    ExcludeSemantics(
                        child: CachedImage(
                            url: hero.backdropUrl,
                            artworkRole: ArtworkRole.backdrop,
                            fit: BoxFit.cover)),
                    const DecoratedBox(
                        decoration: BoxDecoration(
                            gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Color(0x66101B29), AppColors.bg],
                                stops: [0, 1]))),
                  ])),
                  ConstrainedBox(
                      constraints: const BoxConstraints(minHeight: 250),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 64, 20, 0),
                        child: MobileEnter(
                            child: stacked
                                ? Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                        poster,
                                        const SizedBox(height: 20),
                                        title
                                      ])
                                : Row(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                        poster,
                                        const SizedBox(width: 17),
                                        Expanded(child: title)
                                      ])),
                      )),
                ]),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 16),
                  child: LayoutBuilder(builder: (context, actionConstraints) {
                    final twoColumns = actionConstraints.maxWidth >= 560 &&
                        MediaQuery.textScalerOf(context).scale(14) <= 21;
                    final width = actionConstraints.maxWidth;
                    return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Wrap(spacing: 10, runSpacing: 10, children: [
                            for (var index = 0;
                                index < hero.actions.length;
                                index++)
                              SizedBox(
                                  width: index == 0 || !twoColumns
                                      ? width
                                      : (width - 10) / 2,
                                  child: _action(context, hero.actions[index])),
                          ]),
                          if (hero.actionFooter != null) ...[
                            const SizedBox(height: 14),
                            _action(context, hero.actionFooter!),
                          ],
                        ]);
                  }),
                ),
              ]);
        }),
      );
}

/// Static geometry adds definition without shaders, blur or periodic work.
class _DetailFramePainter extends CustomPainter {
  const _DetailFramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = AppColors.accent.withValues(alpha: 0.52)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    const inset = 8.0;
    const length = 20.0;
    for (final corner in [
      const Offset(inset, inset),
      Offset(size.width - inset, inset),
      Offset(inset, size.height - inset),
      Offset(size.width - inset, size.height - inset),
    ]) {
      final dx = corner.dx < size.width / 2 ? length : -length;
      final dy = corner.dy < size.height / 2 ? length : -length;
      canvas.drawLine(corner, corner.translate(dx, 0), paint);
      canvas.drawLine(corner, corner.translate(0, dy), paint);
    }
    paint.color = AppColors.accent.withValues(alpha: 0.13);
    canvas.drawLine(Offset(36, size.height - 1),
        Offset(size.width - 36, size.height - 1), paint);
    for (var i = 0; i < 3; i++) {
      final x = size.width - 52 - i * 10;
      canvas.drawLine(Offset(x, 16), Offset(x + 6, 22), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DetailFramePainter oldDelegate) => false;
}

bool _isTvPressKey(LogicalKeyboardKey key) {
  return key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.space;
}

bool _isTvTraversalKey(LogicalKeyboardKey key) {
  return key == LogicalKeyboardKey.arrowUp ||
      key == LogicalKeyboardKey.arrowDown ||
      key == LogicalKeyboardKey.arrowLeft ||
      key == LogicalKeyboardKey.arrowRight;
}

KeyEventResult _handleTvTraversalKey(
  BuildContext context,
  LogicalKeyboardKey key,
) {
  final direction = switch (key) {
    LogicalKeyboardKey.arrowUp => TraversalDirection.up,
    LogicalKeyboardKey.arrowDown => TraversalDirection.down,
    LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
    LogicalKeyboardKey.arrowRight => TraversalDirection.right,
    _ => null,
  };

  if (direction == null) return KeyEventResult.ignored;
  return FocusScope.of(context).focusInDirection(direction)
      ? KeyEventResult.handled
      : KeyEventResult.ignored;
}

// ─── Shimmer genérico ────────────────────────────────────────────────────────
class ShimmerBox extends StatelessWidget {
  final double width;
  final double height;
  final double radius;

  const ShimmerBox({
    super.key,
    required this.width,
    required this.height,
    this.radius = 12,
  });

  @override
  Widget build(BuildContext context) {
    final lightweight =
        DeviceMode.isLowResourceDevice || DeviceMode.hasTvHardwareHint;
    final placeholder = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(radius),
      ),
    );
    if (lightweight) {
      return RepaintBoundary(child: placeholder);
    }
    return RepaintBoundary(
      child: Shimmer.fromColors(
        baseColor: AppColors.card,
        highlightColor: AppColors.cardHover,
        child: placeholder,
      ),
    );
  }
}

// ─── Grid shimmer ─────────────────────────────────────────────────────────────
class ContentGridShimmer extends StatelessWidget {
  final int crossAxisCount;

  const ContentGridShimmer({super.key, this.crossAxisCount = 3});

  int _responsiveCols(double width) {
    if (width >= 1500) return 10;
    if (width >= 1200) return 8;
    if (width >= 900) return 7;
    if (width >= 700) return 6;
    if (width >= 480) return 4;
    return 3;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (_, constraints) {
        final cols = _responsiveCols(constraints.maxWidth);
        return GridView.builder(
          padding: const EdgeInsets.all(10),
          cacheExtent:
              DeviceMode.isLowResourceDevice || DeviceMode.hasTvHardwareHint
                  ? 120
                  : 360,
          addAutomaticKeepAlives: false,
          addRepaintBoundaries: true,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            childAspectRatio: constraints.maxWidth > 900 ? 0.78 : 0.72,
          ),
          itemCount: 12,
          itemBuilder: (_, __) =>
              const ShimmerBox(width: double.infinity, height: double.infinity),
        );
      },
    );
  }
}

class ContentRefreshOverlay extends StatelessWidget {
  final String message;

  const ContentRefreshOverlay({super.key, required this.message});

  @override
  Widget build(BuildContext context) => Positioned(
        top: 0,
        left: 0,
        right: 0,
        child: IgnorePointer(
            child: Semantics(
          liveRegion: true,
          label: message,
          child: const LinearProgressIndicator(
              minHeight: 3,
              backgroundColor: Colors.transparent,
              color: AppColors.accent),
        )),
      );
}

// ─── Imagen con caché ─────────────────────────────────────────────────────────
class CachedImage extends StatelessWidget {
  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget? placeholder;
  final BorderRadius? borderRadius;
  final bool liveLogo;
  final bool thumbnail;
  final ArtworkRole artworkRole;

  const CachedImage({
    super.key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.placeholder,
    this.borderRadius,
    this.liveLogo = false,
    this.thumbnail = false,
    this.artworkRole = ArtworkRole.thumbnail,
  });

  @override
  Widget build(BuildContext context) {
    if (url.trim().isEmpty) return _buildResolved(context, 240);
    if (width != null && width!.isFinite && width! > 0) {
      return _buildResolved(context, width!);
    }
    return LayoutBuilder(builder: (context, constraints) {
      final logicalWidth =
          constraints.hasBoundedWidth && constraints.maxWidth > 0
              ? constraints.maxWidth
              : 240.0;
      return _buildResolved(context, logicalWidth);
    });
  }

  Widget _buildResolved(BuildContext context, double logicalWidth) {
    final imageUrl = thumbnail
        ? NexoImageCacheManager.thumbnailUrl(url)
        : NexoImageCacheManager.normalizeUrl(url);
    final isSvg = _isSvgUrl(imageUrl);
    final lowResource = DeviceMode.isLowResourceDevice;
    final lightweightPlaceholder = lowResource || DeviceMode.hasTvHardwareHint;
    final memoryWidth = artworkDecodeWidth(
      logicalWidth: logicalWidth,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      role: artworkRole,
      lowResource: lowResource,
      liveLogo: liveLogo,
    );
    final img = imageUrl.isNotEmpty
        ? (isSvg
            ? SvgPicture.network(
                imageUrl,
                width: width,
                height: height,
                fit: fit,
                placeholderBuilder: (_) => placeholder ?? _loading(),
              )
            : thumbnail && !kIsWeb
                ? _VisibleThumbnail(
                    url: imageUrl,
                    width: width,
                    height: height,
                    fit: fit,
                    memoryWidth: memoryWidth,
                    memoryHeight: null,
                    filterQuality:
                        lowResource ? FilterQuality.low : FilterQuality.medium,
                    placeholder:
                        placeholder ?? Container(color: AppColors.card),
                    fallback: _fallback(),
                  )
                : CachedNetworkImage(
                    imageUrl: imageUrl,
                    cacheManager: NexoImageCacheManager.instance,
                    width: width,
                    height: height,
                    fit: fit,
                    // Límite de caché en memoria reducido para TVs con menos RAM
                    memCacheWidth: memoryWidth,
                    memCacheHeight: null,
                    // Thumbnail URLs are already small. Avoiding an additional
                    // disk resize prevents many simultaneous JPEG re-encodes.
                    filterQuality:
                        lowResource ? FilterQuality.low : FilterQuality.medium,
                    fadeInDuration: lightweightPlaceholder
                        ? Duration.zero
                        : const Duration(milliseconds: 120),
                    placeholder: (_, __) =>
                        placeholder ??
                        (lightweightPlaceholder
                            ? Container(color: AppColors.card)
                            : Shimmer.fromColors(
                                baseColor: AppColors.card,
                                highlightColor: AppColors.cardHover,
                                child: Container(color: AppColors.card),
                              )),
                    errorWidget: (_, __, ___) => _fallback(),
                  ))
        : _fallback();

    if (borderRadius != null) {
      return ClipRRect(borderRadius: borderRadius!, child: img);
    }
    return img;
  }

  bool _isSvgUrl(String value) {
    final lower = value.toLowerCase();
    final uri = Uri.tryParse(value);
    final path = uri?.path.toLowerCase() ?? lower;
    return path.endsWith('.svg') || lower.contains('image/svg');
  }

  Widget _loading() => Shimmer.fromColors(
        baseColor: AppColors.card,
        highlightColor: AppColors.cardHover,
        child: Container(color: AppColors.card),
      );

  Widget _fallback() => Container(
        color: AppColors.card,
        child: const Center(
          child:
              Icon(Icons.movie_outlined, color: AppColors.textHint, size: 32),
        ),
      );
}

class _VisibleThumbnail extends StatefulWidget {
  const _VisibleThumbnail({
    required this.url,
    required this.width,
    required this.height,
    required this.fit,
    required this.memoryWidth,
    required this.memoryHeight,
    required this.filterQuality,
    required this.placeholder,
    required this.fallback,
  });
  final String url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final int memoryWidth;
  final int? memoryHeight;
  final FilterQuality filterQuality;
  final Widget placeholder;
  final Widget fallback;

  @override
  State<_VisibleThumbnail> createState() => _VisibleThumbnailState();
}

class _VisibleThumbnailState extends State<_VisibleThumbnail> {
  late ArtworkLease _lease;

  @override
  void initState() {
    super.initState();
    _lease = NexoImageCacheManager.visibleArtwork.acquire(widget.url);
  }

  @override
  void didUpdateWidget(covariant _VisibleThumbnail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.url != oldWidget.url) {
      _lease.release();
      _lease = NexoImageCacheManager.visibleArtwork.acquire(widget.url);
    }
  }

  @override
  void dispose() {
    _lease.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<FileInfo?>(
        key: ValueKey(widget.url),
        future: _lease.result,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return widget.placeholder;
          }
          final info = snapshot.data;
          if (info == null) return widget.fallback;
          return Image.file(
            info.file,
            width: widget.width,
            height: widget.height,
            fit: widget.fit,
            cacheWidth: widget.memoryWidth,
            cacheHeight: widget.memoryHeight,
            filterQuality: widget.filterQuality,
            errorBuilder: (_, __, ___) => widget.fallback,
          );
        },
      );
}

// ─── Badge LIVE ───────────────────────────────────────────────────────────────
class LiveBadge extends StatefulWidget {
  final bool animate;
  const LiveBadge({super.key, this.animate = true});

  @override
  State<LiveBadge> createState() => _LiveBadgeState();
}

class _LiveBadgeState extends State<LiveBadge>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  Animation<double>? _anim;

  @override
  void didUpdateWidget(covariant LiveBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.animate && oldWidget.animate) {
      _controller?.dispose();
      _controller = null;
      _anim = null;
    }
  }

  @override
  void initState() {
    super.initState();
    // Do not run one animation controller per visible live channel on TVs.
    // A 12-column grid can otherwise repaint dozens of badges continuously,
    // competing with image decode, focus movement and video startup.
    if (widget.animate &&
        !DeviceMode.hasTvHardwareHint &&
        !DeviceMode.isLowResourceDevice) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 900),
      )..repeat(reverse: true);
      _anim = Tween(begin: 0.3, end: 1.0).animate(_controller!);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animation = _anim;
    if (animation == null) {
      return RepaintBoundary(child: _badge(1.0));
    }
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: animation,
        builder: (_, __) => _badge(animation.value),
      ),
    );
  }

  Widget _badge(double opacity) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: AppColors.live.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: AppColors.live.withValues(alpha: 0.5),
            width: 0.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(
                color: AppColors.live.withValues(alpha: opacity),
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
            Text(
              'LIVE',
              style: TextStyle(
                color: AppColors.live.withValues(alpha: opacity),
                fontSize: 10,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
              ),
            ),
          ],
        ),
      );
}

// ─── Barra de búsqueda ────────────────────────────────────────────────────────
class SearchBar2 extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hint;
  final VoidCallback? onClear;

  const SearchBar2({
    super.key,
    required this.controller,
    this.focusNode,
    required this.hint,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    if (MobileUi.isActive(context)) {
      return MobileEnter(
          child: MobileSearchField(
              controller: controller,
              focusNode: focusNode,
              hint: hint,
              onClear: onClear));
    }
    if (!PlatformUi.isDesktop && DeviceMode.isTv(context)) {
      return TvFocusableAction(
        focusNode: focusNode,
        autofocus: true,
        onPressed: () => _editSearch(context),
        builder: (context, focused) {
          final hasValue = controller.text.trim().isNotEmpty;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            transform: Matrix4.identity()
              ..scaleByDouble(
                focused ? 1.03 : 1.0,
                focused ? 1.03 : 1.0,
                focused ? 1.03 : 1.0,
                1,
              ),
            transformAlignment: Alignment.center,
            height: (MediaQuery.textScalerOf(context).scale(14) * 1.4 + 24)
                .clamp(50.0, 84.0),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              color: focused ? AppColors.accentBg : AppColors.card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: focused ? AppColors.accent : AppColors.border,
                width: focused ? 2.4 : 0.5,
              ),
              boxShadow: focused
                  ? [
                      BoxShadow(
                        color: AppColors.accent.withValues(alpha: 0.34),
                        blurRadius: 14,
                        spreadRadius: 1,
                      ),
                    ]
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.12),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
            ),
            child: Row(
              children: [
                const Icon(Icons.search, color: AppColors.textHint, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    hasValue ? controller.text : hint,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color:
                          hasValue ? AppColors.textPrimary : AppColors.textHint,
                      fontSize: 14,
                      fontWeight: hasValue ? FontWeight.w500 : FontWeight.w400,
                    ),
                  ),
                ),
                if (hasValue) ...[
                  const SizedBox(width: 8),
                  const Icon(Icons.clear, color: AppColors.textHint, size: 16),
                ],
              ],
            ),
          );
        },
      );
    }

    return Container(
      height: (MediaQuery.textScalerOf(context).scale(14) * 1.4 + 24)
          .clamp(46.0, 84.0),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border, width: 0.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: TextField(
        controller: controller,
        focusNode: focusNode,
        style: const TextStyle(color: AppColors.textPrimary, fontSize: 14),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(color: AppColors.textHint, fontSize: 14),
          prefixIcon: const Icon(
            Icons.search,
            color: AppColors.textHint,
            size: 18,
          ),
          suffixIcon: ValueListenableBuilder(
            valueListenable: controller,
            builder: (_, value, __) => value.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(
                      Icons.clear,
                      color: AppColors.textHint,
                      size: 16,
                    ),
                    onPressed: () {
                      controller.clear();
                      onClear?.call();
                    },
                  )
                : const SizedBox.shrink(),
          ),
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          isDense: true,
        ),
      ),
    );
  }

  Future<void> _editSearch(BuildContext context) async {
    final result = await showTvKeyboardDialog(
      context,
      title: 'Buscar',
      initialValue: controller.text,
      hint: hint,
      keyboardType: TvKeyboardType.search,
    );

    if (result == null) return;
    controller.text = result.trim();
    if (controller.text.isEmpty) {
      onClear?.call();
    }
  }
}

class SafeBackButton extends StatefulWidget {
  final Color? color;

  const SafeBackButton({super.key, this.color});

  @override
  State<SafeBackButton> createState() => _SafeBackButtonState();
}

class _SafeBackButtonState extends State<SafeBackButton> {
  DateTime? _lastBackAt;

  void _handleBack() {
    final now = DateTime.now();
    if (_lastBackAt != null &&
        now.difference(_lastBackAt!) < const Duration(milliseconds: 320)) {
      return;
    }
    _lastBackAt = now;
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: 'Atrás',
      icon: const BackButtonIcon(),
      style: topNavigationButtonStyle(foreground: widget.color),
      onPressed: _handleBack,
    );
  }
}

// Static TV surfaces do not allocate an animation controller/ticker. Desktop
// and mobile retain their existing implicit focus transition.
Widget _catalogFocusSurface({
  required bool staticTv,
  required Duration duration,
  required Matrix4 transform,
  required Decoration decoration,
  EdgeInsetsGeometry? padding,
  required Widget child,
}) =>
    staticTv
        ? Container(
            transform: transform,
            transformAlignment: Alignment.center,
            padding: padding,
            decoration: decoration,
            child: child)
        : AnimatedContainer(
            duration: duration,
            transform: transform,
            transformAlignment: Alignment.center,
            padding: padding,
            decoration: decoration,
            child: child);

// ─── Chip de categoría ────────────────────────────────────────────────────────
class CategoryChip extends StatefulWidget {
  final String label;
  final int? count;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;

  const CategoryChip({
    super.key,
    required this.label,
    this.count,
    required this.selected,
    this.autofocus = false,
    required this.onTap,
  });

  @override
  State<CategoryChip> createState() => _CategoryChipState();
}

class _CategoryChipState extends State<CategoryChip> {
  bool _focused = false;
  final _focusNode = FocusNode();

  @override
  void didUpdateWidget(covariant CategoryChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!PlatformUi.isDesktop &&
        DeviceMode.isTv(context) &&
        widget.selected &&
        !oldWidget.selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusNode.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _select() {
    _focusNode.requestFocus();
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final isTv = !PlatformUi.isDesktop && DeviceMode.isTv(context);
    final mobile = MobileUi.isActive(context);
    final motion = isTv ? TvMotionSpec.of(context) : null;
    final scale =
        _focused ? (motion?.focusScale ?? (mobile ? 1.0 : 1.03)) : 1.0;
    return Focus(
      focusNode: _focusNode,
      autofocus: widget.autofocus,
      onFocusChange: (v) => setState(() => _focused = v),
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (_isTvPressKey(key)) {
          _select();
          return KeyEventResult.handled;
        }
        if (_isTvTraversalKey(key)) {
          return _handleTvTraversalKey(context, key);
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: _select,
        child: _catalogFocusSurface(
          staticTv: (isTv && !motion!.animate) ||
              (mobile && !MobileUi.motionAllowed(context)),
          duration: motion?.duration ??
              (mobile
                  ? MobileUi.duration(context, 110)
                  : const Duration(milliseconds: 90)),
          transform: Matrix4.identity()..scaleByDouble(scale, scale, scale, 1),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: mobile && widget.selected
                ? AppColors.accent
                : _focused || widget.selected
                    ? AppColors.accentBg
                    : AppColors.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _focused
                  ? AppColors.accent
                  : widget.selected
                      ? AppColors.accent
                      : AppColors.border,
              width: _focused ? 2.2 : (widget.selected ? 1.2 : 0.5),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                widget.label,
                style: TextStyle(
                  color: mobile && widget.selected
                      ? AppColors.bg
                      : _focused || widget.selected
                          ? AppColors.accent
                          : AppColors.textSecondary,
                  fontSize: 14,
                  fontWeight: _focused || widget.selected
                      ? FontWeight.w800
                      : FontWeight.w400,
                ),
              ),
              if (widget.count != null) ...[
                const SizedBox(width: 7),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: (_focused || widget.selected)
                        ? AppColors.accent
                        : AppColors.surface,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: (_focused || widget.selected)
                          ? AppColors.accent
                          : AppColors.border,
                      width: 0.5,
                    ),
                  ),
                  child: Text(
                    '${widget.count}',
                    style: TextStyle(
                      color: (_focused || widget.selected)
                          ? Colors.black
                          : AppColors.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

// ─── Barra de categorías ──────────────────────────────────────────────────────
class CategoryBarOption {
  final String id;
  final String label;
  final int? count;
  final bool beforeAll;

  const CategoryBarOption({
    required this.id,
    required this.label,
    this.count,
    this.beforeAll = false,
  });
}

class CategoryBar extends StatelessWidget {
  final List categories;
  final String? selectedCategoryId;
  final ValueChanged<String?> onSelected;
  final List<CategoryBarOption> leadingOptions;
  final Map<String, int> categoryCounts;
  final int? totalCount;

  const CategoryBar({
    super.key,
    required this.categories,
    required this.selectedCategoryId,
    required this.onSelected,
    this.leadingOptions = const [],
    this.categoryCounts = const {},
    this.totalCount,
  });

  @override
  Widget build(BuildContext context) {
    Widget optionChip(CategoryBarOption option) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: CategoryChip(
            label: option.label,
            count: option.count,
            selected: selectedCategoryId == option.id,
            autofocus: selectedCategoryId == option.id,
            onTap: () => onSelected(option.id),
          ),
        );
    return SizedBox(
      height: (MediaQuery.textScalerOf(context).scale(14) * 1.25 + 32)
          .clamp(50.0, 84.0),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        children: [
          ...leadingOptions.where((option) => option.beforeAll).map(optionChip),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: CategoryChip(
              label: 'Todo',
              count: totalCount,
              selected: selectedCategoryId == null,
              autofocus: selectedCategoryId == null,
              onTap: () => onSelected(null),
            ),
          ),
          ...leadingOptions
              .where((option) => !option.beforeAll)
              .map(optionChip),
          ...categories.map((cat) {
            final id = '${cat["category_id"]}';
            final name = cat['category_name']?.toString() ?? 'Categor\u00eda';
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: CategoryChip(
                label: name,
                count: categoryCounts[id],
                selected: selectedCategoryId == id,
                onTap: () => onSelected(id),
              ),
            );
          }),
        ],
      ),
    );
  }
}

// ─── Tarjeta de contenido (grid) ─────────────────────────────────────────────
double _catalogCardDetailsHeight(BuildContext context,
    {required bool isLive, required bool hasMetadata}) {
  final scaler = MediaQuery.textScalerOf(context);
  if (isLive) {
    return (scaler.scale(12) * 2.5 + 14).clamp(48.0, double.infinity);
  }
  final height =
      scaler.scale(14) * 2.5 + (hasMetadata ? scaler.scale(12) * 1.2 : 0) + 24;
  return height.clamp(hasMetadata ? 82.0 : 64.0, double.infinity);
}

class ContentCard extends StatefulWidget {
  final String title;
  final String imageUrl;
  final bool isLive;
  final bool isFavorite;
  final String? badge;
  final String? year;
  final double? rating;
  final String? subtitle;
  final double? progressValue;
  final bool autofocus;
  final bool containArtwork;
  final bool autoReveal;
  final ValueChanged<bool>? onFocusChanged;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const ContentCard({
    super.key,
    required this.title,
    required this.imageUrl,
    this.isLive = false,
    this.isFavorite = false,
    this.badge,
    this.year,
    this.rating,
    this.subtitle,
    this.progressValue,
    this.autofocus = false,
    this.containArtwork = false,
    this.autoReveal = true,
    this.onFocusChanged,
    required this.onTap,
    this.onLongPress,
  });

  @override
  State<ContentCard> createState() => _ContentCardState();
}

class _ContentCardState extends State<ContentCard> {
  bool _focused = false;
  bool _hovered = false;
  static const Duration _tvLongPressDelay = Duration(milliseconds: 420);
  Timer? _tvPressTimer;
  LogicalKeyboardKey? _pendingTvPressKey;
  bool _tvLongPressTriggered = false;
  DateTime? _lastPrimaryActionAt;

  void _triggerPrimaryAction() {
    final now = DateTime.now();
    if (_lastPrimaryActionAt != null &&
        now.difference(_lastPrimaryActionAt!) <
            const Duration(milliseconds: 250)) {
      return;
    }
    _lastPrimaryActionAt = now;
    widget.onTap();
  }

  Widget _buildArtwork(double mediaRadius) {
    if (widget.imageUrl.trim().isEmpty) {
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(mediaRadius)),
          gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                AppColors.gradient2.withValues(alpha: 0.35),
                AppColors.surface,
                AppColors.accent.withValues(alpha: 0.12)
              ]),
        ),
        child: Center(
            child: Icon(
                widget.isLive
                    ? Icons.live_tv_rounded
                    : Icons.movie_filter_outlined,
                color: AppColors.accent.withValues(alpha: 0.48),
                size: 44)),
      );
    }
    // Acquire the visible loader immediately: memory/disk hits must not wait
    // behind a UI timer. The loader alone defers network after a cache miss,
    // and its lease cancels when this lazy card is recycled.
    return CachedImage(
      url: widget.imageUrl,
      liveLogo: widget.isLive,
      thumbnail: true,
      fit: widget.isLive || widget.containArtwork
          ? BoxFit.contain
          : BoxFit.cover,
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(mediaRadius),
      ),
    );
  }

  void _cancelTvPressState() {
    _tvPressTimer?.cancel();
    _tvPressTimer = null;
    _pendingTvPressKey = null;
    _tvLongPressTriggered = false;
  }

  void _triggerTvLongPress() {
    if (_tvLongPressTriggered || widget.onLongPress == null) return;
    _tvLongPressTriggered = true;
    widget.onLongPress!.call();
  }

  KeyEventResult _handleTvPressEvent(LogicalKeyboardKey key, KeyEvent event) {
    if (widget.onLongPress == null) {
      if (event is KeyDownEvent) {
        _triggerPrimaryAction();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (event is KeyDownEvent) {
      if (_pendingTvPressKey == key) {
        return KeyEventResult.handled;
      }
      _pendingTvPressKey = key;
      _tvLongPressTriggered = false;
      _tvPressTimer?.cancel();
      _tvPressTimer = Timer(_tvLongPressDelay, _triggerTvLongPress);
      return KeyEventResult.handled;
    }

    if (event is KeyRepeatEvent) {
      if (_pendingTvPressKey == key) {
        _tvPressTimer?.cancel();
        _triggerTvLongPress();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (event is KeyUpEvent) {
      if (_pendingTvPressKey != key) return KeyEventResult.ignored;
      final shouldOpen = !_tvLongPressTriggered;
      _cancelTvPressState();
      if (shouldOpen) {
        _triggerPrimaryAction();
      }
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final desktop = PlatformUi.isDesktop;
    final isTv = !desktop && DeviceMode.isTv(context);
    final mobile = MobileUi.isActive(context);
    final highlighted = _focused || (desktop && _hovered);
    final lightweight = DeviceMode.isLowResourceDevice || isTv;
    final motion = isTv ? TvMotionSpec.of(context) : null;
    final scale = highlighted
        ? (motion?.focusScale ??
            (desktop
                ? 1.018
                : mobile
                    ? 1.0
                    : 1.03))
        : 1.0;
    final cardRadius = mobile ? 18.0 : 14.0;
    final mediaRadius = mobile ? 16.0 : 12.0;
    final hasMetadata = (widget.year?.isNotEmpty ?? false) ||
        (widget.subtitle?.isNotEmpty ?? false);
    final detailsHeight = _catalogCardDetailsHeight(context,
        isLive: widget.isLive, hasMetadata: hasMetadata);
    final rating = widget.rating;
    final ratingLabel = rating == null
        ? null
        : rating == rating.roundToDouble()
            ? rating.toInt().toString()
            : rating.toStringAsFixed(1);
    final metadata = [
      if (widget.year?.isNotEmpty ?? false) widget.year!,
      if (widget.subtitle?.isNotEmpty ?? false) widget.subtitle!,
    ].join(' · ');

    final card = Focus(
      autofocus: widget.autofocus,
      onFocusChange: (v) {
        if (mounted) setState(() => _focused = v);
        if (!v) {
          _cancelTvPressState();
        }
        widget.onFocusChanged?.call(v);
        if (v && widget.autoReveal) {
          ensureTvFocusVisible(context);
        }
      },
      onKeyEvent: (_, event) {
        final key = event.logicalKey;
        if (widget.onLongPress != null &&
            event is KeyDownEvent &&
            (key == LogicalKeyboardKey.contextMenu ||
                key == LogicalKeyboardKey.info ||
                key == LogicalKeyboardKey.keyF)) {
          widget.onLongPress!.call();
          return KeyEventResult.handled;
        }
        if (_isTvPressKey(key)) {
          return _handleTvPressEvent(key, event);
        }
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (_isTvTraversalKey(key)) {
          return _handleTvTraversalKey(context, key);
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: _triggerPrimaryAction,
        onLongPress: widget.onLongPress,
        onSecondaryTap: widget.onLongPress,
        child: Semantics(
          button: true,
          label: [
            widget.title,
            if (metadata.isNotEmpty) metadata,
            if (ratingLabel != null) 'Puntuación $ratingLabel de 10',
            if (widget.isFavorite) 'Favorito'
          ].join(', '),
          excludeSemantics: true,
          child: _catalogFocusSurface(
            staticTv: (isTv && !motion!.animate) ||
                (mobile && !MobileUi.motionAllowed(context)),
            duration: motion?.duration ??
                (mobile
                    ? MobileUi.duration(context, 110)
                    : desktop && !desktopMotionAllowed(context)
                        ? Duration.zero
                        : Duration(
                            milliseconds: desktop
                                ? 170
                                : lightweight
                                    ? 60
                                    : 110)),
            transform: Matrix4.identity()
              ..scaleByDouble(scale, scale, scale, 1),
            decoration: BoxDecoration(
              color: highlighted ? AppColors.accentBg : AppColors.surface,
              gradient: mobile
                  ? const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xFF152435), Color(0xFF0D1622)])
                  : null,
              borderRadius: BorderRadius.circular(cardRadius),
              border: Border.all(
                  color: highlighted ? AppColors.accent : AppColors.border,
                  width: mobile ? 1.0 : 2),
            ),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                      child: Stack(fit: StackFit.expand, children: [
                    _buildArtwork(mediaRadius),
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      height: 52,
                      child: IgnorePointer(
                          child: DecoratedBox(
                              decoration: BoxDecoration(
                        gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.transparent,
                              Colors.black.withValues(alpha: 0.7)
                            ]),
                      ))),
                    ),
                    if (widget.isLive)
                      Positioned(
                          top: 8, left: 8, child: LiveBadge(animate: !mobile)),
                    if (!widget.isLive && ratingLabel != null)
                      Positioned(
                        top: 8,
                        left: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 5),
                          decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.82),
                              borderRadius: BorderRadius.circular(8)),
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            const Icon(Icons.star_rounded,
                                color: Color(0xFFFFD54A), size: 16),
                            const SizedBox(width: 3),
                            Text(ratingLabel,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800)),
                          ]),
                        ),
                      ),
                    if (widget.badge != null && !widget.isLive)
                      Positioned(
                        bottom: 10,
                        left: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                              color: AppColors.accent,
                              borderRadius: BorderRadius.circular(7)),
                          child: Text(widget.badge!,
                              style: const TextStyle(
                                  color: Colors.black,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800)),
                        ),
                      ),
                    if (highlighted && !widget.isLive)
                      Center(
                          child: Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.78),
                            shape: BoxShape.circle,
                            border:
                                Border.all(color: AppColors.accent, width: 2)),
                        child: const Icon(Icons.play_arrow_rounded,
                            color: AppColors.accent, size: 30),
                      )),
                    if (widget.isFavorite ||
                        (widget.onLongPress != null && highlighted))
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                              color: widget.isFavorite
                                  ? const Color(0xFFFFD54A)
                                  : Colors.black.withValues(alpha: 0.78),
                              shape: BoxShape.circle),
                          child: Icon(
                              widget.isFavorite
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              size: 18,
                              color: widget.isFavorite
                                  ? Colors.black
                                  : Colors.white),
                        ),
                      ),
                    if (widget.progressValue != null &&
                        widget.progressValue! > 0)
                      Positioned(
                        bottom: 0,
                        left: 0,
                        right: 0,
                        child: LinearProgressIndicator(
                          value: widget.progressValue!.clamp(0.0, 1.0),
                          minHeight: 4,
                          backgroundColor: Colors.white24,
                          valueColor:
                              const AlwaysStoppedAnimation(AppColors.accent),
                        ),
                      ),
                  ])),
                  SizedBox(
                      height: detailsHeight,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                            10, widget.isLive ? 7 : 9, 10, 8),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                  child: Align(
                                alignment: Alignment.topLeft,
                                child: Text(widget.title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: AppColors.textPrimary,
                                        fontSize: widget.isLive ? 12 : 14,
                                        fontWeight: _focused
                                            ? FontWeight.w800
                                            : FontWeight.w600,
                                        height: 1.25)),
                              )),
                              if (!widget.isLive && metadata.isNotEmpty) ...[
                                const SizedBox(height: 5),
                                Text(metadata,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: AppColors.textSecondary,
                                        fontSize: 12,
                                        height: 1.2)),
                              ],
                            ]),
                      )),
                ]),
          ),
        ),
      ),
    );
    return desktop
        ? MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hovered = true),
            onExit: (_) => setState(() => _hovered = false),
            child: card)
        : card;
  }

  @override
  void dispose() {
    _cancelTvPressState();
    super.dispose();
  }
}

// ─── Grid de contenido responsive ────────────────────────────────────────────
class CatalogCardMetadata {
  final String? year;
  final double? rating;
  final String? detail;

  const CatalogCardMetadata({this.year, this.rating, this.detail});
}

/// Uses catalog fields already downloaded; opening a grid never fetches detail
/// endpoints just to decorate cards.
CatalogCardMetadata catalogCardMetadata(Map item, {String? contentLabel}) {
  String? year;
  for (final key in ['year', 'releaseDate', 'releasedate', 'release_date']) {
    final match =
        RegExp(r'\b(?:19|20)\d{2}\b').firstMatch('${item[key] ?? ''}');
    if (match != null) {
      year = match[0];
      break;
    }
  }
  var rating = double.tryParse('${item['rating'] ?? ''}'.replaceAll(',', '.'));
  if (rating == null || !rating.isFinite || rating <= 0 || rating > 10) {
    final five = double.tryParse('${item['rating_5based'] ?? ''}');
    rating = five != null && five.isFinite && five > 0 && five <= 5
        ? five * 2
        : null;
  }
  final episodeCount =
      int.tryParse('${item['episode_count'] ?? item['num_episodes'] ?? ''}');
  final genre = '${item['genre'] ?? ''}'.trim();
  return CatalogCardMetadata(
    year: year,
    rating: rating,
    detail: episodeCount != null && episodeCount > 0
        ? '$episodeCount episodios'
        : genre.isNotEmpty
            ? genre.split(RegExp(r'[,/]')).first.trim()
            : contentLabel,
  );
}

class CatalogResultsBar extends StatelessWidget {
  final String label;
  final int count;
  final String noun;

  const CatalogResultsBar(
      {super.key,
      required this.label,
      required this.count,
      required this.noun});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Row(children: [
          Container(
              width: 3,
              height: 20,
              decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 10),
          Expanded(
              child: Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w700))),
          const SizedBox(width: 12),
          Text('$count $noun',
              style: const TextStyle(
                  color: AppColors.textSecondary, fontSize: 13)),
        ]),
      );
}

class ContentGrid extends StatefulWidget {
  final List items;
  final String titleKey;
  final String imageKey;
  final bool isLive;
  final Map<String, double>? progressMap;
  final Set<String> favoriteIds;
  final String? contentLabel;
  final VoidCallback? onResetFilters;
  final void Function(dynamic item) onTap;
  final void Function(dynamic item)? onLongPress;

  const ContentGrid({
    super.key,
    required this.items,
    required this.titleKey,
    required this.imageKey,
    this.isLive = false,
    this.progressMap,
    this.favoriteIds = const {},
    this.contentLabel,
    this.onResetFilters,
    required this.onTap,
    this.onLongPress,
  });

  @override
  State<ContentGrid> createState() => _ContentGridState();

  int _crossAxisCount(double width, {required bool tvDense}) {
    if (tvDense) {
      if (isLive) {
        if (width >= 1500) return 10;
        if (width >= 1200) return 9;
        if (width >= 950) return 8;
        if (width >= 700) return 6;
        return 4;
      }
      if (width >= 1500) return 8;
      if (width >= 1200) return 7;
      if (width >= 950) return 6;
      if (width >= 700) return 5;
      return 4;
    }
    if (isLive && width < 700) return width >= 500 ? 4 : 3;
    if (width >= 1500) return 8;
    if (width >= 1200) return 7;
    if (width >= 950) return 6;
    if (width >= 480) return 4;
    return width >= 360 ? 3 : 2;
  }

  double _childAspect(double width, {required bool tvDense}) {
    if (tvDense) {
      if (isLive) return width >= 700 ? 1.18 : 1.08;
      if (width >= 1200) return 0.78;
      if (width >= 700) return 0.74;
      return 0.70;
    }
    if (isLive && width < 700) {
      return width >= 430 ? 1.08 : 1.02;
    }
    if (width >= 1200) return 0.80;
    if (width >= 700) return 0.75;
    if (width >= 430) return 0.78;
    if (width >= 360) return 0.86;
    return 0.78;
  }

  String _imageUrlForItem(dynamic item) {
    if (item is! Map) return '';
    final preferred = item[imageKey]?.toString().trim() ?? '';
    if (preferred.isNotEmpty) return preferred;
    const fallbackKeys = [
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
    for (final key in fallbackKeys) {
      final value = item[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  Widget _buildGrid(
    BuildContext context,
    ScrollController controller, {
    required FocusTraversalPolicy tvTraversalPolicy,
    required void Function(int, double, double) onTvRowFocus,
  }) {
    if (items.isEmpty) {
      return Center(
        child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                        color: AppColors.accentBg,
                        borderRadius: BorderRadius.circular(22)),
                    child: const Icon(Icons.search_off_rounded,
                        color: AppColors.accent, size: 38)),
                const SizedBox(height: 18),
                const Text(
                  'Sin resultados',
                  style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 20,
                      fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                const Text(
                    'Prueba otro título o elige una categoría diferente.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: AppColors.textSecondary, fontSize: 15)),
                if (onResetFilters != null) ...[
                  const SizedBox(height: 20),
                  SizedBox(
                      width: 230,
                      child: TvFocusButton(
                          onPressed: onResetFilters,
                          label: 'Ver todo el catálogo',
                          icon: Icons.grid_view_rounded)),
                ],
              ],
            )),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final tvDense = !PlatformUi.isDesktop && DeviceMode.isTv(context);
        var cols = _crossAxisCount(
          constraints.maxWidth,
          tvDense: tvDense,
        );
        final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
        if (textScale > 1.25) cols = (cols / textScale).floor().clamp(1, cols);
        final spacing = tvDense ? 14.0 : 12.0;
        final padding = tvDense ? 16.0 : 12.0;
        final itemWidth =
            (constraints.maxWidth - padding * 2 - spacing * (cols - 1)) / cols;
        final detailsHeight = _catalogCardDetailsHeight(context,
            isLive: isLive, hasMetadata: !isLive);
        final naturalExtent = isLive
            ? (itemWidth / _childAspect(constraints.maxWidth, tvDense: tvDense))
                .clamp(detailsHeight + 52, double.infinity)
            : (itemWidth - 4) * 1.5 + detailsHeight + 4;
        var cardExtent = naturalExtent;
        if (!isLive && constraints.maxHeight.isFinite) {
          if (tvDense && constraints.maxHeight >= detailsHeight + 110) {
            // Keep a complete focused row with a real glimpse of its neighbors.
            final maximum = (constraints.maxHeight * 0.72)
                .clamp(detailsHeight + 72, double.infinity);
            cardExtent = naturalExtent.clamp(0.0, maximum);
          } else if (!tvDense &&
              constraints.maxWidth >= 950 &&
              constraints.maxHeight >= detailsHeight * 2 + 140) {
            final twoRows = (constraints.maxHeight - 24 - spacing) / 2;
            cardExtent = naturalExtent.clamp(0.0, twoRows);
          }
        }
        final containArtwork = !isLive && cardExtent < naturalExtent - 1;

        final grid = GridView.builder(
          controller: controller,
          padding: EdgeInsets.fromLTRB(padding, 4, padding, 20),
          // FIX: primary:false evita conflicto de scroll con el Focus del D-pad
          primary: false,
          // FIX: ClampingScrollPhysics evita que el scroll "robe" los eventos
          // de navegación del D-pad antes de que Focus los procese
          physics: const ClampingScrollPhysics(),
          cacheExtent: DeviceMode.isLowResourceDevice
              ? 96
              : DeviceMode.hasTvHardwareHint
                  ? 144
                  : 220,
          addAutomaticKeepAlives: false,
          addRepaintBoundaries: true,
          itemCount: items.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: spacing,
            mainAxisSpacing: spacing,
            childAspectRatio: _childAspect(
              constraints.maxWidth,
              tvDense: tvDense,
            ),
            mainAxisExtent: cardExtent,
          ),
          itemBuilder: (_, index) {
            final item = items[index];
            final id =
                (item['stream_id'] ?? item['series_id'] ?? '').toString();
            final metadata = isLive || item is! Map
                ? const CatalogCardMetadata()
                : catalogCardMetadata(item,
                    contentLabel: contentLabel ??
                        (imageKey == 'cover' ? 'Serie' : 'Película'));

            return ContentCard(
              containArtwork: containArtwork,
              autoReveal: !tvDense,
              onFocusChanged: (focused) {
                if (focused && tvDense) {
                  onTvRowFocus(index ~/ cols, cardExtent + spacing, cardExtent);
                }
              },
              title: item[titleKey]?.toString() ?? 'Sin t\u00edtulo',
              imageUrl: _imageUrlForItem(item),
              year: metadata.year,
              rating: metadata.rating,
              subtitle: metadata.detail,
              isLive: isLive,
              isFavorite: favoriteIds.contains(id),
              progressValue: progressMap?[id],
              // Solo la primera card tiene autofocus al cargar la pantalla
              autofocus: index == 0,
              onTap: () => onTap(item),
              onLongPress:
                  onLongPress == null ? null : () => onLongPress!(item),
            );
          },
        );
        return tvDense
            ? FocusTraversalGroup(policy: tvTraversalPolicy, child: grid)
            : grid;
      },
    );
  }
}

class _ContentGridState extends State<ContentGrid> {
  final ScrollController _controller = ScrollController();
  int? _focusedRow;
  late final FocusTraversalPolicy _tvTraversal = ReadingOrderTraversalPolicy(
    requestFocusCallback: (node,
        {alignmentPolicy, alignment, duration, curve}) {
      // Row reveal below owns TV scrolling. Horizontal focus never recenters.
      node.requestFocus();
    },
  );

  void _revealTvRow(int row, double stride, double rowHeight) {
    if (_focusedRow == row) return;
    _focusedRow = row;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _focusedRow != row || !_controller.hasClients) return;
      final viewport = _controller.position.viewportDimension;
      final target = (4 + row * stride - (viewport - rowHeight) / 2)
          .clamp(0.0, _controller.position.maxScrollExtent);
      if ((_controller.offset - target).abs() < 1) return;
      _controller.animateTo(target,
          duration: const Duration(milliseconds: 90), curve: Curves.easeOut);
    });
  }

  @override
  void didUpdateWidget(covariant ContentGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.items, widget.items)) _focusedRow = null;
  }

  @override
  Widget build(BuildContext context) => widget._buildGrid(context, _controller,
      tvTraversalPolicy: _tvTraversal, onTvRowFocus: _revealTvRow);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

// ─── Sección "Continuar viendo" ───────────────────────────────────────────────
class RecentSection extends StatelessWidget {
  final String title;
  final List items;
  final void Function(dynamic) onTap;

  const RecentSection({
    super.key,
    required this.title,
    required this.items,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();

    final size = MediaQuery.of(context).size;
    final isCompactLandscape = size.width > size.height && size.height < 430;
    final headerPadding = isCompactLandscape
        ? const EdgeInsets.fromLTRB(14, 8, 14, 6)
        : const EdgeInsets.fromLTRB(14, 16, 14, 10);
    final railHeight = isCompactLandscape ? 118.0 : 175.0;
    final cardWidth = isCompactLandscape ? 96.0 : 120.0;
    final titleFontSize = isCompactLandscape ? 13.0 : 15.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: headerPadding,
          child: Row(
            children: [
              Container(
                width: 3,
                height: isCompactLandscape ? 14 : 16,
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                title,
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: titleFontSize,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        SizedBox(
          height: railHeight,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: items.length,
            cacheExtent:
                DeviceMode.isLowResourceDevice || DeviceMode.hasTvHardwareHint
                    ? 160
                    : 400,
            itemBuilder: (_, i) {
              final item = items[i];
              return Padding(
                padding: const EdgeInsets.only(right: 10),
                child: SizedBox(
                  width: cardWidth,
                  child: ContentCard(
                    title: item['title'] ?? '',
                    imageUrl: item['imageUrl'] ?? '',
                    progressValue: item['progress'],
                    autofocus: i == 0,
                    onTap: () => onTap(item),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

// ─── Empty state ──────────────────────────────────────────────────────────────
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String message;
  final String? action;
  final VoidCallback? onAction;

  const EmptyState({
    super.key,
    required this.icon,
    required this.message,
    this.action,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: AppColors.textHint, size: 56),
          const SizedBox(height: 16),
          Text(
            message,
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 15,
            ),
            textAlign: TextAlign.center,
          ),
          if (action != null) ...[
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: onAction,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.accent,
                side: const BorderSide(color: AppColors.accent),
              ),
              child: Text(action!),
            ),
          ],
        ],
      ),
    );
  }
}
