import 'dart:async';
import 'dart:convert';

import '../api/client.dart';
import '../api/models.dart';
import 'database.dart';
import 'local_rates.dart';

const _maxAge = Duration(minutes: 5);

/// The server's live rates, kept on the device so a screen never waits for them once there are any.
class AccountRates implements LocalRates {
  AccountRates(this._db, {required this.onRefreshed});

  final LocalDatabase _db;

  /// Called when rates that were already answered are replaced by newer ones.
  final void Function() onRefreshed;

  /// When each base was last asked of the server, whatever the answer.
  final _askedAt = <Currency, DateTime>{};

  /// Bases the server didn't answer for the last time it was asked: what is stored for them is stale.
  final _failed = <Currency>{};

  /// The stored rates at once, asking for new ones behind them; the server's when none are stored.
  @override
  Future<LiveRates> get(Currency base) async {
    final stored = await _stored(base);
    if (stored == null) return refresh(base);
    final askedAt = _askedAt[base];
    if (askedAt == null || DateTime.now().difference(askedAt) > _maxAge) unawaited(_refreshBehind(base));
    return stored;
  }

  /// The server's rates now, or the stored ones as stale when it can't be reached.
  Future<LiveRates> refresh(Currency base) async {
    _askedAt[base] = DateTime.now();
    try {
      return await _fetch(base);
    } on ApiException {
      _failed.add(base);
      final stored = await _stored(base);
      if (stored == null) rethrow;
      return stored;
    }
  }

  Future<void> _refreshBehind(Currency base) async {
    _askedAt[base] = DateTime.now();
    try {
      await _fetch(base);
      onRefreshed();
    } catch (_) {
      // What is stored keeps being served, as stale.
      _failed.add(base);
    }
  }

  Future<LiveRates> _fetch(Currency base) async {
    final rates = await Api.instance.liveRates(base: base);
    _failed.remove(base);
    await _db.into(_db.storedRates).insertOnConflictUpdate(
          StoredRate(base: base.code, rates: jsonEncode(ratesToJson(rates.rates)), source: rates.source.code, fetchedAt: rates.fetchedAt),
        );
    return rates;
  }

  Future<LiveRates?> _stored(Currency base) async {
    final row = await (_db.select(_db.storedRates)..where((row) => row.base.equals(base.code))).getSingleOrNull();
    if (row == null) return null;
    final source = _failed.contains(base) ? RateSource.cache : RateSource.parse(row.source);
    return LiveRates(base: base, rates: ratesFromJson(jsonDecode(row.rates)), source: source, fetchedAt: row.fetchedAt, stale: source == RateSource.cache);
  }
}
