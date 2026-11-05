import 'package:nexo_player/services/image_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('encoded image URLs and signed query strings are not encoded twice', () {
    const url = 'https://images.test/a%20b%2Fc.jpg?token=abc%2Fdef%3D&v=a+b';
    expect(NexoImageCacheManager.normalizeUrl(url), url);
    expect(
        NexoImageCacheManager.normalizeUrl(
            NexoImageCacheManager.normalizeUrl(url)),
        url);
  });

  test('raw spaces, unicode and escaped server URLs are normalized', () {
    expect(
      NexoImageCacheManager.normalizeUrl(
          r' https:\/\/images.test/a b.jpg?a=1&amp;b=2 '),
      'https://images.test/a%20b.jpg?a=1&b=2',
    );
    expect(NexoImageCacheManager.normalizeUrl('//images.test/a.jpg'),
        'https://images.test/a.jpg');
    expect(NexoImageCacheManager.normalizeUrl('https://images.test/niño.jpg'),
        'https://images.test/ni%C3%B1o.jpg');
  });

  test('catalog keeps the exact provider resolution and signed image URL', () {
    expect(
      NexoImageCacheManager.thumbnailUrl(
          'https://image.tmdb.org/t/p/original/a%20b.jpg?token=x%2Fy'),
      'https://image.tmdb.org/t/p/original/a%20b.jpg?token=x%2Fy',
    );
  });
}
