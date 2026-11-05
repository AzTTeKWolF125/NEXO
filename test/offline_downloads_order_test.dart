import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/offline_download.dart';
import 'package:nexo_player/screens/offline_downloads_screen.dart';
import 'package:nexo_player/services/offline_download_service.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeDownloads extends ChangeNotifier implements OfflineDownloadService {
  List<OfflineDownloadItem> items = [];
  int loadCount = 0;
  @override
  bool get isSupported => true;
  @override
  List<OfflineDownloadItem> get downloads => List.unmodifiable(items);
  @override
  Future<void> load() async {
    loadCount++;
  }
  void publish(List<OfflineDownloadItem> value) {
    items = value;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

OfflineDownloadItem _item(String id, int arrival,
    {String? series,
    String season = 'Temporada 1',
    int? seasonNumber,
    String accountKey = '',
    int received = 10}) {
  final created = DateTime.utc(2026, 1, 1).add(Duration(seconds: arrival));
  return OfflineDownloadItem(
      key: '${series == null ? 'vod' : 'series'}|$id',
      accountKey: accountKey,
      contentId: id,
      type: series == null ? 'vod' : 'series',
      title: 'Contenido $id',
      imageUrl: '',
      sourceUrl: 'https://synthetic.invalid/content.mp4',
      localPath: '',
      parentId: series,
      parentTitle: series == null ? null : 'Serie $series',
      seasonTitle: series == null ? null : season,
      seasonNumber: seasonNumber,
      status: 'downloading',
      bytesReceived: received,
      totalBytes: 100,
      createdAt: created,
      updatedAt: created);
}

Future<void> _openDownloads(WidgetTester tester, _FakeDownloads service) async {
  SharedPreferences.setMockInitialValues({});
  DeviceMode.setUiMode(DeviceUiMode.mobile);
  await tester.binding.setSurfaceSize(const Size(430, 932));
  final state = AppState();
  addTearDown(() async {
    state.dispose();
    service.dispose();
    DeviceMode.setUiMode(DeviceUiMode.auto);
    await tester.binding.setSurfaceSize(null);
  });
  await tester.pumpWidget(MaterialApp(
      home: OfflineDownloadsScreen(appState: state, downloads: service)));
  await tester.pumpAndSettle();
}

Finder _tile(String key) =>
    find.byKey(ValueKey('download-item-$key'), skipOffstage: false);

void main() {
  testWidgets('a direct downloads route on TV leaves the service unloaded',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    DeviceMode.setUiMode(DeviceUiMode.tv);
    final state = AppState();
    final service = _FakeDownloads()..items = [_item('legacy', 1)];
    addTearDown(() {
      state.dispose();
      service.dispose();
      DeviceMode.setUiMode(DeviceUiMode.auto);
    });
    await tester.pumpWidget(MaterialApp(
        home: OfflineDownloadsScreen(appState: state, downloads: service)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('offline-downloads-unavailable')),
        findsOneWidget);
    expect(_tile('vod|legacy'), findsNothing);
    expect(service.loadCount, 0);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  test(
      'series folder chooses its poster before episode stills with legacy fallback',
      () {
    final still = _item('still', 1, series: 'A')
        .copyWith(imageUrl: 'episode-still-fixture');
    final poster = _item('poster', 2, series: 'A')
        .copyWith(parentImageUrl: 'series-poster-fixture');
    expect(offlineSeriesArtworkUrl([still, poster]), 'series-poster-fixture');
    expect(offlineSeriesArtworkUrl([still]), 'episode-still-fixture');
    expect(offlineSeriesArtworkUrl([_item('empty', 3, series: 'A')]), '');
  });

  testWidgets(
      'movie progress does not reorder arrival or replace focused action',
      (tester) async {
    final first = _item('primero', 1);
    final second = _item('segundo', 2);
    final service = _FakeDownloads()
      ..items = [second.copyWith(status: 'queued'), first];
    await _openDownloads(tester, service);
    expect(find.textContaining('1 en cola'), findsOneWidget);
    final firstCard = _tile(first.key);
    final secondCard = _tile(second.key);
    final firstY = tester.getTopLeft(firstCard).dy;
    final secondY = tester.getTopLeft(secondCard).dy;
    expect(firstY, lessThan(secondY));
    final deleteSecond =
        find.descendant(of: secondCard, matching: find.text('Borrar'));
    final focus = Focus.of(tester.element(deleteSecond));
    focus.requestFocus();
    await tester.pumpAndSettle();
    for (var tick = 1; tick <= 4; tick++) {
      final now = DateTime.utc(2026, 2, tick);
      service.publish([
        second.copyWith(bytesReceived: tick * 20, updatedAt: now),
        first.copyWith(
            bytesReceived: tick * 10,
            updatedAt: now.add(const Duration(seconds: 1)))
      ]);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(firstCard).dy, firstY);
      expect(tester.getTopLeft(secondCard).dy, secondY);
      expect(Focus.of(tester.element(deleteSecond)), same(focus));
      expect(focus.hasFocus, isTrue);
    }
    final progress = tester.widget<LinearProgressIndicator>(find.descendant(
        of: secondCard, matching: find.byType(LinearProgressIndicator)));
    expect(progress.value, 0.8);
    service.publish([
      first,
      second.copyWith(status: 'completed', bytesReceived: 100),
    ]);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(deleteSecond)), same(focus));
    expect(focus.hasFocus, isTrue,
        reason:
            'Adding the Play action at completion must not steal Delete focus');
    service.publish([second.copyWith(bytesReceived: 90)]);
    await tester.pumpAndSettle();
    expect(Focus.of(tester.element(deleteSecond)), same(focus));
    expect(focus.hasFocus, isTrue,
        reason: 'Removing another row must preserve this card and its focus');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('series folders and episodes stay FIFO while progress changes',
      (tester) async {
    final a1 = _item('a1', 1, series: 'A');
    final a2 = _item('a2', 2, series: 'A');
    final b1 = _item('b1', 3, series: 'B');
    final service = _FakeDownloads()..items = [b1, a2, a1];
    await _openDownloads(tester, service);
    final folderA =
        find.byKey(const ValueKey('download-series-legacy|series:A'));
    final folderB =
        find.byKey(const ValueKey('download-series-legacy|series:B'));
    final aY = tester.getTopLeft(folderA).dy;
    final bY = tester.getTopLeft(folderB).dy;
    expect(aY, lessThan(bY));
    service.publish([
      b1.copyWith(updatedAt: DateTime.utc(2026, 3, 3)),
      a2.copyWith(bytesReceived: 80, updatedAt: DateTime.utc(2026, 3, 2)),
      a1.copyWith(bytesReceived: 60, updatedAt: DateTime.utc(2026, 3, 1)),
    ]);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(folderA).dy, aY);
    expect(tester.getTopLeft(folderB).dy, bY);
    expect(
        tester
            .widget<LinearProgressIndicator>(find.descendant(
                of: folderA, matching: find.byType(LinearProgressIndicator)))
            .value,
        0.7);
    await tester.tap(find.text('Serie A'));
    await tester.pumpAndSettle();
    final firstCard = _tile(a1.key);
    final secondCard = _tile(a2.key);
    final firstY = tester.getTopLeft(firstCard).dy;
    final secondY = tester.getTopLeft(secondCard).dy;
    expect(firstY, lessThan(secondY));
    service.publish([
      a2.copyWith(bytesReceived: 80, updatedAt: DateTime.utc(2026, 4, 3)),
      b1,
      a1.copyWith(bytesReceived: 60, updatedAt: DateTime.utc(2026, 4, 2))
    ]);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(firstCard).dy, firstY);
    expect(tester.getTopLeft(secondCard).dy, secondY);
    expect(
        tester
            .widget<LinearProgressIndicator>(find.descendant(
                of: secondCard, matching: find.byType(LinearProgressIndicator)))
            .value,
        0.8);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('same series ID from separate accounts never shares a folder',
      (tester) async {
    final first =
        _item('profileA_episode', 1, series: 'same', accountKey: 'profileA');
    final second =
        _item('profileB_episode', 2, series: 'same', accountKey: 'profileB');
    final service = _FakeDownloads()..items = [second, first];
    await _openDownloads(tester, service);
    final folderA =
        find.byKey(const ValueKey('download-series-profileA|series:same'));
    final folderB =
        find.byKey(const ValueKey('download-series-profileB|series:same'));
    expect(folderA, findsOneWidget);
    expect(folderB, findsOneWidget);
    await tester.tap(folderA);
    await tester.pumpAndSettle();
    expect(_tile(first.key), findsOneWidget);
    expect(_tile(second.key), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('numeric season metadata separates missing labels in series',
      (tester) async {
    final ten = _item('t10', 1, series: 'A', season: '', seasonNumber: 10);
    final two = _item('t2', 2, series: 'A', season: '', seasonNumber: 2);
    final service = _FakeDownloads()..items = [ten, two];
    await _openDownloads(tester, service);
    await tester.tap(find.text('Serie A'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Temporada 2')).dy,
        lessThan(tester.getTopLeft(find.text('Temporada 10')).dy));
    expect(_tile(two.key), findsOneWidget);
    expect(_tile(ten.key), findsOneWidget);
    expect(find.text('Temporada'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
