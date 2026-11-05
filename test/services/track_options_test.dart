import 'package:nexo_player/services/track_options.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('keeps meaningful dubbing titles even when codec metadata exists', () {
    final options = prepareTrackOptions([
      {
        'id': 'original',
        'language': 'es',
        'title': 'Doblaje original',
        'mimeType': 'audio/aac'
      },
      {
        'id': 'redub',
        'language': 'es',
        'title': 'Redoblaje',
        'mimeType': 'audio/aac'
      },
    ], fallbackPrefix: 'Audio');
    expect(options.first['displayLabel'], 'Español · AAC · Doblaje original');
    expect(options.last['displayLabel'], 'Español · AAC · Redoblaje');
  });

  test('duplicate IDs merge metadata without hiding different Spanish streams',
      () {
    final options = prepareTrackOptions([
      {
        'id': '1',
        'language': 'spa',
        'title': 'Latino',
        'mimeType': 'audio/aac'
      },
      {'id': '1', 'language': '', 'title': null, 'selected': true},
      {
        'id': '2',
        'language': 'spa',
        'channelCount': '6',
        'mimeType': 'audio/eac3'
      },
    ], fallbackPrefix: 'Audio');
    expect(options, hasLength(2));
    expect(options.first['selected'], isTrue);
    expect(options.first['displayLabel'], 'Español · Latino · AAC');
    expect(options.last['displayLabel'], 'Español · 5.1 · Dolby Digital Plus');
  });

  test('tracks without an ID are kept separate instead of silently merged', () {
    final options = prepareTrackOptions([
      {'id': '', 'language': 'spa'},
      {'id': '', 'language': 'spa', 'forced': true},
    ], fallbackPrefix: 'Subtítulo');
    expect(options, hasLength(2));
    expect(options.map((t) => t['id']).toSet(), hasLength(2));
    expect(options.last['displayLabel'], contains('Forzados'));
  });

  test('automatically prefers full Spanish and retains explicit Off', () {
    final state = SubtitlePreference();
    final tracks = [
      {'id': 'en', 'language': 'eng'},
      {'id': 'forced', 'language': 'es-419', 'forced': true},
      {'id': 'sdh', 'language': 'spa', 'hearingImpaired': true},
      {'id': 'full', 'language': 'es_MX'},
    ];
    expect(state.resolve(tracks), 'full');
    state.select(null, tracks);
    expect(state.resolve(tracks), isNull);
    state.reset();
    expect(state.resolve(tracks), 'full');
  });
  test('manual choice survives new indexes and rejects stale indexes', () {
    final state = SubtitlePreference();
    state.select('1', [
      {'id': '1', 'language': 'eng', 'label': 'Full'}
    ]);
    final tracks = [
      {'id': '1', 'language': 'spa', 'label': 'Full'},
      {'id': '3', 'language': 'eng', 'label': 'Full'},
    ];
    expect(state.resolve(tracks), '3');
    expect(() => state.select('missing', tracks), throwsStateError);
    expect(state.resolve(tracks), '3');
  });
  test('recognizes titles, waits for tracks and excludes unsupported streams',
      () {
    final state = SubtitlePreference();
    expect(state.resolve([]), isNull);
    expect(
        state.resolve([
          {'id': 'en', 'language': 'en', 'label': 'Spatial'},
          {'id': 'es', 'language': 'es', 'supported': false}
        ]),
        isNull);
    expect(
        state.resolve([
          {'id': 'es', 'label': 'Español latino'}
        ]),
        'es');
  });
  test('keeps full, forced and SDH streams of the same language selectable',
      () {
    final result = prepareTrackOptions([
      {'id': '0:0', 'language': 'spa'},
      {'id': '1:0', 'language': 'es', 'forced': true},
      {'id': '2:0', 'language': 'spa', 'hearingImpaired': true},
      {'id': '3:0', 'language': 'spa'},
      {'id': '1:0', 'language': 'es', 'forced': true, 'selected': true},
    ], fallbackPrefix: 'Subtítulo');
    expect(result.map((t) => t['id']), ['0:0', '1:0', '2:0', '3:0']);
    expect(result.map((t) => t['displayLabel']).toSet().length, 4);
    expect(result[1]['displayLabel'], 'Español · Forzados');
    expect(result[1]['selected'], isTrue);
    expect(result[2]['displayLabel'], 'Español · SDH');
  });
  test('distinguishes regional audio and stereo from surround', () {
    final result = prepareTrackOptions([
      {'id': 'a', 'language': 'es_MX', 'channelCount': 2},
      {'id': 'b', 'language': 'es-ES', 'channelCount': 6},
    ], fallbackPrefix: 'Audio');
    expect(result[0]['displayLabel'], 'Español · Latino · Estéreo');
    expect(result[1]['displayLabel'], 'Español · España · 5.1');
  });
}
