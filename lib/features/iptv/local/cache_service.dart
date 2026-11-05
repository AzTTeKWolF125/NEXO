class _CacheEntry {
  final dynamic value;
  final DateTime expiry;

  _CacheEntry(this.value, this.expiry);
}

class CacheService {
  final Map<String, _CacheEntry> _cache = {};

  T? get<T>(String key) {
    final e = _cache[key];
    if (e == null) return null;
    if (DateTime.now().isAfter(e.expiry)) {
      _cache.remove(key);
      return null;
    }
    return e.value as T;
  }

  void set(String key, dynamic value, {Duration ttl = const Duration(minutes: 10)}) {
    _cache[key] = _CacheEntry(value, DateTime.now().add(ttl));
  }

  void invalidate(String key) => _cache.remove(key);

  void clear() => _cache.clear();
}
