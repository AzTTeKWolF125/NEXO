'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

function harness(overrides = {}) {
  const requests = [], tasks = new Map();
  let nextTimer = 1, now = 1793808000000, peak = 0;
  class MockXHR {
    constructor() { this.readyState = 0; this.status = 0; this.responseText = ''; this.aborts = 0; requests.push(this); }
    open(method, url) { this.method = method; this.url = url; this.readyState = 1; }
    send() { this.sent = true; peak = Math.max(peak, requests.filter(x => x.sent && !x.ended).length); }
    abort() { this.aborts++; this.ended = true; this.readyState = 0; }
    respond(data, status = 200) {
      this.ended = true; this.status = status; this.responseText = typeof data === 'string' ? data : JSON.stringify(data);
      this.readyState = 4; if (this.onreadystatechange) this.onreadystatechange();
    }
  }
  const context = vm.createContext({
    Date: { now: () => now }, XMLHttpRequest: MockXHR,
    setTimeout(fn, delay) { const id = nextTimer++; tasks.set(id, { fn, delay }); return id; },
    clearTimeout(id) { tasks.delete(id); }
  });
  vm.runInContext(fs.readFileSync(path.join(__dirname, '../src/services.js'), 'utf8'), context);
  const services = context.Nexo.services;
  const profile = { cacheEntries: 2, maxResponseChars: 2048, maxCatalogItems: 3, ...overrides };
  const api = services.createApi(profile);
  const storageData = new Map();
  const storage = { getItem: key => storageData.get(key) || null, setItem: (key, value) => storageData.set(key, value),
    removeItem: key => storageData.delete(key), key: index => [...storageData.keys()][index] || null,
    get length() { return storageData.size; } };
  function login(user = 'test-user', password = 'test-password', info = {}) {
    const results = [];
    api.login('https://provider.example', user, password, (err, value) => results.push({ err, value }));
    requests.at(-1).respond({ user_info: { auth: 1, status: 'Active', exp_date: null, ...info } });
    return results;
  }
  return { services, api, requests, storage, storageData, login,
    peak: () => peak, advance: ms => { now += ms; },
    flush(delay = 0) { for (const [id, task] of [...tasks]) { if (task.delay <= delay) { tasks.delete(id); task.fn(); } } }
  };
}
function item(id, extra = {}) { return { id: String(id), kind: 'vod', title: 'Title ' + id, image: '', extension: 'mp4', ...extra }; }

test('normalizes provider endpoints while rejecting schemes and URL credentials', () => {
  const { services } = harness();
  assert.equal(services.normalizeBase(' HTTPS://Provider.Example:8443/panel/player_api.php?username=old#x '), 'https://provider.example:8443/panel');
  for (const value of ['javascript:alert(1)', 'file:///tmp/a', '//provider.example', 'ftp://provider.example', 'https://user:password@provider.example', 'https://provider .example', 'https://provider\\evil.example']) {
    assert.equal(services.normalizeBase(value), '', value);
  }
});

test('whole-catalog requests omit category_id and retain the catalog budget', () => {
  const h = harness(); h.login();
  for (const [kind, action] of [['live', 'get_live_streams'], ['vod', 'get_vod_streams'], ['series', 'get_series']]) {
    let result;
    h.api.catalog(kind, null, (error, data) => { result = { error, data }; });
    const request = h.requests.at(-1), params = new URL(request.url).searchParams;
    assert.equal(params.get('action'), action);
    assert.equal(params.has('category_id'), false);
    request.respond([{ id: '1', category_id: 'a' }, { id: '2', category_id: 'b' }]);
    assert.equal(result.error, null);
    assert.equal(result.data.length, 2);
  }
  let rejected;
  h.api.catalog('live', null, error => { rejected = error; });
  h.requests.at(-1).respond([{ id: '1' }, { id: '2' }, { id: '3' }, { id: '4' }]);
  assert.equal(rejected.code, 'LIMIT');
});

test('dashboard overview counts the full catalogue and returns only requested poster links', () => {
  const h = harness(); h.login();
  let result;
  h.api.catalogOverview('series', ['2', '3'], (err, overview) => { result = { err, overview }; });
  const request = h.requests.at(-1), params = new URL(request.url).searchParams;
  assert.equal(params.get('action'), 'get_series');
  assert.equal(params.has('category_id'), false);
  request.respond([
    { series_id: '1', cover: 'https://images.example/unrequested.jpg' },
    { series_id: '2', cover: 'https://images.example/selected.jpg' },
    { series_id: '3', cover: 'file:///local/path.jpg' },
  ]);
  assert.equal(result.err, null);
  assert.equal(result.overview.count, 3);
  assert.deepEqual({ ...result.overview.images }, { 'id:2': 'https://images.example/selected.jpg', 'id:3': '' });
  h.api.catalogOverview('series', [], () => {});
  assert.notEqual(h.requests.at(-1), request, 'manual refresh gets a fresh global response');
  h.requests.at(-1).respond([]);
});

test('login preserves password exactly, encodes it, and rejects expired/disabled authorization', () => {
  const h = harness(), password = '  P&+# /ñ  ';
  assert.equal(h.login(' test-user ', password)[0].err, null);
  const loginUrl = new URL(h.requests[0].url);
  assert.equal(loginUrl.searchParams.get('username'), 'test-user');
  assert.equal(loginUrl.searchParams.get('password'), password);
  assert.ok(h.api.url(item(9)).includes('/' + encodeURIComponent(password) + '/9.mp4'));
  for (const info of [{ auth: 0 }, { status: 'Expired' }, { status: 'Disabled' }, { status: 'Banned' }, { exp_date: 1 }]) {
    const result = h.login('test-user', password, info);
    assert.equal(result[0].err.code, 'AUTH');
    assert.equal(h.api.getUserInfo(), null);
    assert.equal(h.api.url(item(9)), '');
  }
});

test('HTTP authorization errors have a stable error code without exposing response secrets', () => {
  const h = harness(); h.login();
  let received;
  h.api.categories('live', err => { received = err; });
  h.requests.at(-1).respond('private-provider-diagnostic', 403);
  assert.equal(received.code, 'AUTH');
  assert.doesNotMatch(JSON.stringify(received), /private-provider-diagnostic|test-password/);
});

test('access inspection returns an independent memory-only snapshot and clears with the session', () => {
  const h = harness(); assert.equal(h.api.getAccess(), null);
  h.login(' old-user ', '  old-password  ');
  const snapshot = h.api.getAccess();
  assert.equal(snapshot.base, 'https://provider.example');
  assert.equal(snapshot.username, 'old-user'); assert.equal(snapshot.password, '  old-password  ');
  snapshot.username = 'mutated-copy'; snapshot.password = 'mutated-copy';
  assert.equal(h.api.getAccess().username, 'old-user');
  assert.equal(h.api.getAccess().password, '  old-password  ');
  assert.equal(h.storageData.size, 0, 'the API must not persist credentials');
  h.api.clear(); assert.equal(h.api.getAccess(), null);
});

test('failed access validation preserves the active credentials, namespace and usable API', () => {
  const h = harness(); h.login('old-user', 'old-password');
  const namespace = h.api.namespace(); let received;
  h.api.updateAccess({ base: 'https://candidate.example', username: 'candidate-user', password: 'candidate-password' }, err => { received = err; });
  const candidate = h.requests.at(-1);
  assert.equal(h.api.getAccess().username, 'old-user', 'pending validation cannot replace the active account');
  candidate.respond({ user_info: { auth: 0, status: 'Active' } });
  assert.equal(received.code, 'AUTH'); assert.equal(h.api.namespace(), namespace);
  assert.equal(h.api.getAccess().password, 'old-password');
  let categories;
  h.api.categories('live', (error, data) => { assert.equal(error, null); categories = data; });
  const request = h.requests.at(-1);
  assert.equal(new URL(request.url).searchParams.get('username'), 'old-user');
  request.respond([{ category_id: 'still-active' }]);
  assert.equal(categories[0].category_id, 'still-active');
  assert.equal(h.storageData.size, 0);
});

test('queued access validation respects two network slots and rejection or cancellation preserves catalogue delivery', () => {
  for (const outcome of ['rejected', 'cancelled']) {
    const h = harness(); h.login('old-user', 'old-password');
    const namespace = h.api.namespace(); let delivered = 0, validated = 0;
    h.api.catalog('vod', 'a', error => { assert.equal(error, null); delivered++; });
    const a = h.requests.at(-1);
    h.api.catalog('vod', 'b', error => { assert.equal(error, null); delivered++; });
    const b = h.requests.at(-1);
    const handle = h.api.updateAccess({ base: 'https://candidate.example', username: 'candidate-user', password: 'candidate-password' }, error => {
      assert.equal(error.code, 'AUTH'); validated++;
    });
    assert.equal(h.requests.length, 3, 'verification must queue behind two active catalogue requests');
    assert.equal(a.aborts + b.aborts, 0);
    if (outcome === 'cancelled') handle.cancel();
    a.respond([{ stream_id: 1, name: 'First' }]);
    if (outcome === 'rejected') {
      assert.equal(h.requests.length, 4);
      const candidate = h.requests.at(-1);
      assert.equal(new URL(candidate.url).hostname, 'candidate.example');
      assert.equal(new URL(candidate.url).searchParams.get('username'), 'candidate-user');
      candidate.respond({ user_info: { auth: 0, status: 'Active' } });
    } else assert.equal(h.requests.length, 3, 'cancelled queued verification must not open an XHR');
    b.respond([{ stream_id: 2, name: 'Second' }]);
    assert.equal(delivered, 2, outcome);
    assert.equal(validated, outcome === 'rejected' ? 1 : 0);
    assert.equal(a.aborts + b.aborts, 0);
    assert.equal(h.api.namespace(), namespace); assert.equal(h.api.getAccess().username, 'old-user');
    assert.ok(h.peak() <= 2);
  }
});

test('successful access validation commits normalized credentials and invalidates old-account delivery', () => {
  const h = harness(); h.login('old-user', 'old-password');
  const namespace = h.api.namespace(); let oldDelivery = 0, callbackCount = 0;
  h.api.categories('live', () => { oldDelivery++; }); const oldRequest = h.requests.at(-1);
  h.api.updateAccess({ base: 'HTTPS://Candidate.Example/panel/player_api.php', username: ' new-user ', password: '  new-password  ' }, error => {
    assert.equal(error, null); callbackCount++;
  });
  h.requests.at(-1).respond({ user_info: { auth: 1, status: 'Active', exp_date: null, max_connections: '3' } });
  assert.equal(callbackCount, 1);
  assert.equal(h.api.getAccess().base, 'https://candidate.example/panel');
  assert.equal(h.api.getAccess().username, 'new-user');
  assert.equal(h.api.getAccess().password, '  new-password  ');
  assert.notEqual(h.api.namespace(), namespace);
  assert.equal(h.api.getUserInfo().max_connections, '3');
  oldRequest.respond([{ category_id: 'stale-old-account' }]);
  assert.equal(oldDelivery, 0);
  assert.ok(h.api.url(item(1)).startsWith('https://candidate.example/panel/movie/new-user/'));
  assert.equal(h.storageData.size, 0);
});

test('cancel, logout and a replacement login prevent late access validation from committing', () => {
  for (const operation of ['cancel', 'clear', 'login']) {
    const h = harness(); h.login('old-user', 'old-password'); let staleCallbacks = 0;
    const handle = h.api.updateAccess({ base: 'https://candidate.example', username: 'candidate-user', password: 'candidate-password' }, () => { staleCallbacks++; });
    const candidate = h.requests.at(-1);
    if (operation === 'cancel') { handle.cancel(); handle.cancel(); }
    else if (operation === 'clear') h.api.clear();
    else h.login('replacement-user', 'replacement-password');
    candidate.respond({ user_info: { auth: 1, status: 'Active', exp_date: null } });
    h.flush();
    assert.equal(staleCallbacks, 0, operation);
    assert.equal(h.api.getAccess() && h.api.getAccess().username,
      operation === 'clear' ? null : operation === 'cancel' ? 'old-user' : 'replacement-user', operation);
    assert.ok(candidate.aborts > 0, operation + ' should abort the verification request');
  }
});

test('deduplicates identical requests and keeps at most two network operations active', () => {
  const h = harness(); h.login();
  const calls = [];
  h.api.catalog('live', 'a', (err, data) => calls.push(['first', err, data]));
  h.api.catalog('live', 'a', (err, data) => calls.push(['second', err, data]));
  h.api.catalog('live', 'b', () => {});
  h.api.catalog('live', 'c', () => {});
  assert.equal(h.requests.length, 3, 'one login plus two catalog XHRs');
  h.requests[1].respond([{ stream_id: 4, name: 'Channel' }]);
  assert.equal(calls.length, 2);
  assert.equal(calls[0][2][0].id, '4');
  assert.equal(h.requests.length, 4, 'queued category starts after a slot is released');
  assert.ok(h.peak() <= 2);
});

test('cancellation is reference counted and stops a queued or unobserved XHR', () => {
  const h = harness(); h.login(); let called = 0;
  const a = h.api.catalog('live', 'a', () => { called++; });
  const b = h.api.catalog('live', 'a', () => { called++; });
  a.cancel(); assert.equal(h.requests[1].aborts, 0);
  h.requests[1].respond([]); assert.equal(called, 1);
  const x = h.api.catalog('live', 'x', () => { called++; });
  const y = h.api.catalog('live', 'x', () => { called++; });
  x.cancel(); assert.equal(h.requests[2].aborts, 0);
  y.cancel(); assert.equal(h.requests[2].aborts, 1);
  h.requests[2].respond([]); assert.equal(called, 1, 'late aborted callbacks are ignored');
  h.api.catalog('live', 'p', () => {}); h.api.catalog('live', 'q', () => {});
  const queued = h.api.catalog('live', 'r', () => { called++; }); queued.cancel();
  const before = h.requests.length;
  h.requests.at(-2).respond([]); h.requests.at(-1).respond([]);
  assert.equal(h.requests.length, before, 'cancelled queue entry never opens a connection');
});

test('account replacement blocks late network and cached callbacks from the old account', () => {
  const h = harness(); h.login(); let stale = 0;
  h.api.categories('live', () => { stale++; });
  const oldNetwork = h.requests.at(-1);
  h.login('other-user', 'other-password');
  oldNetwork.respond([{ category_id: 'old' }]);
  assert.equal(stale, 0);
  h.api.categories('live', () => {}); h.requests.at(-1).respond([]);
  h.api.categories('live', () => { stale++; });
  h.api.clear(); h.flush();
  assert.equal(stale, 0, 'a deferred cache hit must also be scoped to the account epoch');
});

test('cache is bounded, expires, and supports cancelling a deferred cache hit', () => {
  const h = harness(); h.login();
  for (const category of ['a', 'b', 'c']) { h.api.catalog('live', category, () => {}); h.requests.at(-1).respond([]); }
  const before = h.requests.length;
  const cached = h.api.catalog('live', 'c', () => assert.fail('cancelled cached callback')); cached.cancel(); h.flush();
  assert.equal(h.requests.length, before);
  h.api.catalog('live', 'a', () => {});
  assert.equal(h.requests.length, before + 1, 'oldest cache entry evicted'); h.requests.at(-1).respond([]);
  h.advance(60001); h.api.catalog('live', 'c', () => {});
  assert.equal(h.requests.length, before + 2, 'TTL expiry forces a new request');
});

test('oversized response and catalog budgets fail with LIMIT and progress aborts transfer', () => {
  const h = harness({ maxResponseChars: 200, maxCatalogItems: 2 }); h.login();
  let error;
  h.api.catalog('live', 'large', err => { error = err; });
  h.requests.at(-1).respond([{ stream_id: 1 }, { stream_id: 2 }, { stream_id: 3 }]);
  assert.equal(error.code, 'LIMIT');
  h.api.catalog('live', 'body', err => { error = err; }); h.requests.at(-1).respond(' '.repeat(201));
  assert.equal(error.code, 'LIMIT');
  h.api.catalog('live', 'transfer', err => { error = err; }); const xhr = h.requests.at(-1);
  xhr.onprogress({ loaded: 401 });
  assert.equal(error.code, 'LIMIT'); assert.equal(xhr.aborts, 1);
});

test('store persists only allowed fields and discards poster URLs carrying query or path tokens', () => {
  const h = harness(), store = h.services.createStore(h.storage, 'account');
  store.favorite(item(1, { image: 'https://images.example/poster.jpg?token=poster-secret', password: 'provider-secret', username: 'private-user', url: 'https://provider.example/movie/private-user/provider-secret/1.mp4', headers: { Authorization: 'Bearer private-token' } }));
  const serialized = [...h.storageData.values()][0];
  assert.doesNotMatch(serialized, /poster-secret|provider-secret|private-user|private-token|Authorization|\?token/);
  assert.equal(JSON.parse(serialized).favorites[0].image, '');
  store.favorite(item(2, { image: 'https://images.example/private-path-token/poster.jpg' }));
  assert.doesNotMatch([...h.storageData.values()][0], /private-path-token/);
});

test('poster URLs with embedded user/password cannot write credentials to disk', () => {
  const h = harness(), store = h.services.createStore(h.storage, 'account');
  store.favorite(item(1, { image: 'https://poster-user:poster-password@images.example/poster.jpg' }));
  assert.doesNotMatch([...h.storageData.values()][0], /poster-user|poster-password/);
});

test('store has bounded counts, exact resume markers, completion reset, and safe quota fallback', () => {
  const h = harness(), store = h.services.createStore(h.storage, 'account');
  store.remember(item(1), 43927, 300000); assert.equal(store.resume(item(1)), 43927);
  store.remember(item(1), 286000, 300000); assert.equal(store.resume(item(1)), 0);
  for (let i = 0; i < 130; i++) { store.favorite(item(i)); store.remember(item(i), i * 1000, 1000000); }
  assert.equal(store.state.favorites.length, 100); assert.equal(store.state.history.length, 60);
  assert.ok([...h.storageData.values()][0].length <= 120000);
  const blocked = h.services.createStore({ getItem() { throw new Error('denied'); }, setItem() { throw new Error('quota'); } }, 'blocked');
  assert.equal(blocked.save(), false);
  assert.doesNotThrow(() => blocked.remember(item(1), 1000, 100000));
});

test('account namespaces partition stores without storing raw provider credentials', () => {
  const h = harness(); h.login('alice', 'one'); const first = h.api.namespace();
  h.login('bob', 'one'); const second = h.api.namespace();
  h.login('alice', 'two'); const third = h.api.namespace();
  assert.notEqual(first, second); assert.notEqual(first, third);
  assert.doesNotMatch(first + second + third, /alice|bob|one|two|https/);
  const a = h.services.createStore(h.storage, first), b = h.services.createStore(h.storage, second);
  a.favorite(item(1)); assert.equal(b.hasFavorite(item(1)), false);
  assert.equal(h.services.createStore(h.storage, first).hasFavorite(item(1)), true);
});

test('rehydration whitelists legacy data, rejects invalid entries, and sanitizes fields before writing', () => {
  const h = harness();
  h.storageData.set('nexo.tv.v1.migrate', JSON.stringify({
    name: 'N'.repeat(200), favorites: [null, { id: 'https://bad.example/path', kind: 'vod' },
      item(1, { title: 'T'.repeat(1000), image: 'https://images.example/path-secret/poster.jpg', url: 'https://provider.example/playback-secret', password: 'persist-secret', extension: 'mp4?bad', year: 'Y'.repeat(100), rating: 'R'.repeat(100) })],
    history: [item(2, { positionMs: '43927', durationMs: '300000', headers: { Authorization: 'old-secret' } })]
  }));
  const store = h.services.createStore(h.storage, 'migrate');
  assert.equal(store.state.name.length, 60); assert.equal(store.state.favorites.length, 1);
  assert.equal(store.state.favorites[0].title.length, 240); assert.equal(store.state.favorites[0].extension, 'mp4');
  assert.equal(store.state.favorites[0].year.length, 10); assert.equal(store.state.favorites[0].rating.length, 8);
  assert.equal(store.resume(item(2)), 43927);
  assert.doesNotMatch(h.storageData.get('nexo.tv.v1.migrate'), /path-secret|playback-secret|persist-secret|old-secret|Authorization/);
  assert.equal(store.favorite(null), false); assert.equal(store.favorite(item('x'.repeat(200))), false);
  assert.doesNotThrow(() => store.remember(null, Infinity, NaN));
});

test('UTF-8 payload and total account budgets hold across Unicode data and repeated account switching', () => {
  const h = harness(), prefix = 'nexo.tv.v1.';
  h.storageData.set('other.application.key', 'unrelated-data');
  const stores = [];
  for (const name of ['first', 'second', 'third']) {
    const store = h.services.createStore(h.storage, name); stores.push(store);
    store.state.name = '界'.repeat(100);
    store.state.favorites = Array.from({ length: 100 }, (_, i) => item(i, { title: '界'.repeat(240), seriesId: 's'.repeat(96), year: '界'.repeat(10), rating: '界'.repeat(8) }));
    store.state.history = Array.from({ length: 60 }, (_, i) => item(i, { title: '界'.repeat(240), positionMs: 43927, durationMs: 300000 }));
    assert.equal(store.save(), true);
    assert.ok(Buffer.byteLength(h.storageData.get(prefix + name), 'utf8') <= 120000);
  }
  assert.equal(h.storageData.has(prefix + 'first'), false, 'third account evicts least recently used first account');
  assert.equal(h.storageData.get('other.application.key'), 'unrelated-data');
  const own = [...h.storageData.entries()].filter(([key]) => key.startsWith(prefix));
  assert.equal(own.filter(([key]) => key !== prefix + '_accounts').length, 2);
  assert.ok(own.reduce((sum, [, value]) => sum + Buffer.byteLength(value, 'utf8'), 0) <= 256000);
  stores[1].save(); h.services.createStore(h.storage, 'fourth');
  assert.equal(h.storageData.has(prefix + 'third'), false, 'using second makes third the oldest account');
  assert.equal(h.storageData.has(prefix + 'second'), true);
});

test('account budget recovers from corrupt indexes and oversized owned entries without deleting foreign keys', () => {
  const h = harness(), prefix = 'nexo.tv.v1.';
  h.storageData.set(prefix + '_accounts', '{bad JSON');
  h.storageData.set(prefix + 'oversized', '界'.repeat(50000));
  h.storageData.set(prefix + 'invalid/name', '{}');
  h.storageData.set('unrelated', 'must-survive');
  const store = h.services.createStore(h.storage, 'fresh');
  assert.equal(store.save(), true);
  assert.equal(h.storageData.has(prefix + 'oversized'), false);
  assert.equal(h.storageData.has(prefix + 'invalid/name'), false);
  assert.equal(h.storageData.get('unrelated'), 'must-survive');
  assert.doesNotThrow(() => h.services.createStore(undefined, 'memory-only').remember(item(1), 43927, 300000));
});

test('deduplicated delivery rechecks account epoch after a consumer clears the account', () => {
  const h = harness(); h.login(); let stale = 0;
  h.api.categories('live', () => h.api.clear());
  h.api.categories('live', () => { stale++; });
  h.requests.at(-1).respond([]);
  assert.equal(stale, 0, 'first consumer invalidates all remaining callbacks in the same delivery');
});

test('a malformed catalog item returns FORMAT instead of throwing and starving the queue', () => {
  const h = harness(); h.login(); let received;
  h.api.catalog('vod', 'malformed', err => { received = err; });
  assert.doesNotThrow(() => h.requests.at(-1).respond([null]));
  assert.equal(received.code, 'FORMAT');
});

test('catalog stars and Mi lista remain independent across toggles, kinds, reloads and accounts', () => {
  const h = harness(), a = h.services.createStore(h.storage, 'stars-a');
  const movie = item(7), series = item(7, { kind: 'series' });
  a.favorite(movie);
  assert.equal(a.hasFavorite(movie), true);
  assert.equal(a.hasStar(movie), false, 'Mi lista must not silently mark a catalog star');
  a.star(series);
  assert.equal(a.hasFavorite(series), false);
  assert.equal(a.hasStar(series), true);
  assert.equal(a.hasStar(movie), false, 'same provider ID in another kind is a different item');
  a.star(movie); a.favorite(movie);
  assert.equal(a.hasFavorite(movie), false);
  assert.equal(a.hasStar(movie), true, 'removing Mi lista must preserve the independent star');
  a.favorite(series); a.star(series);
  assert.equal(a.hasFavorite(series), true);
  assert.equal(a.hasStar(series), false, 'removing a star must preserve Mi lista');
  const reloaded = h.services.createStore(h.storage, 'stars-a');
  assert.equal(reloaded.hasStar(movie), true);
  assert.equal(reloaded.hasFavorite(series), true);
  const b = h.services.createStore(h.storage, 'stars-b');
  assert.equal(b.hasStar(movie), false); assert.equal(b.hasFavorite(series), false);
});

test('profile avatar migrates to a bounded preset and persists independently for each account', () => {
  const h = harness(), key = 'nexo.tv.v1.avatar-a';
  h.storageData.set(key, JSON.stringify({ name: 'Perfil A', avatarId: '99', avatarPath: 'private-device-path', password: 'private-profile-secret' }));
  const a = h.services.createStore(h.storage, 'avatar-a');
  assert.equal(a.state.avatarId, 7);
  assert.doesNotMatch(h.storageData.get(key), /avatarPath|private-device-path|private-profile-secret|password/);
  a.state.avatarId = 3.9; assert.equal(a.save(), true);
  assert.equal(h.services.createStore(h.storage, 'avatar-a').state.avatarId, 3);
  const b = h.services.createStore(h.storage, 'avatar-b');
  assert.equal(b.state.avatarId, 0);
  b.state.avatarId = 1; b.save();
  assert.equal(h.services.createStore(h.storage, 'avatar-a').state.avatarId, 3);
  for (const invalid of [-1, Infinity, NaN, 'untrusted']) {
    a.state.avatarId = invalid; a.save();
    assert.equal(a.state.avatarId, 0);
    assert.equal(a.state.name, 'Perfil A');
  }
  assert.equal(h.services.createStore(h.storage, 'avatar-b').state.avatarId, 1);
});

test('starred rehydration sanitizes credentials, rejects invalid entries and independently caps both collections at 100', () => {
  const h = harness(), prefix = 'nexo.tv.v1.';
  const untrusted = Array.from({ length: 130 }, (_, index) => item(index, {
    username: 'private-star-user', password: 'private-star-password',
    url: 'https://example.invalid/private-playback-token',
    image: 'https://example.invalid/private-poster-token.jpg',
  }));
  h.storageData.set(prefix + 'rehydrate-stars', JSON.stringify({
    favorites: untrusted, starred: [null, { id: 'https://invalid', kind: 'vod' }, untrusted[0], ...untrusted],
    history: [],
  }));
  const store = h.services.createStore(h.storage, 'rehydrate-stars');
  assert.equal(store.state.starred.length, 100);
  assert.equal(store.state.favorites.length, 100);
  assert.equal(new Set(store.state.starred.map(value => value.id + ':' + value.kind)).size, 100);
  assert.doesNotMatch(h.storageData.get(prefix + 'rehydrate-stars'), /private-star-user|private-star-password|private-playback-token|private-poster-token|username|password|https:/);
  assert.equal(store.star(null), false);
  assert.equal(store.star(item('x'.repeat(97))), false);
  h.storageData.set(prefix + 'pre-stars', JSON.stringify({ favorites: [item(99)], history: [] }));
  const legacy = h.services.createStore(h.storage, 'pre-stars');
  assert.equal(legacy.hasFavorite(item(99)), true);
  assert.equal(legacy.hasStar(item(99)), false, 'legacy Mi lista data must not be reinterpreted as a catalog star');
});

test('stars share the 120KB UTF-8 account budget and retain at most two accounts without exporting source secrets', () => {
  const h = harness(), prefix = 'nexo.tv.v1.';
  h.storageData.set('foreign.application.data', 'preserve-me');
  for (const namespace of ['quota-first', 'quota-second', 'quota-third']) {
    const store = h.services.createStore(h.storage, namespace);
    const heavy = Array.from({ length: 100 }, (_, index) => item(index, {
      title: '界'.repeat(240), year: '界'.repeat(10), rating: '界'.repeat(8),
      password: 'quota-secret', url: 'https://secret.invalid/quota-path',
    }));
    store.state.starred = heavy; store.state.favorites = heavy;
    store.state.history = heavy.slice(0, 60);
    assert.equal(store.save(), true);
    const serialized = h.storageData.get(prefix + namespace);
    assert.ok(Buffer.byteLength(serialized, 'utf8') <= 120000);
    assert.doesNotMatch(serialized, /quota-secret|secret.invalid|quota-path/);
    assert.ok(store.state.starred.length <= 100);
    assert.ok(store.state.favorites.length <= 100);
    assert.ok(store.state.history.length <= 60);
  }
  assert.equal(h.storageData.has(prefix + 'quota-first'), false);
  const owned = [...h.storageData.entries()].filter(([key]) => key.startsWith(prefix));
  assert.equal(owned.filter(([key]) => key !== prefix + '_accounts').length, 2);
  assert.ok(owned.reduce((sum, [, value]) => sum + Buffer.byteLength(value, 'utf8'), 0) <= 256000);
  assert.equal(h.storageData.get('foreign.application.data'), 'preserve-me');
  assert.equal(h.services.createStore(h.storage, 'quota-second').hasStar(item(0)), true);
});
