import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config/device_mode.dart';
import '../theme/app_theme.dart';
import '../widgets/tv_controls.dart';

/// Offline review experience for Google Play.
///
/// Every title, image and playback frame is generated locally. This screen
/// never receives account details and never connects to a content provider.
class DemoModeScreen extends StatefulWidget {
  const DemoModeScreen({super.key});

  @override
  State<DemoModeScreen> createState() => _DemoModeScreenState();
}

class _DemoModeScreenState extends State<DemoModeScreen> {
  int _section = 0;

  static const _sections = <({String label, IconData icon})>[
    (label: 'Inicio', icon: Icons.home_rounded),
    (label: 'TV de muestra', icon: Icons.live_tv_rounded),
    (label: 'Videos demo', icon: Icons.movie_creation_outlined),
    (label: 'Colecciones', icon: Icons.video_library_outlined),
    (label: 'Ajustes demo', icon: Icons.settings_outlined),
  ];

  static const _liveItems = <DemoContentItem>[
    DemoContentItem(
      title: 'Señal Demo Uno',
      icon: Icons.graphic_eq_rounded,
      colors: [Color(0xFF00BCD4), Color(0xFF1565C0)],
      badge: 'DEMO 01',
    ),
    DemoContentItem(
      title: 'Laboratorio de Color',
      icon: Icons.palette_outlined,
      colors: [Color(0xFF7C4DFF), Color(0xFF00BFA5)],
      badge: 'DEMO 02',
    ),
    DemoContentItem(
      title: 'Ritmo Digital',
      icon: Icons.equalizer_rounded,
      colors: [Color(0xFFFF6D00), Color(0xFFD500F9)],
      badge: 'DEMO 03',
    ),
    DemoContentItem(
      title: 'Paisaje Sintético',
      icon: Icons.landscape_outlined,
      colors: [Color(0xFF00C853), Color(0xFF2962FF)],
      badge: 'DEMO 04',
    ),
    DemoContentItem(
      title: 'Panel de Movimiento',
      icon: Icons.animation_rounded,
      colors: [Color(0xFFFF4081), Color(0xFF536DFE)],
      badge: 'DEMO 05',
    ),
    DemoContentItem(
      title: 'Señal Demo Seis',
      icon: Icons.blur_circular_rounded,
      colors: [Color(0xFF26C6DA), Color(0xFF5E35B1)],
      badge: 'DEMO 06',
    ),
  ];

  static const _videoItems = <DemoContentItem>[
    DemoContentItem(
      title: 'Horizonte de Colores',
      icon: Icons.wb_twilight_rounded,
      colors: [Color(0xFFFF8A00), Color(0xFF536DFE)],
      badge: 'MUESTRA',
    ),
    DemoContentItem(
      title: 'Órbita Imaginaria',
      icon: Icons.public_rounded,
      colors: [Color(0xFF6200EA), Color(0xFFF238C8)],
      badge: 'MUESTRA',
    ),
    DemoContentItem(
      title: 'Ruta de Neón',
      icon: Icons.route_rounded,
      colors: [Color(0xFFFF1744), Color(0xFF651FFF)],
      badge: 'MUESTRA',
    ),
    DemoContentItem(
      title: 'Geometría en Calma',
      icon: Icons.category_outlined,
      colors: [Color(0xFF00BFA5), Color(0xFF304FFE)],
      badge: 'MUESTRA',
    ),
  ];

  static const _collectionItems = <DemoContentItem>[
    DemoContentItem(
      title: 'Experimentos Visuales',
      icon: Icons.auto_awesome_mosaic_outlined,
      colors: [Color(0xFFF238C8), Color(0xFF7C3CFF)],
      badge: 'COLECCIÓN A',
    ),
    DemoContentItem(
      title: 'Formas y Movimiento',
      icon: Icons.shape_line_outlined,
      colors: [Color(0xFFFF9100), Color(0xFFFF4081)],
      badge: 'COLECCIÓN B',
    ),
    DemoContentItem(
      title: 'Universo Digital',
      icon: Icons.hub_outlined,
      colors: [Color(0xFF7C4DFF), Color(0xFF00B8D4)],
      badge: 'COLECCIÓN C',
    ),
  ];

  void _openPlayer(DemoContentItem item) {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => DemoPlayerScreen(item: item)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final isTv = DeviceMode.isTv(context) || width >= 1000;

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Column(
          children: [
            _DemoNoticeBar(onExit: () => Navigator.maybePop(context)),
            Expanded(
              child: isTv
                  ? Row(
                      children: [
                        _DemoSideNavigation(
                          selected: _section,
                          onSelected: (value) =>
                              setState(() => _section = value),
                        ),
                        const VerticalDivider(width: 1),
                        Expanded(child: _buildSection(isTv: true)),
                      ],
                    )
                  : _buildSection(isTv: false),
            ),
          ],
        ),
      ),
      bottomNavigationBar: isTv
          ? null
          : NavigationBar(
              selectedIndex: _section,
              onDestinationSelected: (value) =>
                  setState(() => _section = value),
              backgroundColor: AppColors.surface,
              indicatorColor: AppColors.accentBg,
              destinations: [
                for (final section in _sections)
                  NavigationDestination(
                    icon: Icon(section.icon),
                    label: section.label,
                  ),
              ],
            ),
    );
  }

  Widget _buildSection({required bool isTv}) {
    return switch (_section) {
      0 => _DemoHome(
          isTv: isTv,
          featured: _videoItems.first,
          recent: [..._liveItems.take(3), ..._videoItems.take(2)],
          onOpen: _openPlayer,
        ),
      1 => _DemoCatalog(
          title: 'TV de muestra',
          items: _liveItems,
          isTv: isTv,
          onOpen: _openPlayer,
        ),
      2 => _DemoCatalog(
          title: 'Videos de demostración',
          items: _videoItems,
          isTv: isTv,
          onOpen: _openPlayer,
        ),
      3 => _DemoCatalog(
          title: 'Colecciones de muestra',
          items: _collectionItems,
          isTv: isTv,
          onOpen: _openPlayer,
        ),
      _ => _DemoSettings(isTv: isTv),
    };
  }
}

class DemoContentItem {
  final String title;
  final IconData icon;
  final List<Color> colors;
  final String badge;

  const DemoContentItem({
    required this.title,
    required this.icon,
    required this.colors,
    required this.badge,
  });
}

class _DemoNoticeBar extends StatelessWidget {
  final VoidCallback onExit;

  const _DemoNoticeBar({required this.onExit});

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
      color: AppColors.accentBg,
      child: Row(
        children: [
          const Icon(Icons.verified_outlined,
              color: AppColors.accent, size: 22),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'MODO DEMOSTRACIÓN',
              style: TextStyle(
                color: AppColors.accent,
                fontSize: 13,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.7,
              ),
            ),
          ),
          SizedBox(
            width: 112,
            child: TvFocusButton(
              label: 'Salir',
              icon: Icons.logout_rounded,
              height: 38,
              onPressed: onExit,
            ),
          ),
        ],
      ),
    );
  }
}

class _DemoSideNavigation extends StatelessWidget {
  final int selected;
  final ValueChanged<int> onSelected;

  const _DemoSideNavigation({
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 230,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 20, 14, 16),
        child: FocusTraversalGroup(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.asset(
                      'nexoLogoApp.png',
                      width: 42,
                      height: 42,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 10),
                  const Text(
                    'NEXO',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 19,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              for (var i = 0; i < _DemoModeScreenState._sections.length; i++)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _DemoNavButton(
                    label: _DemoModeScreenState._sections[i].label,
                    icon: _DemoModeScreenState._sections[i].icon,
                    selected: selected == i,
                    autofocus: i == 0,
                    onPressed: () => onSelected(i),
                  ),
                ),
              const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}

class _DemoNavButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final bool autofocus;
  final VoidCallback onPressed;

  const _DemoNavButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.autofocus,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusableAction(
      autofocus: autofocus,
      onPressed: onPressed,
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        height: 48,
        padding: const EdgeInsets.symmetric(horizontal: 13),
        decoration: BoxDecoration(
          color: focused
              ? AppColors.accent
              : selected
                  ? AppColors.accentBg
                  : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: focused
                ? Colors.white
                : selected
                    ? AppColors.accentDim
                    : Colors.transparent,
            width: focused ? 1.5 : 0.7,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 21,
              color: focused
                  ? Colors.black
                  : selected
                      ? AppColors.accent
                      : AppColors.textSecondary,
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: focused
                      ? Colors.black
                      : selected
                          ? AppColors.textPrimary
                          : AppColors.textSecondary,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DemoHome extends StatelessWidget {
  final bool isTv;
  final DemoContentItem featured;
  final List<DemoContentItem> recent;
  final ValueChanged<DemoContentItem> onOpen;

  const _DemoHome({
    required this.isTv,
    required this.featured,
    required this.recent,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      key: const PageStorageKey('demo_home'),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(isTv ? 28 : 16, 22, isTv ? 28 : 16, 12),
          sliver: SliverToBoxAdapter(
            child: _DemoHero(item: featured, isTv: isTv, onOpen: onOpen),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(isTv ? 28 : 16, 12, isTv ? 28 : 16, 8),
          sliver: const SliverToBoxAdapter(
            child: Text(
              'Contenido demo',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 20,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(isTv ? 28 : 16, 8, isTv ? 28 : 16, 28),
          sliver: SliverGrid.builder(
            itemCount: recent.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: isTv ? 3 : 2,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              childAspectRatio: isTv ? 1.55 : 0.90,
            ),
            itemBuilder: (_, index) => _DemoContentCard(
              item: recent[index],
              autofocus: false,
              onOpen: () => onOpen(recent[index]),
            ),
          ),
        ),
      ],
    );
  }
}

class _DemoHero extends StatelessWidget {
  final DemoContentItem item;
  final bool isTv;
  final ValueChanged<DemoContentItem> onOpen;

  const _DemoHero({
    required this.item,
    required this.isTv,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(minHeight: isTv ? 260 : 310),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          colors: [item.colors.first, item.colors.last, AppColors.surface],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            right: isTv ? 50 : -20,
            top: isTv ? 30 : 20,
            child: Icon(
              item.icon,
              color: Colors.white.withValues(alpha: 0.20),
              size: isTv ? 190 : 170,
            ),
          ),
          Padding(
            padding: EdgeInsets.all(isTv ? 28 : 22),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isTv ? 560 : 420),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const _DemoBadge(label: 'CONTENIDO DEMO'),
                  const SizedBox(height: 14),
                  Text(
                    item.title,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: isTv ? 34 : 27,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    width: isTv ? 230 : double.infinity,
                    child: TvFocusButton(
                      label: 'Reproducir muestra',
                      icon: Icons.play_arrow_rounded,
                      filled: true,
                      autofocus: !isTv,
                      onPressed: () => onOpen(item),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DemoCatalog extends StatelessWidget {
  final String title;
  final List<DemoContentItem> items;
  final bool isTv;
  final ValueChanged<DemoContentItem> onOpen;

  const _DemoCatalog({
    required this.title,
    required this.items,
    required this.isTv,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      key: PageStorageKey(title),
      slivers: [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(isTv ? 28 : 16, 26, isTv ? 28 : 16, 18),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: isTv ? 28 : 23,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(isTv ? 28 : 16, 0, isTv ? 28 : 16, 28),
          sliver: SliverGrid.builder(
            itemCount: items.length,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: isTv ? 3 : 2,
              mainAxisSpacing: 14,
              crossAxisSpacing: 14,
              childAspectRatio: isTv ? 1.50 : 0.88,
            ),
            itemBuilder: (_, index) => _DemoContentCard(
              item: items[index],
              autofocus: index == 0 && isTv,
              onOpen: () => onOpen(items[index]),
            ),
          ),
        ),
      ],
    );
  }
}

class _DemoContentCard extends StatelessWidget {
  final DemoContentItem item;
  final VoidCallback onOpen;
  final bool autofocus;

  const _DemoContentCard({
    required this.item,
    required this.onOpen,
    required this.autofocus,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusableAction(
      key: ValueKey('demo-content-${item.title}'),
      autofocus: autofocus,
      ensureVisible: true,
      onPressed: onOpen,
      builder: (_, focused) => AnimatedScale(
        duration: const Duration(milliseconds: 120),
        scale: focused ? 1.035 : 1,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: focused ? Colors.white : AppColors.border,
              width: focused ? 2.2 : 0.6,
            ),
            boxShadow: focused
                ? [
                    BoxShadow(
                      color: AppColors.accent.withValues(alpha: 0.22),
                      blurRadius: 18,
                      spreadRadius: 1,
                    ),
                  ]
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _DemoArtwork(item: item)),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DemoArtwork extends StatelessWidget {
  final DemoContentItem item;

  const _DemoArtwork({required this.item});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: item.colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -10,
            bottom: -14,
            child: Icon(
              item.icon,
              color: Colors.white.withValues(alpha: 0.22),
              size: 105,
            ),
          ),
          Center(child: Icon(item.icon, color: Colors.white, size: 42)),
          Positioned(
            left: 9,
            top: 9,
            child: _DemoBadge(label: item.badge),
          ),
        ],
      ),
    );
  }
}

class _DemoBadge extends StatelessWidget {
  final String label;

  const _DemoBadge({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white24, width: 0.6),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

class _DemoSettings extends StatelessWidget {
  final bool isTv;

  const _DemoSettings({required this.isTv});

  @override
  Widget build(BuildContext context) {
    const items = <({IconData icon, String title})>[
      (
        icon: Icons.security_outlined,
        title: 'Sin credenciales',
      ),
      (
        icon: Icons.cloud_off_outlined,
        title: 'Sin conexiones externas',
      ),
      (
        icon: Icons.memory_outlined,
        title: 'Vista local',
      ),
      (
        icon: Icons.tv_outlined,
        title: 'Control remoto y pantalla táctil',
      ),
    ];

    return ListView(
      key: const PageStorageKey('demo_settings'),
      padding: EdgeInsets.all(isTv ? 28 : 16),
      children: [
        Text(
          'Ajustes de demostración',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: isTv ? 28 : 23,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 20),
        for (var i = 0; i < items.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: TvFocusableAction(
              autofocus: i == 0 && isTv,
              onPressed: () {},
              builder: (_, focused) => Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: focused ? AppColors.cardHover : AppColors.card,
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(
                    color: focused ? AppColors.accent : AppColors.border,
                    width: focused ? 1.4 : 0.6,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(items[i].icon, color: AppColors.accent, size: 25),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            items[i].title,
                            style: const TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Icon(
                      Icons.check_circle_outline_rounded,
                      color: AppColors.success,
                      size: 21,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class DemoPlayerScreen extends StatefulWidget {
  final DemoContentItem item;

  const DemoPlayerScreen({super.key, required this.item});

  @override
  State<DemoPlayerScreen> createState() => _DemoPlayerScreenState();
}

class _DemoPlayerScreenState extends State<DemoPlayerScreen> {
  Timer? _timer;
  bool _playing = true;
  double _progress = 0;
  double _phase = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted || !_playing) return;
      setState(() {
        _phase = (_phase + 0.0125) % 1;
        _progress = (_progress + 1 / 120) % 1;
      });
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isTv =
        DeviceMode.isTv(context) || MediaQuery.sizeOf(context).width >= 900;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              painter: _DemoFramePainter(
                phase: _phase,
                colors: widget.item.colors,
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Colors.black54, Colors.transparent, Colors.black87],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: [0, 0.45, 1],
              ),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: EdgeInsets.all(isTv ? 28 : 16),
              child: FocusTraversalGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        SizedBox(
                          width: 130,
                          child: TvFocusButton(
                            label: 'Volver',
                            icon: Icons.arrow_back_rounded,
                            autofocus: true,
                            onPressed: () => Navigator.maybePop(context),
                          ),
                        ),
                        const Spacer(),
                        const _DemoBadge(label: 'DEMO LOCAL'),
                      ],
                    ),
                    const Spacer(),
                    Text(
                      widget.item.title,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: isTv ? 30 : 23,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 16),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: LinearProgressIndicator(
                        value: _progress,
                        minHeight: 5,
                        backgroundColor: Colors.white24,
                        valueColor:
                            const AlwaysStoppedAnimation(AppColors.accent),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        SizedBox(
                          width: 170,
                          child: TvFocusButton(
                            label: _playing ? 'Pausar' : 'Reproducir',
                            icon: _playing
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            filled: true,
                            onPressed: () =>
                                setState(() => _playing = !_playing),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DemoFramePainter extends CustomPainter {
  final double phase;
  final List<Color> colors;

  const _DemoFramePainter({required this.phase, required this.colors});

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final background = Paint()
      ..shader = LinearGradient(
        colors: [colors.first, colors.last, AppColors.bg],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ).createShader(rect);
    canvas.drawRect(rect, background);

    final glow = Paint()..blendMode = BlendMode.screen;
    for (var i = 0; i < 6; i++) {
      final angle = (phase * math.pi * 2) + (i * math.pi / 3);
      final center = Offset(
        size.width * (0.5 + math.cos(angle) * (0.12 + i * 0.018)),
        size.height * (0.48 + math.sin(angle * 1.25) * (0.15 + i * 0.012)),
      );
      final radius = size.shortestSide * (0.08 + i * 0.015);
      glow.color = Colors.white.withValues(alpha: 0.04 + i * 0.012);
      canvas.drawCircle(center, radius, glow);
    }

    final linePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.11)
      ..strokeWidth = 1;
    final offset = phase * 80;
    for (double x = -80 + offset; x < size.width + 80; x += 80) {
      canvas.drawLine(Offset(x, 0), Offset(x + 180, size.height), linePaint);
    }

    final centerPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(2, size.shortestSide * 0.004)
      ..color = Colors.white.withValues(alpha: 0.75);
    canvas.drawCircle(
      Offset(size.width / 2, size.height / 2),
      size.shortestSide * (0.09 + math.sin(phase * math.pi * 2) * 0.01),
      centerPaint,
    );
    canvas.drawCircle(
      Offset(size.width / 2, size.height / 2),
      size.shortestSide * 0.045,
      centerPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _DemoFramePainter oldDelegate) =>
      oldDelegate.phase != phase || oldDelegate.colors != colors;
}
