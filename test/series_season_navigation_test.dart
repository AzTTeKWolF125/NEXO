import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/series_detail_screen.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _account = Account(
    name: 'Prueba',
    baseUrl: 'https://synthetic.invalid',
    username: 'synthetic',
    password: 'synthetic');

Future<void> _openSeries(WidgetTester tester,
    {bool mobile = false, double textScale = 1, String? plot}) async {
  SharedPreferences.setMockInitialValues({});
  DeviceMode.setUiMode(mobile ? DeviceUiMode.mobile : DeviceUiMode.tv);
  await tester.binding
      .setSurfaceSize(mobile ? const Size(390, 844) : const Size(960, 540));
  final state = AppState();
  await tester.runAsync(() => state.addAccount(_account));
  state.setAccountCache(
      _account,
      'series_info_many',
      [
        {
          'info': {
            'plot': plot ?? 'Una serie con muchas temporadas.',
            'director': 'Dirección de prueba',
            'cast': 'Reparto de prueba',
            'rating': '8.4'
          },
          'episodes': {
            for (var season = 1; season <= 30; season++)
              '$season': [
                for (var episode = 1; episode <= 12; episode++)
                  {
                    'id': '${season}_$episode',
                    'title': 'Capítulo $episode de temporada $season',
                    'episode_num': episode,
                    'container_extension': 'mp4',
                    'info': {'movie_image': ''},
                  }
              ]
          }
        }
      ],
      scheduleSave: false);
  addTearDown(() async {
    state.dispose();
    DeviceMode.setUiMode(DeviceUiMode.auto);
    await tester.binding.setSurfaceSize(null);
  });
  await tester.pumpWidget(MaterialApp(
      theme: ThemeData.dark(),
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!),
      home: SeriesDetailScreen(
          api: ApiService(_account),
          appState: state,
          seriesId: 'many',
          title: 'Serie con temporadas',
          coverUrl: '')));
  await tester.pumpAndSettle();
}

Finder get _selector =>
    find.byKey(const ValueKey('series-season-selector'), skipOffstage: false);

ScrollController _controller(WidgetTester tester) => tester
    .widget<CustomScrollView>(
        find.byKey(const ValueKey('series-detail-scroll')))
    .controller!;

void main() {
  testWidgets('remote chooses a season below actions and reveals its episodes',
      (tester) async {
    await _openSeries(tester);
    expect(find.text('Descargar temporada'), findsNothing);
    expect(
        tester.getTopLeft(_selector).dy,
        greaterThan(
            tester.getBottomLeft(find.text('Reproducir temporada')).dy));
    expect(find.byType(CategoryChip), findsNothing,
        reason: 'There must be one season selector instead of duplicate chips');
    final selector = tester.widget<OutlinedButton>(_selector);
    selector.focusNode!.requestFocus();
    await tester.pumpAndSettle();
    expect(selector.style!.backgroundColor!.resolve({WidgetState.focused}),
        AppColors.accent);
    expect(selector.style!.side!.resolve({WidgetState.focused})!.color,
        Colors.white);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    final firstEpisode = find.byKey(const ValueKey('episode-2_1'));
    expect(firstEpisode.hitTestable(), findsOneWidget);
    expect(find.byIcon(Icons.download_rounded), findsNothing);
    expect(
        Focus.of(tester.element(find.text('Capítulo 1 de temporada 2')))
            .hasFocus,
        isTrue);
    expect(
        find.text('Temporada 2 · 12 episodios').hitTestable(), findsOneWidget);
    expect(find.byKey(const ValueKey('episode-1_1')), findsNothing);
    _controller(tester).jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.descendant(of: _selector, matching: find.text('Temporada 2')),
        findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('many seasons scroll and Back preserves selection and focus',
      (tester) async {
    await _openSeries(tester);
    await tester.tap(_selector);
    await tester.pumpAndSettle();
    final options = find.descendant(
        of: find.byType(Dialog), matching: find.byType(Scrollable));
    final season24 = find.byKey(const ValueKey('season-option-24'));
    await tester.scrollUntilVisible(season24, 350,
        scrollable: options, maxScrolls: 20);
    await tester.tap(season24);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('episode-24_1')).hitTestable(),
        findsOneWidget);
    _controller(tester).jumpTo(0);
    await tester.pumpAndSettle();
    await tester.tap(_selector);
    await tester.pumpAndSettle();
    expect(season24.hitTestable(), findsOneWidget,
        reason: 'Opening again must reveal the current season in a long list');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(SeriesDetailScreen), findsOneWidget);
    expect(
        tester.widget<OutlinedButton>(_selector).focusNode!.hasFocus, isTrue);
    expect(find.descendant(of: _selector, matching: find.text('Temporada 24')),
        findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Up from a scrolled hero reveals title when toolbar gains focus',
      (tester) async {
    await _openSeries(tester);
    Focus.of(tester.element(find.text('Reproducir temporada'))).requestFocus();
    await tester.pumpAndSettle();
    _controller(tester).jumpTo(100);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(_controller(tester).offset, 100,
        reason: 'Moving horizontally inside the hero must not reset scrolling');
    Focus.of(tester.element(find.text('Reproducir temporada'))).requestFocus();
    await tester.pumpAndSettle();
    _controller(tester).jumpTo(150);
    await tester.pumpAndSettle();
    expect(
        tester.getTopLeft(find.text('Serie con temporadas')).dy, lessThan(64));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(_controller(tester).offset, 0);
    expect(tester.getTopLeft(find.text('Serie con temporadas')).dy,
        greaterThanOrEqualTo(64));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('long synopsis scroll is bounded and Up returns to the hero',
      (tester) async {
    final plot = List.filled(90, 'Descripción extensa de la serie.').join('\n');
    await _openSeries(tester, plot: plot);
    Focus.of(tester.element(find.text(plot))).requestFocus();
    await tester.pumpAndSettle();
    final scroll = _controller(tester);
    final start = scroll.offset;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(start));
    final render = tester.renderObject<RenderBox>(find.byType(ContentSynopsis));
    final viewport = RenderAbstractViewport.of(render);
    scroll.jumpTo(viewport.getOffsetToReveal(render, 0).offset);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(
        tester.widget<OutlinedButton>(_selector).focusNode!.hasFocus, isTrue);
    expect(scroll.offset, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('touch selector remains usable on a phone with large text',
      (tester) async {
    await _openSeries(tester, mobile: true, textScale: 2);
    await tester.ensureVisible(_selector);
    await tester.pumpAndSettle();
    await tester.tap(_selector);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('season-option-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('season-option-2')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('episode-2_1')).hitTestable(),
        findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
