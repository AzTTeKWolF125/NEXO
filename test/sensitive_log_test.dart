import 'package:nexo_player/utils/sensitive_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('redacts IPv6 URLs and punctuation inside stream credentials', () {
    for (final url in [
      'http://[2001:db8::1]:2086/live/alice/secret/42.ts',
      'http://media.example/live/alice/secret,part)/42.ts',
    ]) {
      final redacted = redactLogText('url=$url timing=250ms');
      expect(redacted, isNot(contains('alice')));
      expect(redacted, isNot(contains('secret')));
      expect(redacted, contains('timing=250ms'));
    }
  });

  test('redacts account paths, URL userinfo and query credentials', () {
    final message = redactLogText(
        'open https://alice:secret@media.example:2086/live/alice/secret/42.ts '
        'API http://api.example/player_api.php?username=alice&password=secret');
    expect(message, contains('media.example:2086'));
    expect(message, contains('api.example'));
    expect(message, isNot(contains('alice')));
    expect(message, isNot(contains('secret')));
    expect(message, isNot(contains('password')));
  });

  test('keeps useful timing and engine diagnostics untouched', () {
    const message = 'release id=7 elapsed=260ms pending=0 decoder=hardware';
    expect(redactLogText(message), message);
  });
}
