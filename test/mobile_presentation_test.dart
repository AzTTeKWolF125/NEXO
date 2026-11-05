import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/dashboard_screen.dart';
import 'package:nexo_player/screens/account_selection_screen.dart';
import 'package:nexo_player/screens/settings_screen.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:nexo_player/widgets/mobile_chrome.dart';
import 'package:nexo_player/widgets/mobile_dashboard.dart';
import 'package:nexo_player/widgets/tv_controls.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';

const _account = Account(
    name: 'Perfil de ejemplo',
    baseUrl: 'https://synthetic.invalid',
    username: 'synthetic',
    password: 'synthetic');

Widget _host(Widget child, {double scale = 1, bool reduced = false}) =>
    MaterialApp(
      theme: AppTheme.dark,
      builder: (context, route) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(scale), disableAnimations: reduced),
          child: route!),
      home: child,
    );

MobileDashboard _dashboard(
        {ValueChanged<String>? navigate,
        VoidCallback? profile,
        VoidCallback? refresh}) =>
    MobileDashboard(
      account: _account,
      sections: [
        for (final item in <(String, String, String, IconData)>[
          ('live', 'TV en directo', '336 canales', Icons.live_tv_rounded),
          (
            'vod',
            'Películas',
            '2.527 películas',
            Icons.movie_creation_outlined
          ),
          ('series', 'Series', '773 series', Icons.video_library_outlined),
        ])
          MobileHomeSection(
              id: item.$1,
              title: item.$2,
              subtitle: item.$3,
              icon: item.$4,
              onOpen: () => navigate?.call(item.$1),
              onRefresh: refresh),
      ],
      recents: [
        WatchedItem(
            id: 'one',
            title: 'Ejemplo · La última misión',
            imageUrl: '',
            streamUrl: '',
            type: 'vod',
            watchedAt: DateTime(2026),
            durationSeconds: 6000,
            progressSeconds: 1800)
      ],
      watchLater: [
        for (var i = 0; i < 8; i++)
          WatchLaterItem(
              id: '$i',
              title: 'Ejemplo · Historia $i',
              imageUrl: '',
              type: 'series',
              accountKey: _account.accountKey,
              addedAt: DateTime(2026))
      ],
      onNavigate: (id) => navigate?.call(id),
      onEditProfile: profile ?? () {},
      onContinue: (_) {},
      onRemoveContinue: (_) {},
      onWatchLater: (_) {},
      onRemoveWatchLater: (_) {},
      updateLabel: 'Actualizado hoy',
    );

void main() {
  setUp(() {
    DeviceMode.setUiMode(DeviceUiMode.mobile);
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    DeviceMode.setUiMode(DeviceUiMode.auto);
  });

  for (final sample in <(Size, double)>[
    (const Size(360, 800), 1),
    (const Size(390, 844), 1),
    (const Size(844, 390), 1),
    (const Size(390, 844), 2),
  ]) {
    testWidgets(
        'mobile home keeps header/nav accessible at ${sample.$1}, scale${sample.$2}',
        (tester) async {
      await tester.binding.setSurfaceSize(sample.$1);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(_host(_dashboard(), scale: sample.$2));
      await tester.pumpAndSettle();
      final before =
          tester.getRect(find.byKey(const ValueKey('mobile-home-header')));
      await tester.drag(find.byKey(const ValueKey('mobile-home-scroll')),
          const Offset(0, -550));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(const ValueKey('mobile-home-header'))),
          before);
      expect(find.byKey(const ValueKey('mobile-navigation')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
      'mobile navigation, More, refresh and profile invoke real callbacks',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final destinations = <String>[];
    var refreshed = 0;
    var edited = 0;
    await tester.pumpWidget(_host(_dashboard(
        navigate: destinations.add,
        profile: () => edited++,
        refresh: () => refreshed++)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actualizar TV en directo'));
    expect(refreshed, 1);
    expect(destinations, isEmpty,
        reason: 'Refreshing a card must not also open it');
    await tester.tap(find.byKey(const ValueKey('mobile-home-section-live')));
    expect(destinations, ['live']);
    await tester.tap(find.byKey(const ValueKey('mobile-home-profile')));
    expect(edited, 1);
    await tester.tap(find.byKey(const ValueKey('mobile-nav-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Descargas'));
    await tester.pumpAndSettle();
    expect(destinations, ['live', 'downloads']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile motion is finite and reduced motion uses a static child',
      (tester) async {
    await tester.pumpWidget(
        _host(const Scaffold(body: MobileEnter(child: Text('Entrada')))));
    expect(find.byType(TweenAnimationBuilder<double>), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 250));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(_host(
        const Scaffold(body: MobileEnter(child: Text('Entrada'))),
        reduced: true));
    await tester.pump();
    expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets(
      'mobile details preserve play/list/season actions at200percent text',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var played = 0;
    var saved = 0;
    var season = 0;
    await tester.pumpWidget(_host(
        MobileChromeScope(
            child: Scaffold(
          body: SingleChildScrollView(
              child: ContentDetailHero(
            title: 'Ejemplo · La misión del amanecer',
            posterUrl: '',
            backdropUrl: '',
            metadata: const ['2026', '★8.4', 'Aventura', '3 temporadas'],
            actions: [
              SizedBox(
                  width: 240,
                  child: TvFocusButton(
                      label: 'Reproducir temporada',
                      filled: true,
                      onPressed: () => played++)),
              SizedBox(
                  width: 220,
                  child: OutlinedButton.icon(
                      onPressed: () => saved++,
                      icon: const Icon(Icons.bookmark_add_outlined),
                      label: const Text('Agregar a Mi lista'))),
            ],
            actionFooter: SizedBox(
                width: 240,
                child: OutlinedButton(
                    onPressed: () => season++,
                    child: const Text('Temporada2'))),
          )),
        )),
        scale: 2));
    await tester.pumpAndSettle();
    for (final label in [
      'Reproducir temporada',
      'Agregar a Mi lista',
      'Temporada2'
    ]) {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(played, 1);
    expect(saved, 1);
    expect(season, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('mobile Live cards have no repeating badge animations at idle',
      (tester) async {
    await tester.pumpWidget(_host(Scaffold(
        body: SizedBox(
            width: 180,
            height: 180,
            child: ContentCard(
                title: 'Canal de ejemplo',
                imageUrl: '',
                isLive: true,
                onTap: () {})))));
    await tester.pumpAndSettle();
    final badge = tester.widget<LiveBadge>(find.byType(LiveBadge));
    expect(badge.animate, isFalse);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets(
      'cold mobile home shows cached newest covers and opens the real movie detail',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = AppState();
    await tester.runAsync(() => state.addAccount(_account));
    final movies = [
      {
        'stream_id': '1',
        'name': 'Historia anterior',
        'stream_icon': '',
        'added': '2020-01-01'
      },
      {
        'stream_id': '2',
        'name': 'Luz nueva',
        'stream_icon': '',
        'added': '1793750400'
      },
    ];
    state.setAccountCache(_account, 'vod_streams', movies, scheduleSave: false);
    state.setAccountCache(
        _account,
        'vod_info_2',
        [
          {
            'info': {'plot': 'Descripción local'}
          }
        ],
        scheduleSave: false);
    await tester
        .pumpWidget(_host(DashboardScreen(account: _account, state: state)));
    await tester.pumpAndSettle();
    final newest = find.byKey(const ValueKey('mobile-preview-vod-2'));
    final older = find.byKey(const ValueKey('mobile-preview-vod-1'));
    expect(tester.getTopLeft(newest).dx, lessThan(tester.getTopLeft(older).dx));
    expect(
        tester.getBottomLeft(newest).dy,
        lessThanOrEqualTo(tester
            .getTopLeft(find.byKey(const ValueKey('mobile-navigation')))
            .dy));
    await tester.longPress(newest);
    await tester.pumpAndSettle();
    expect(state.isFavorite(_account, 'vod', '2'), isTrue);
    await tester.tap(newest);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('vod-detail-scroll')), findsOneWidget);
    expect(find.text('Descripción local'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  for (final picker in [false, true]) {
    testWidgets(
        'mobile ${picker ? 'profiles' : 'settings'} remains scrollable at200percent',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final state = AppState();
      await tester.runAsync(() => state.addAccount(_account));
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
          value: state,
          child: _host(
              picker
                  ? const AccountSelectionScreen()
                  : SettingsScreen(state: state),
              scale: 2)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final scroll =
          picker ? find.byType(CustomScrollView) : find.byType(ListView).first;
      await tester.drag(scroll, const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    });
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
    testWidgets('new mobile home stays out of $platform TV/PC shell',
        (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      DeviceMode.setUiMode(DeviceUiMode.tv);
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final state = AppState();
      await tester.runAsync(() => state.addAccount(_account));
      await tester
          .pumpWidget(_host(DashboardScreen(account: _account, state: state)));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mobile-dashboard')), findsNothing);
      expect(find.byKey(const ValueKey('mobile-navigation')), findsNothing);
      if (platform == TargetPlatform.android) {
        expect(find.text('DESCARGAS'), findsNothing);
        expect(find.text('Descargas'), findsNothing);
        expect(find.byTooltip('Descargas'), findsNothing);
      } else {
        expect(find.byKey(const ValueKey('desktop-nav-downloads')),
            findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
