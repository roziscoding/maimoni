import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../api/auth.dart' as auth;
import '../api/client.dart';
import '../api/models.dart';
import '../state/session.dart';
import 'account_rates.dart';
import 'database.dart';
import 'local_repository.dart';
import 'records.dart';
import 'repository.dart';

const _ownerKey = 'user_id';
const _retryAfter = Duration(seconds: 30);

/// The signed in account's data, read and written on a copy on the device.
///
/// - **Reads** never wait for the server, except the first one after signing in, which brings the copy.
/// - **Edits** to months, items, spends and template items are saved here, together with a row in
///   the outbox, and sent behind. What reaches the server is the record's fields that changed and
///   the version they were changed from; when that version is old, [mergeRecord] settles it.
/// - **Everything else** (creating and deleting months, saving to the template, its order,
///   currencies, clearing the data) goes to the server first, so it needs a connection.
/// - **The copy** is replaced whole by a snapshot, only while the outbox is empty.
///
/// Notifies when [pending], [conflicts] or [stalled] change; [changes] goes up when the data did
/// without the screens asking for it.
class AccountRepository extends ChangeNotifier implements Repository {
  AccountRepository._();

  static final instance = AccountRepository._();

  /// How the database is opened; tests swap in one kept in memory.
  @visibleForTesting
  LocalDatabase Function() openDatabase = openAccountDatabase;

  /// Asked before deleting the edits another account left unsent or to review. `false` keeps
  /// them and ends the session.
  Future<bool> Function(int pending) confirmDiscard = (_) async => false;
  Future<bool> Function() confirmRecovery = () async => false;

  /// Goes up when a sync changed what is stored, so the screens read it again.
  final changes = ValueNotifier<int>(0);

  LocalRepository? _local;
  late AccountRates _rates;

  LocalRepository get _data {
    final open = _local;
    if (open != null) return open;
    final db = openDatabase();
    _rates = AccountRates(db, onRefreshed: _changed);
    return _local = LocalRepository(db, rates: _rates);
  }

  LocalDatabase get _db => _data.db;

  int _pending = 0;
  int _conflicts = 0;
  bool _stalled = false;

  /// Records with edits the server doesn't have yet.
  int get pending => _pending;

  /// Edits that lost to the server and wait for the person.
  int get conflicts => _conflicts;

  /// Whether the last try to send the edits failed, rather than being still under way.
  bool get stalled => _stalled;

  void _changed() => changes.value++;

  Future<int> _outboxCount() => _db.outbox.count().getSingle();

  /// Brings [pending] and [conflicts] up to date with what is stored. They are zero until the first
  /// read, so whoever is about to delete the copy asks for this first.
  Future<void> recount({bool? stalled}) async {
    _pending = await _outboxCount();
    _conflicts = await _db.conflicts.count().getSingle();
    _stalled = _pending > 0 && (stalled ?? _stalled);
    notifyListeners();
  }

  /* ---------------------------------- Opening ------------------------------- */

  /// Whose data the copy is, once it was checked against the session.
  String? _owner;
  Future<void>? _opening;

  /// Open the imported snapshot without another round trip or reusing an earlier session's copy.
  Future<void> open(Json snapshot) {
    detach();
    return _ready(snapshot);
  }

  /// Waits until the copy is known to be the signed in account's. Only asks the server when the
  /// session doesn't say whose it is yet, which is the case right after signing in.
  Future<void> _ready([Json? snapshot]) {
    final pending = _opening;
    if (pending != null) return pending;
    late final Future<void> request;
    request = _open(snapshot).onError((Object error, stack) {
      // The next read tries again.
      if (identical(_opening, request)) _opening = null;
      Error.throwWithStackTrace(error, stack);
    });
    return _opening = request;
  }

  Future<String?> _storedOwner() async =>
      (await (_db.select(_db.meta)..where((row) => row.key.equals(_ownerKey))).getSingleOrNull())?.value;

  Future<bool> needsRecovery(String userId) async {
    if (await _storedOwner() != userId) return false;
    await recount();
    return pending > 0 || conflicts > 0;
  }

  Future<void> _open(Json? imported) async {
    final session = Session.instance;
    // A screen on its way out can still read after the session ended.
    if (!session.signedIn) throw ApiException('Entre na sua conta.', status: 401);
    final owner = await _storedOwner();
    if (imported == null && owner != null && owner == session.userId) {
      _owner = owner;
      return recount();
    }
    // Before asking the server: signing out has to know of edits left here even if it never answers.
    await recount();
    await _exclusive(() async {
      final token = session.token;
      final snapshot = imported ?? await _snapshot();
      final userId = snapshot['userId'] as String;
      if (owner != null && owner != userId) {
        final left = await _outboxCount() + await _db.conflicts.count().getSingle();
        if (left > 0 && !await confirmDiscard(left)) {
          auth.signOut();
          throw ApiException('Entre na outra conta para enviar as alterações dela.');
        }
        await _clear();
      }
      if (session.token != token) throw ApiException('A sessão terminou.');
      // With edits of this same account still here, the copy stays until they are sent, and is
      // replaced right after.
      final applied = await _apply(snapshot);
      // Again, and with nothing to wait for before both are set: a session that ended meanwhile must
      // not leave its user behind for the next one, which would open this copy as its own.
      if (session.token != token) throw ApiException('A sessão terminou.');
      _stale = !applied;
      _owner = userId;
      await session.setUserId(userId);
      await recount();
    });
    if (_pending > 0) _push();
  }

  /// Stops working on the copy when the session ends. What is stored stays: if the session expired,
  /// the edits are sent once the same account signs in again.
  void detach() {
    _opening = null;
    _owner = null;
    _retry?.cancel();
    _retry = null;
    _pending = 0;
    _conflicts = 0;
    _stalled = false;
    _stale = false;
    notifyListeners();
  }

  /// Deletes the copy, with any edit in it. Done at once, so closing the app can't leave it behind,
  /// and again after a request still on its way, whose answer may write something.
  Future<void> discard() async {
    await _clear();
    unawaited(_exclusive(_clear));
  }

  Future<void> _clear() => _db.transaction(() async {
        for (final table in _db.allTables.toList().reversed) {
          await _db.delete(table).go();
        }
      });

  /* ----------------------------------- Sync --------------------------------- */

  /// The last thing that talked to the server; the next one waits for it.
  Future<void> _tail = Future.value();
  Timer? _retry;
  bool _pushQueued = false;

  /// Whether the server is known to have something the copy doesn't, which the next push brings.
  bool _stale = false;

  /// Runs one sync, push or online action at a time.
  Future<T> _exclusive<T>(Future<T> Function() body) {
    final result = _tail.then((_) => body());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  /// Sends the edits, then brings the server's data. Throws when the server can't be reached.
  Future<void> sync() async {
    await _ready();
    await _exclusive(_refresh);
  }

  Future<void> _refresh() async {
    // An edit made while the snapshot was on its way isn't in it: send that one and ask again.
    do {
      await _drain();
    } while (!await _apply(await _snapshot()));
    _stale = false;
    _changed();
  }

  /// Sends the edits behind, and brings the server's data when the copy is known to be out of date.
  /// A failure is tried again later.
  void _push() {
    if (_pushQueued) return;
    _pushQueued = true;
    unawaited(_exclusive(() async {
      _pushQueued = false;
      try {
        await _drain();
        if (_stale) await _refresh();
      } catch (_) {
        // [stalled] tells the person about edits left to send.
        if (_owner != null) _tryLater();
      }
    }));
  }

  Future<Json> _snapshot() async {
    try {
      return (await Api.instance.request('GET', '/sync/snapshot')).data as Json;
    } on ApiException catch (err) {
      if (err.notFound && err.refused) throw ApiException('O servidor ainda não foi atualizado para esta versão do app.');
      rethrow;
    }
  }

  /// Replaces the copy. `false`, and nothing changes, while there are edits to send.
  Future<bool> _apply(Json snapshot) => _db.transaction(() async {
        if (await _outboxCount() > 0) return false;
        await _data.replaceAll({...snapshot, 'format': exportFormat, 'version': exportVersion});
        final months = (snapshot['months'] as List).cast<Json>();
        final records = [
          ...(snapshot['template'] as List).cast<Json>(),
          for (final month in months) ...[month, ...(month['items'] as List).cast<Json>(), ...(month['spends'] as List).cast<Json>()],
        ];
        await _db.delete(_db.recordVersions).go();
        await _db.batch((batch) => batch.insertAll(_db.recordVersions, [
              for (final record in records) RecordVersionRow(recordId: record['id'] as String, version: record['version'] as int),
            ]));
        await _db.into(_db.meta).insertOnConflictUpdate(MetaRow(key: _ownerKey, value: snapshot['userId'] as String));
        return true;
      });

  /// Sends the outbox, oldest edit first, until it is empty. Throws when any of it is left. An edit
  /// the server refuses leaves the outbox, and one it fails on doesn't hold the others.
  Future<void> _drain() async {
    _retry?.cancel();
    _retry = null;
    Object? failure;
    var failedSeq = 0;
    try {
      while (true) {
        final entry = await (_db.select(_db.outbox)
              ..where((row) => row.seq.isBiggerThanValue(failedSeq))
              ..orderBy([(row) => OrderingTerm.asc(row.seq)])
              ..limit(1))
            .getSingleOrNull();
        if (entry == null) break;
        // The session ended, or is someone else's now: these edits aren't theirs to send.
        if (_owner == null || Session.instance.userId != _owner) throw ApiException('Sua sessão expirou. Entre de novo.', status: 401);
        try {
          await (entry.op == OutboxOp.delete ? _sendDelete(entry) : _sendEdit(entry));
        } catch (err) {
          // Without an answer, or with one that isn't about this edit, the next would fail the same way.
          if (err is ApiException && const [null, 401, 429].contains(err.status)) rethrow;
          failure ??= err;
          failedSeq = entry.seq;
        }
      }
      if (failure != null) throw failure;
      await recount(stalled: false);
    } catch (_) {
      if (_owner != null) {
        await recount(stalled: true);
        _tryLater();
      }
      rethrow;
    }
  }

  void _tryLater() {
    _retry?.cancel();
    _retry = Timer(_retryAfter, _push);
  }

  String _collection(OutboxRow entry) => switch (entry.type) {
        RecordType.month => '/months',
        RecordType.monthItem => '/months/${entry.year}/${entry.month}/items',
        RecordType.dailySpend => '/months/${entry.year}/${entry.month}/spends',
        RecordType.templateItem => '/template/items',
      };

  String _path(OutboxRow entry) =>
      entry.type == RecordType.month ? '/months/${entry.year}/${entry.month}' : '${_collection(entry)}/${entry.recordId}';

  Future<OutboxRow?> _entry(String recordId) => (_db.select(_db.outbox)..where((row) => row.recordId.equals(recordId))).getSingleOrNull();

  Future<void> _updateEntry(String recordId, OutboxCompanion values) =>
      (_db.update(_db.outbox)..where((row) => row.recordId.equals(recordId))).write(values);

  Future<void> _removeEntry(String recordId) => (_db.delete(_db.outbox)..where((row) => row.recordId.equals(recordId))).go();

  Future<int?> _version(String recordId) async =>
      (await (_db.select(_db.recordVersions)..where((row) => row.recordId.equals(recordId))).getSingleOrNull())?.version;

  Future<void> _setVersion(String recordId, Object? version) =>
      _db.into(_db.recordVersions).insertOnConflictUpdate(RecordVersionRow(recordId: recordId, version: version as int));

  Future<void> _sendEdit(OutboxRow entry) async {
    final OutboxRow(:type, :recordId) = entry;
    final base = _decode(entry.base);
    // What goes out is stored first. If the answer is lost, the same thing goes out again, so its
    // outcome is known before the edits made since are sent.
    final sent = await _db.transaction(() async {
      // Deleted here since the entry was read: the next round sends the deletion instead.
      if ((await _entry(recordId))?.op != entry.op) return null;
      final sent = _decode(entry.sent) ?? await _data.record(type, recordId);
      if (sent == null || (base != null && changedFields(type, base, sent).isEmpty)) {
        await _removeEntry(recordId);
        return null;
      }
      await _updateEntry(recordId, OutboxCompanion(sent: Value(jsonEncode(sent))));
      return sent;
    });
    if (sent == null) return;

    try {
      final Object? answer;
      if (entry.op == OutboxOp.create) {
        final fields = changedFields(type, const {}, sent);
        answer = (await Api.instance.request('POST', _collection(entry), body: {...fields, 'id': recordId})).data;
      } else {
        final body = {
          ...changedFields(type, base!, sent),
          'version': ?await _version(recordId),
          // The path only has the date, and another month may have it by now.
          if (type == RecordType.month) 'id': recordId,
        };
        final data = (await Api.instance.request('PATCH', _path(entry), body: body)).data as Json;
        answer = type == RecordType.month ? data['month'] : data;
      }
      await _settle(entry, base: sent, theirs: answer as Json);
    } on ApiException catch (err) {
      final current = err.current;
      if (current != null) {
        await _settle(entry, base: startingPoint(type, base: base!, sent: sent, theirs: type.normalize(current)), theirs: current);
      } else if (err.refused) {
        await _reject(entry, err, sent);
      } else {
        rethrow;
      }
    }
  }

  /// The server's record as it fits here. Items and spends are sent to a month by its date, so one
  /// deleted and made again elsewhere takes them under an id the copy doesn't have: they stay in the
  /// month here until a snapshot brings the new one.
  Future<Json> _place(OutboxRow entry, Json theirs) async {
    final record = entry.type.normalize(theirs);
    if (entry.type != RecordType.monthItem && entry.type != RecordType.dailySpend) return record;
    final month = await (_db.select(_db.months)..where((row) => row.year.equals(entry.year!) & row.month.equals(entry.month!))).getSingleOrNull();
    if (month == null || month.id == record['monthId']) return record;
    _stale = true;
    return {...record, 'monthId': month.id};
  }

  /// Takes [theirs] as the server's record and puts the edits made here since [base] on top of it.
  /// Whatever is still different stays in the outbox, to be sent on the new version.
  Future<void> _settle(OutboxRow entry, {required Json base, required Json theirs}) async {
    final OutboxRow(:type, :recordId) = entry;
    final server = await _place(entry, theirs);
    final refreshed = await _db.transaction(() async {
      await _setVersion(recordId, theirs['version']);
      final mine = await _data.record(type, recordId);
      // Deleted here while the request was on its way: the deletion goes next.
      if (mine == null) {
        await _updateEntry(recordId, OutboxCompanion(base: Value(jsonEncode(server)), sent: const Value(null)));
        return false;
      }
      final (:record, :lost) = mergeRecord(type, base: base, mine: mine, theirs: server);
      await _data.putRecord(type, record);
      if (lost.isNotEmpty) await _addConflict(entry, ConflictKind.edited, mine: mine, lost: lost);
      if (changedFields(type, server, record).isEmpty) {
        await _removeEntry(recordId);
      } else {
        await _updateEntry(recordId, OutboxCompanion(op: const Value(OutboxOp.update), base: Value(jsonEncode(server)), sent: const Value(null)));
      }
      return jsonEncode(mine) != jsonEncode(record);
    });
    if (refreshed) _changed();
  }

  Future<void> _sendDelete(OutboxRow entry) async {
    final OutboxRow(:type, :recordId) = entry;
    final version = await _version(recordId);
    try {
      await Api.instance.request('DELETE', _path(entry), query: version == null ? null : {'version': '$version'});
    } on ApiException catch (err) {
      final current = err.current;
      if (current == null && !err.refused) rethrow;
      if (current != null) {
        final server = await _place(entry, current);
        final known = [?_decode(entry.base), ?_decode(entry.sent)];
        // Nothing the person didn't see: an edit from here that did arrive, or a change of position.
        final seen = known.any((record) => changedFields(type, record, server).isEmpty);
        return _db.transaction(() async {
          await _setVersion(recordId, current['version']);
          if (seen) return _updateEntry(recordId, OutboxCompanion(base: Value(jsonEncode(server)), sent: const Value(null)));
          await _data.putRecord(type, server);
          await _removeEntry(recordId);
          await _addConflict(entry, ConflictKind.deleted, mine: server);
        }).then((_) => seen ? null : _changed());
      }
      if (!err.notFound) return _reject(entry, err, _decode(entry.base) ?? _decode(entry.sent)!);
    }
    await _db.transaction(() async {
      await _removeEntry(recordId);
      await (_db.delete(_db.recordVersions)..where((row) => row.recordId.equals(recordId))).go();
    });
  }

  /// Gives up on an edit the server refused, putting back what the server has.
  Future<void> _reject(OutboxRow entry, ApiException error, Json sent) async {
    final OutboxRow(:type, :recordId) = entry;
    await _db.transaction(() async {
      final mine = await _data.record(type, recordId) ?? sent;
      final base = _decode(entry.base);
      if (base != null && !error.notFound) {
        await _data.putRecord(type, base);
      } else if (type != RecordType.month) {
        await _data.removeRecord(type, recordId);
      }
      // A month that is gone stays until the snapshot after the outbox is empty: its own spends and
      // items may still have edits to send, and each of those has to end up in the list.
      if (error.notFound) _stale = true;
      await _removeEntry(recordId);
      final message = !error.notFound
          ? 'O servidor não aceitou a alteração: ${error.message}'
          : (entry.op == OutboxOp.create ? 'O mês foi excluído em outro lugar.' : 'Foi excluído em outro lugar.');
      await _addConflict(entry, ConflictKind.rejected, mine: mine, lost: base == null ? const {} : changedFields(type, base, mine), message: message);
    });
    _changed();
  }

  Json? _decode(String? json) => json == null ? null : jsonDecode(json) as Json;

  /* --------------------------------- Conflicts ------------------------------ */

  Future<void> _addConflict(OutboxRow entry, ConflictKind kind, {required Json mine, Json lost = const {}, String? message}) =>
      _db.into(_db.conflicts).insert(ConflictsCompanion.insert(
            recordId: entry.recordId,
            type: entry.type,
            kind: kind,
            year: Value(entry.year),
            month: Value(entry.month),
            mine: jsonEncode(mine),
            lost: jsonEncode(lost),
            message: Value(message),
          ));

  /// Lists an edit to a month instead of making it: a sync brought another value for the same
  /// fields while the person was still typing.
  Future<void> leaveForReview(int year, int month, Json edit) async {
    await _ready();
    final id = await _data.monthId(year, month);
    final current = await _data.record(RecordType.month, id);
    await _db.into(_db.conflicts).insert(ConflictsCompanion.insert(
          recordId: id,
          type: RecordType.month,
          kind: ConflictKind.edited,
          year: Value(year),
          month: Value(month),
          mine: jsonEncode({...?current, ...edit}),
          lost: jsonEncode(edit),
        ));
    await recount();
  }

  /// The edits that lost to the server, oldest first, each with the record as it is now.
  Future<List<({ConflictRow conflict, Json? current})>> conflictList() async {
    await _ready();
    final rows = await (_db.select(_db.conflicts)..orderBy([(row) => OrderingTerm.asc(row.id)])).get();
    return [for (final row in rows) (conflict: row, current: await _data.record(row.type, row.recordId))];
  }

  /// Makes the edit again, on the record as it is now.
  Future<void> useMine(ConflictRow conflict) async {
    final ConflictRow(:type, :recordId, :year, :month) = conflict;
    await _write(() async {
      final current = await _data.record(type, recordId);
      if (current != null && conflict.kind == ConflictKind.edited) {
        await _data.putRecord(type, {...current, ..._decode(conflict.lost)!});
        await _queueUpdate(type, recordId, year, month, current);
      } else if (current != null && conflict.kind == ConflictKind.deleted) {
        await _data.removeRecord(type, recordId);
        await _queueDelete(type, recordId, year, month, current);
      }
      await _removeConflict(conflict.id);
    });
    _changed();
  }

  /// Leaves the record as the server has it.
  Future<void> dismiss(ConflictRow conflict) async {
    await _removeConflict(conflict.id);
    await recount();
  }

  Future<void> _removeConflict(int id) => (_db.delete(_db.conflicts)..where((row) => row.id.equals(id))).go();

  /* ----------------------------------- Edits -------------------------------- */

  /// Saves an edit together with its outbox row, then sends it behind.
  Future<T> _write<T>(Future<T> Function() body) async {
    await _ready();
    final result = await _db.transaction(body);
    await recount();
    _push();
    return result;
  }

  Future<void> _queueCreate(RecordType type, String id, int? year, int? month) => _db.into(_db.outbox).insert(
        OutboxCompanion.insert(recordId: id, type: type, op: OutboxOp.create, year: Value(year), month: Value(month)),
      );

  /// [before] is the record as it was before the edit. One already in the outbox keeps its row: the
  /// new values go out with the ones still waiting.
  Future<void> _queueUpdate(RecordType type, String id, int? year, int? month, Json before) => _db.into(_db.outbox).insert(
        OutboxCompanion.insert(recordId: id, type: type, op: OutboxOp.update, year: Value(year), month: Value(month), base: Value(jsonEncode(before))),
        mode: InsertMode.insertOrIgnore,
      );

  Future<void> _queueDelete(RecordType type, String id, int? year, int? month, Json before) async {
    final entry = await _entry(id);
    if (entry == null) {
      await _db.into(_db.outbox).insert(
            OutboxCompanion.insert(recordId: id, type: type, op: OutboxOp.delete, year: Value(year), month: Value(month), base: Value(jsonEncode(before))),
          );
    } else if (entry.op == OutboxOp.create && entry.sent == null) {
      // It never left the device.
      await _removeEntry(id);
    } else {
      await _updateEntry(id, const OutboxCompanion(op: Value(OutboxOp.delete)));
    }
  }

  Future<T> _update<T>(RecordType type, String id, Future<T> Function() edit, {int? year, int? month}) => _write(() async {
        final before = await _data.record(type, id);
        final result = await edit();
        // The edit throws for a record that isn't there.
        await _queueUpdate(type, id, year, month, before!);
        return result;
      });

  Future<void> _delete(RecordType type, String id, Future<void> Function() delete, {int? year, int? month}) => _write(() async {
        final before = await _data.record(type, id);
        await delete();
        await _queueDelete(type, id, year, month, before!);
      });

  @override
  Future<MonthDetail> updateMonth(int year, int month, Json patch) async {
    await _ready();
    final id = await _data.monthId(year, month);
    await _update(RecordType.month, id, () => _data.patchMonth(year, month, patch), year: year, month: month);
    return _data.month(year, month);
  }

  @override
  Future<MonthItem> addItem(int year, int month, Json body) => _write(() async {
        final item = await _data.addItem(year, month, body);
        await _queueCreate(RecordType.monthItem, item.id, year, month);
        return item;
      });

  @override
  Future<MonthItem> updateItem(int year, int month, String id, Json patch) =>
      _update(RecordType.monthItem, id, () => _data.updateItem(year, month, id, patch), year: year, month: month);

  @override
  Future<void> deleteItem(int year, int month, String id) =>
      _delete(RecordType.monthItem, id, () => _data.deleteItem(year, month, id), year: year, month: month);

  @override
  Future<DailySpend> addSpend(int year, int month, Json body) => _write(() async {
        final spend = await _data.addSpend(year, month, body);
        await _queueCreate(RecordType.dailySpend, spend.id, year, month);
        return spend;
      });

  @override
  Future<DailySpend> updateSpend(int year, int month, String id, Json patch) =>
      _update(RecordType.dailySpend, id, () => _data.updateSpend(year, month, id, patch), year: year, month: month);

  @override
  Future<void> deleteSpend(int year, int month, String id) =>
      _delete(RecordType.dailySpend, id, () => _data.deleteSpend(year, month, id), year: year, month: month);

  @override
  Future<TemplateItem> addTemplateItem(Json body) => _write(() async {
        final item = await _data.addTemplateItem(body);
        await _queueCreate(RecordType.templateItem, item.id, null, null);
        return item;
      });

  @override
  Future<TemplateItem> updateTemplateItem(String id, Json patch) =>
      _update(RecordType.templateItem, id, () => _data.updateTemplateItem(id, patch));

  @override
  Future<void> deleteTemplateItem(String id) => _delete(RecordType.templateItem, id, () => _data.deleteTemplateItem(id));

  /* ----------------------------------- Reads -------------------------------- */

  @override
  Future<List<MonthListEntry>> months() => _ready().then((_) => _data.months());

  @override
  Future<MonthDetail> month(int year, int month) => _ready().then((_) => _data.month(year, month));

  @override
  Future<List<UserCurrency>> currencies() => _ready().then((_) => _data.currencies());

  @override
  Future<TemplateDetail> template() => _ready().then((_) => _data.template());

  @override
  Future<LiveRates> liveRates({Currency? base}) async {
    await _ready();
    return base == null ? _data.liveRates() : _rates.refresh(base);
  }

  /* -------------------------------- Online only ----------------------------- */

  /// Sends the edits first, so the server acts on what is on screen, and brings the result.
  Future<T> _online<T>(Future<T> Function() request) async {
    await _ready();
    final owner = _owner;
    return _exclusive(() async {
      await _drain();
      // It waited its turn, and the request goes out as whoever is signed in by now.
      if (owner == null || Session.instance.userId != owner) throw ApiException('A sessão terminou.', status: 401);
      final T result;
      try {
        result = await request();
      } catch (_) {
        // Sending the edits may have shown that the copy is old, such as a month deleted elsewhere.
        if (_stale) _push();
        rethrow;
      }
      try {
        await _refresh();
      } catch (_) {
        // It was done all the same; the copy catches up when the server can be reached.
        _stale = true;
        if (_owner != null) _tryLater();
      }
      return result;
    });
  }

  @override
  Future<void> createMonth(int year, int month, String source, {Currency? mainCurrency}) =>
      _online(() => Api.instance.createMonth(year, month, source, mainCurrency: mainCurrency));

  @override
  Future<void> deleteMonth(int year, int month) => _online(() => Api.instance.deleteMonth(year, month));

  @override
  Future<TemplateItem> promoteItem(int year, int month, String id) => _online(() => Api.instance.promoteItem(year, month, id));

  @override
  Future<List<TemplateItem>> reorderTemplate(List<String> ids) => _online(() => Api.instance.reorderTemplate(ids));

  @override
  Future<void> addCurrency(Currency currency) => _online(() => Api.instance.addCurrency(currency));

  @override
  Future<List<UserCurrency>> updateCurrency(Currency currency, Json patch) => _online(() => Api.instance.updateCurrency(currency, patch));

  @override
  Future<List<UserCurrency>> replaceCurrencies({required List<Currency> enabled, List<Currency> disabled = const [], required Currency main}) =>
      _online(() => Api.instance.replaceCurrencies(enabled: enabled, disabled: disabled, main: main));

  @override
  Future<void> deleteCurrency(Currency currency) => _online(() => Api.instance.deleteCurrency(currency));

  @override
  Future<void> clearData() => _online(Api.instance.clearData);

  /// Forgets the state between tests.
  @visibleForTesting
  Future<void> reset() async {
    detach();
    await _tail;
    await _local?.db.close();
    _local = null;
  }
}
