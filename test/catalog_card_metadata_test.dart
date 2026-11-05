import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('catalog metadata uses existing fields and rejects missing ratings', () {
    final movie = catalogCardMetadata({
      'releaseDate': '2024-06-01',
      'rating': '8.6',
      'genre': 'Acción, Aventura'
    }, contentLabel: 'Película');
    expect(movie.year, '2024');
    expect(movie.rating, 8.6);
    expect(movie.detail, 'Acción');
    final series = catalogCardMetadata(
        {'year': '2026', 'rating_5based': '4.2', 'episode_count': '12'},
        contentLabel: 'Serie');
    expect(series.rating, 8.4);
    expect(series.detail, '12 episodios');
    final incomplete =
        catalogCardMetadata({'rating': 'NaN'}, contentLabel: 'Serie');
    expect(incomplete.rating, isNull);
    expect(incomplete.year, isNull);
    expect(incomplete.detail, 'Serie');
  });

  testWidgets(
      'phone catalog shows real metadata and preserves favorites/progress',
      (tester) async {
    DeviceMode.setUiMode(DeviceUiMode.mobile);
    await tester.binding.setSurfaceSize(const Size(320, 620));
    final scaler = ValueNotifier<TextScaler>(TextScaler.noScaling);
    addTearDown(scaler.dispose);
    addTearDown(() async {
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => ValueListenableBuilder<TextScaler>(
              valueListenable: scaler,
              builder: (context, value, _) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(textScaler: value),
                  child: child!),
            ),
        home: Scaffold(
            body: ContentGrid(
          items: const [
            {
              'stream_id': 'one',
              'name': 'Un título completo y legible',
              'stream_icon': '',
              'year': '2024',
              'rating': '8.6',
              'genre': 'Acción'
            },
            {'stream_id': 'two', 'name': 'Segundo título', 'stream_icon': ''},
          ],
          titleKey: 'name',
          imageKey: 'stream_icon',
          contentLabel: 'Película',
          favoriteIds: const {'one'},
          progressMap: const {'one': 0.4},
          onTap: (_) {},
        ))));
    await tester.pumpAndSettle();
    expect(find.text('2024 · Acción'), findsOneWidget);
    expect(find.text('8.6'), findsOneWidget);
    final first =
        tester.widgetList<ContentCard>(find.byType(ContentCard)).first;
    expect(first.isFavorite, isTrue);
    expect(first.progressValue, 0.4);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.takeException(), isNull);
    final initialHeight = tester.getSize(find.byType(ContentCard).first).height;
    scaler.value = const TextScaler.linear(2);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byType(ContentCard).first).height,
        greaterThan(initialHeight));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
