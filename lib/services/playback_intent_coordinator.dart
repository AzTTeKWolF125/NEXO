import 'dart:async';

/// One user choice owns its delayed work, including retries after network probes.
class PlaybackIntent {
  final int epoch;
  final int index;

  const PlaybackIntent(this.epoch, this.index);
}

class PlaybackIntentCoordinator {
  int _epoch = 0;
  int? _pendingIndex;
  Timer? _changeTimer;
  Timer? _retryTimer;
  bool _disposed = false;

  int get epoch => _epoch;
  int? get pendingIndex => _pendingIndex;
  bool get retryPending => _retryTimer?.isActive == true;

  bool isCurrent(int epoch) => !_disposed && epoch == _epoch;

  PlaybackIntent begin(int index) {
    _changeTimer?.cancel();
    cancelRetry();
    _pendingIndex = index;
    return PlaybackIntent(++_epoch, index);
  }

  PlaybackIntent? queueRelative({
    required int delta,
    required int currentIndex,
    required int length,
    required Future<void> Function(PlaybackIntent intent) onCommit,
    Duration delay = const Duration(milliseconds: 90),
  }) {
    if (_disposed || length == 0) return null;
    final base = _pendingIndex ?? currentIndex;
    final target = (base + delta).clamp(0, length - 1).toInt();
    if (target == base) return null;
    final intent = begin(target);
    _changeTimer = Timer(delay, () {
      if (isCurrent(intent.epoch)) unawaited(onCommit(intent));
    });
    return intent;
  }

  /// An earlier activation must never consume a newer pending channel choice.
  void markApplied(PlaybackIntent intent) {
    if (isCurrent(intent.epoch) && _pendingIndex == intent.index) {
      _pendingIndex = null;
    }
  }

  void scheduleRetry(
    Duration delay,
    Future<void> Function(int epoch) onRetry,
  ) {
    cancelRetry();
    final retryEpoch = _epoch;
    _retryTimer = Timer(delay, () {
      if (isCurrent(retryEpoch)) unawaited(onRetry(retryEpoch));
    });
  }

  void cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  void invalidate() {
    ++_epoch;
    _pendingIndex = null;
    _changeTimer?.cancel();
    cancelRetry();
  }

  void dispose() {
    invalidate();
    _disposed = true;
  }
}

/// Bounded, short-lived knowledge of which URL a particular account can play.
/// Stored only in memory; keys and URLs are never emitted to logs or preferences.
class LiveCandidateMemory {
  final Duration ttl;
  final int maximumEntries;
  final DateTime Function() _now;
  final Map<String, ({String candidate, DateTime at})> _entries = {};

  LiveCandidateMemory({
    this.ttl = const Duration(minutes: 30),
    this.maximumEntries = 256,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  int preferredIndex(String scope, List<String> candidates) {
    final remembered = _entries[scope];
    if (remembered == null) return 0;
    if (_now().difference(remembered.at) >= ttl) {
      _entries.remove(scope);
      return 0;
    }
    final index = candidates.indexOf(remembered.candidate);
    return index < 0 ? 0 : index;
  }

  void remember(String scope, String candidate) {
    if (scope.isEmpty || candidate.isEmpty) return;
    final now = _now();
    _entries.removeWhere((_, entry) => now.difference(entry.at) >= ttl);
    _entries.remove(scope);
    while (_entries.length >= maximumEntries && _entries.isNotEmpty) {
      _entries.remove(_entries.keys.first);
    }
    _entries[scope] = (candidate: candidate, at: now);
  }
}
