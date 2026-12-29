import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:maimoni/api/client.dart';
import 'package:maimoni/api/models.dart';
import 'package:maimoni/data/account_repository.dart';
import 'package:maimoni/data/database.dart';
import 'package:maimoni/state/session.dart';

import 'local_repository_test.dart' show json, memoryDatabase;

const _path = '/months/2026/10';

/// The server's rules for the records the app sends, over one month kept in memory.
class _Server {
  String userId = 'u1';
  bool offline = false;

  /// Answers to lose: the request is carried out, but the app never hears of it.
  int dropped = 0;

  /// Whether the month was deleted, with everything in it.
  bool deleted = false;

  /// Answers 500 to every request about this record.
  String? broken;

  /// Loses the connection for snapshots only.
  bool snapshotsFail = false;

  /// Holds every snapshot until it completes.
  Completer<void>? snapshotGate;
  final requests = <String>[];

  final month = <String, dynamic>{
    'id': 'm1',
    'year': 2026,
    'month': 10,
    'mainCurrency': 'EUR',
    'lockedRates': <String, dynamic>{},
    'activeDay': null,
    'note': null,
    'createdAt': '2026-10-01T00:00:00.000Z',
    'version': 1,
  };
  final items = <String, Json>{
    'i1': {
      'id': 'i1', 'monthId': 'm1', 'templateItemId': 't1', 'name': 'Aluguel', 'currency': 'EUR', 'kind': 'expense',
      'amount': 900, 'expression': null, 'paid': false, 'needsReview': false, 'position': 0, 'version': 1, //
    },
  };
  final spends = <String, Json>{};
  final template = <String, Json>{
    't1': {
      'id': 't1', 'name': 'Aluguel', 'currency': 'EUR', 'kind': 'expense', 'amount': 900, 'expression': null,
      'variable': false, 'position': 0, 'version': 1, //
    },
  };

  /// A change made somewhere else, such as on the web.
  void change(Json record, Json patch) => record
    ..addAll(patch)
    ..['version'] = (record['version'] as int) + 1;

  Future<http.Response> serve(http.Request request) async {
    if (offline) throw http.ClientException('offline');
    final path = request.url.path.replaceFirst('/api', '');
    requests.add('${request.method} $path');
    final response = await _answer(request, path);
    if (request.method != 'GET' && dropped > 0) {
      dropped--;
      throw http.ClientException('lost');
    }
    return response;
  }

  Future<http.Response> _answer(http.Request request, String path) async {
    final notFound = json({'error': 'Not found'}, status: 404);
    if (broken != null && path.endsWith(broken!)) return json({'error': 'Internal server error'}, status: 500);
    if (path == '/sync/snapshot') {
      if (snapshotsFail) throw http.ClientException('offline');
      final body = jsonEncode({
        'userId': userId,
        'currencies': [
          {'currency': 'EUR', 'enabled': true, 'main': true},
        ],
        'template': [...template.values],
        'months': [
          if (!deleted) {...month, 'items': [...items.values], 'spends': [...spends.values]},
        ],
      });
      await snapshotGate?.future;
      return http.Response(body, 200, headers: {'content-type': 'application/json; charset=utf-8'});
    }
    if (path == '/rates/live') {
      return json({'base': 'EUR', 'rates': {'BRL': 6}, 'source': 'frankfurter', 'fetchedAt': '2026-10-01T00:00:00.000Z', 'stale': false});
    }
    if (deleted && path.startsWith(_path)) return notFound;
    final body = request.body.isEmpty ? <String, dynamic>{} : jsonDecode(request.body) as Json;
    if (path == _path) return _change(request, month, body, () => {'month': month, 'items': [], 'spends': [], 'rates': null, 'rateError': null});
    final segments = path.split('/');
    final records = path.startsWith('$_path/spends')
        ? spends
        : path.startsWith('$_path/items')
            ? items
            : path.startsWith('/template/items')
                ? template
                : null;
    if (records == null) return notFound;
    if (request.method == 'POST') {
      final id = body['id'] as String;
      final existing = records[id];
      if (existing != null) return json(existing);
      return json(
        records[id] = {
          'monthId': month['id'], 'templateItemId': null, 'paid': false, 'needsReview': false, 'variable': false, 'position': records.length,
          'createdAt': '2026-10-02T00:00:00.000Z', ...body, 'version': 1, //
        },
        status: 201,
      );
    }
    final record = records[segments.last];
    if (record == null) return notFound;
    final response = _change(request, record, body, () => record);
    if (request.method == 'DELETE' && response.statusCode == 204) {
      records.remove(record['id']);
      // What the foreign key does, version included.
      for (final item in items.values.where((item) => item['templateItemId'] == record['id'])) {
        change(item, {'templateItemId': null});
      }
    }
    return response;
  }

  http.Response _change(http.Request request, Json record, Json body, Object Function() answer) {
    final expected = body.remove('version') ?? int.tryParse(request.url.queryParameters['version'] ?? '');
    final id = body.remove('id');
    if (id != null && id != record['id']) return json({'error': 'Month not found'}, status: 404);
    if (expected != null && expected != record['version']) return json({'error': 'conflict', 'current': record}, status: 409);
    if (request.method == 'DELETE') return http.Response('', 204);
    change(record, body);
    return json(answer());
  }
}

void main() {
  final account = AccountRepository.instance;
  late _Server server;
  late LocalDatabase db;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await account.reset();
    Session.instance.clear();
    server = _Server();
    db = memoryDatabase();
    account.openDatabase = () => db;
    Api.instance.httpClient = MockClient((request) => server.serve(request));
    Session.instance.setToken('t');
    await account.months();
  });
  tearDown(() async {
    await account.reset();
    Session.instance.clear();
  });

  Future<MonthDetail> october() => account.month(2026, 10);
  Future<MonthItem> rent() async => (await october()).items.singleWhere((item) => item.id == 'i1');

  /// Waits for the edits to be sent, without the pull that [AccountRepository.sync] does after them.
  Future<void> sent() async {
    while (account.pending > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  test('offline, a new start opens what the last sync brought', () async {
    server.offline = true;
    account.detach();

    final detail = await october();

    expect(detail.items.single.name, 'Aluguel');
    expect((await account.template()).items.single.name, 'Aluguel');
  });

  test('the session read from the device says whose the copy is, and its rates are there offline', () async {
    await october();
    server.offline = true;
    account.detach();
    // What a new start does, with only what was stored to go by.
    final token = Session.instance.token;
    await Session.instance.setUserId(null);
    FlutterSecureStorage.setMockInitialValues({'session_token': token!, 'session_user_id': 'u1'});
    await Session.instance.load();

    final detail = await october();

    expect(detail.rates?.rates[Currency.brl], 6);
    expect(detail.rateError, isNull);
  });

  test('after signing in, the first read waits for the server and fails without it', () async {
    Session.instance.clear();
    account.detach();
    await db.delete(db.meta).go();
    Session.instance.setToken('t');
    server.offline = true;

    await expectLater(account.months(), throwsA(isA<ApiException>()));

    server.offline = false;
    expect(await account.months(), hasLength(1));
    expect(Session.instance.userId, 'u1');
  });

  test('edits made offline are kept and reach the server in the next sync', () async {
    server.offline = true;
    final spend = await account.addSpend(2026, 10, {'day': 3, 'amount': 12.5, 'note': 'Mercado'});
    await account.updateSpend(2026, 10, spend.id, {'amount': 15});
    await account.updateItem(2026, 10, 'i1', {'paid': true});
    await account.updateMonth(2026, 10, {'activeDay': 4});
    await account.deleteTemplateItem('t1');
    expect(account.pending, 4);

    server.offline = false;
    await account.sync();

    expect(account.pending, 0);
    expect(server.spends[spend.id], containsPair('amount', 15));
    expect(server.spends, hasLength(1));
    expect(server.items['i1'], containsPair('paid', true));
    expect(server.month, containsPair('activeDay', 4));
    expect(server.template, isEmpty);
  });

  test('two edits to the same record, one sent while the other is made, are not a conflict', () async {
    await account.updateItem(2026, 10, 'i1', {'amount': 950});
    await account.updateItem(2026, 10, 'i1', {'amount': 960});
    await sent();

    expect(server.items['i1'], containsPair('amount', 960));
    expect(account.conflicts, 0);
  });

  test('what was made and deleted offline never reaches the server', () async {
    server.offline = true;
    final spend = await account.addSpend(2026, 10, {'day': 3, 'amount': 12.5});
    // The failed try may have reached the server, so only one that was never tried is dropped.
    await db.update(db.outbox).write(const OutboxCompanion(sent: Value(null)));
    await account.deleteSpend(2026, 10, spend.id);

    expect(account.pending, 0);
  });

  group('when only the answer is lost', () {
    test('a new record is not added twice, and later edits to it still go out', () async {
      server.dropped = 1;
      final spend = await account.addSpend(2026, 10, {'day': 3, 'amount': 12.5});
      await account.updateSpend(2026, 10, spend.id, {'amount': 15});

      await account.sync();

      expect(server.spends, hasLength(1));
      expect(server.spends.values.single, containsPair('amount', 15));
      expect(account.conflicts, 0);
    });

    test('an edit made after it is not taken for a conflict', () async {
      server.dropped = 1;
      await account.updateItem(2026, 10, 'i1', {'amount': 950});
      await account.updateItem(2026, 10, 'i1', {'amount': 960});

      await account.sync();

      expect(server.items['i1'], containsPair('amount', 960));
      expect(account.conflicts, 0);
    });

    test('a change elsewhere to another field does not turn it into a conflict', () async {
      server.dropped = 1;
      await account.updateItem(2026, 10, 'i1', {'amount': 950});
      while (!account.stalled) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      server.change(server.items['i1']!, {'name': 'Aluguel novo'});
      await account.updateItem(2026, 10, 'i1', {'amount': 960});

      await account.sync();

      expect(server.items['i1'], allOf(containsPair('amount', 960), containsPair('name', 'Aluguel novo')));
      expect(account.conflicts, 0);
    });

    test('a deletion made after it goes through', () async {
      server.dropped = 1;
      await account.updateItem(2026, 10, 'i1', {'amount': 950});
      await account.deleteItem(2026, 10, 'i1');

      await account.sync();

      expect(server.items, isEmpty);
      expect(account.conflicts, 0);
    });
  });

  group('a record changed elsewhere', () {
    test('keeps both changes when they are to different fields', () async {
      server.change(server.items['i1']!, {'amount': 1000});

      await account.updateItem(2026, 10, 'i1', {'paid': true});
      await sent();

      expect(server.items['i1'], allOf(containsPair('amount', 1000), containsPair('paid', true)));
      expect((await rent()).amount, 1000);
      expect(account.conflicts, 0);
    });

    test('keeps the server\'s value of a field both changed, and can take the one from here', () async {
      server.change(server.items['i1']!, {'amount': 1000});
      await account.updateItem(2026, 10, 'i1', {'amount': 950, 'paid': true});
      await sent();
      expect((await rent()).amount, 1000);
      expect((await rent()).paid, isTrue);
      expect(account.conflicts, 1);

      final (:conflict, :current) = (await account.conflictList()).single;
      expect(current, containsPair('amount', 1000));
      expect(jsonDecode(conflict.lost), {'amount': 950, 'expression': null});
      await account.useMine(conflict);
      await sent();

      expect(server.items['i1'], containsPair('amount', 950));
      expect(account.conflicts, 0);
    });

    test('is not deleted without asking', () async {
      server.change(server.items['i1']!, {'amount': 1000});

      await account.deleteItem(2026, 10, 'i1');
      await sent();

      expect((await rent()).amount, 1000);
      expect(server.items, isNotEmpty);
      await account.useMine((await account.conflictList()).single.conflict);
      await sent();
      expect(server.items, isEmpty);
    });

    test('is deleted when only its position changed', () async {
      server.change(server.items['i1']!, {'position': 7});

      await account.deleteItem(2026, 10, 'i1');
      await sent();

      expect(server.items, isEmpty);
      expect(account.conflicts, 0);
    });

    test('that was deleted there goes to the list, without holding the other edits', () async {
      server.offline = true;
      await account.updateItem(2026, 10, 'i1', {'paid': true});
      final spend = await account.addSpend(2026, 10, {'day': 3, 'amount': 12.5});
      server.items.clear();
      server.offline = false;

      await account.sync();

      expect(server.spends.keys, [spend.id]);
      expect((await october()).items, isEmpty);
      final entry = (await account.conflictList()).single;
      expect(entry.conflict.kind, ConflictKind.rejected);
      expect(entry.current, isNull);
      await account.dismiss(entry.conflict);
      expect(account.conflicts, 0);
    });
  });

  test('a month deleted and made again elsewhere takes the spends made offline, not the edits to the old one', () async {
    server.offline = true;
    final spend = await account.addSpend(2026, 10, {'day': 3, 'amount': 12.5});
    await account.updateMonth(2026, 10, {'activeDay': 4});
    server.month['id'] = 'm2';
    server.items.clear();
    server.offline = false;

    await account.updateSpend(2026, 10, spend.id, {'amount': 15});
    await sent();
    // The push that found the other month brings it, with no sync asked for.
    while ((await october()).month.id != 'm2') {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }

    expect(server.spends.values.single, allOf(containsPair('amount', 15), containsPair('monthId', 'm2')));
    expect(server.month, containsPair('activeDay', null));
    expect((await october()).spends.single.amount, 15);
    expect(jsonDecode((await account.conflictList()).single.conflict.lost), {'activeDay': 4});
  });

  test('a value the server emptied is emptied here too', () async {
    server.change(server.month, {'note': 'antiga'});
    await account.sync();
    server.offline = true;
    await account.updateMonth(2026, 10, {'note': 'a minha'});
    server
      ..change(server.month, {'note': null})
      ..offline = false;

    await account.updateMonth(2026, 10, {'activeDay': 4});
    await sent();

    expect((await october()).month.note, isNull);
    expect(account.conflicts, 1);
  });

  test('rates are stale from the moment the server can\'t be asked for new ones', () async {
    expect((await account.liveRates(base: Currency.eur)).stale, isFalse);
    server.offline = true;
    expect((await account.liveRates(base: Currency.eur)).stale, isTrue);

    expect((await october()).rates?.stale, isTrue);

    server.offline = false;
    await account.liveRates(base: Currency.eur);
    expect((await october()).rates?.stale, isFalse);
  });

  test('an edit in a month deleted elsewhere goes to the list, and the month leaves the device', () async {
    server.deleted = true;

    await account.updateItem(2026, 10, 'i1', {'paid': true});
    while ((await account.months()).isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }

    expect(account.conflicts, 1);
  });

  test('an edit the server fails on does not hold the others', () async {
    server.offline = true;
    await account.updateItem(2026, 10, 'i1', {'paid': true});
    final spend = await account.addSpend(2026, 10, {'day': 3, 'amount': 12.5});
    server
      ..offline = false
      ..broken = 'i1';

    await expectLater(account.sync(), throwsA(isA<ApiException>()));

    expect(server.spends.keys, [spend.id]);
    expect(account.pending, 1);
    expect(account.stalled, isTrue);
  });

  test('an online action that worked is not reported as failed when the snapshot after it is lost', () async {
    server.snapshotsFail = true;

    await account.deleteMonth(2026, 10);

    expect(server.requests, contains('DELETE $_path'));
  });

  test('discarding deletes the copy at once, even with a request on its way', () async {
    server.snapshotGate = Completer();
    final syncing = account.sync();
    while (!server.requests.skip(1).contains('GET /sync/snapshot')) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }

    await account.discard();

    expect(await db.select(db.months).get(), isEmpty);
    server.snapshotGate!.complete();
    await syncing;
    // The snapshot was written back, and is deleted once more.
    while ((await db.select(db.months).get()).isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  });

  test('a proxy error while the server is down does not throw edits away', () async {
    Api.instance.httpClient = MockClient((_) async => http.Response('404 page not found', 404));
    await account.updateItem(2026, 10, 'i1', {'paid': true});

    await expectLater(account.sync(), throwsA(isA<ApiException>()));

    expect(account.pending, 1);
    expect(account.stalled, isTrue);
    expect((await rent()).paid, isTrue);
  });

  test('an edit made while a snapshot is on its way survives it', () async {
    server.snapshotGate = Completer();
    final syncing = account.sync();
    while (!server.requests.skip(1).contains('GET /sync/snapshot')) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }

    await account.updateItem(2026, 10, 'i1', {'paid': true});
    server.snapshotGate!.complete();
    await syncing;

    expect((await rent()).paid, isTrue);
    expect(server.items['i1'], containsPair('paid', true));
  });

  test('online actions send the edits first and are refused offline', () async {
    server.offline = true;
    await account.updateItem(2026, 10, 'i1', {'paid': true});

    await expectLater(account.deleteMonth(2026, 11), throwsA(isA<ApiException>()));

    expect(server.items['i1'], containsPair('paid', false));
    expect(account.pending, 1);
  });

  test('an online action refused by a month deleted elsewhere still brings what the server has', () async {
    server.offline = true;
    await account.updateItem(2026, 10, 'i1', {'paid': true});
    server
      ..deleted = true
      ..offline = false;

    await expectLater(account.deleteMonth(2026, 10), throwsA(isA<ApiException>()));

    while ((await account.months()).isNotEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  });

  test('an online action still waiting its turn does not run as whoever signs in next', () async {
    server.snapshotGate = Completer();
    final syncing = account.sync();
    while (!server.requests.skip(1).contains('GET /sync/snapshot')) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    final deleting = expectLater(account.deleteMonth(2026, 10), throwsA(isA<ApiException>()));
    await Future<void>.delayed(const Duration(milliseconds: 5));

    Session.instance.clear();
    account.detach();
    server.userId = 'u2';
    Session.instance.setToken('t2');
    server.snapshotGate!.complete();
    await syncing;
    await deleting;

    expect(server.requests, isNot(contains('DELETE $_path')));
  });

  group('another session', () {
    Future<void> leaveUnsent() async {
      server.offline = true;
      await account.updateItem(2026, 10, 'i1', {'paid': true});
      Session.instance.clear(expired: true);
      account.detach();
      server.offline = false;
      Session.instance.setToken('t2');
    }

    test('only the account with retained edits needs recovery before import', () async {
      await leaveUnsent();
      expect(await account.needsRecovery('other'), isFalse);
      expect(await account.needsRecovery('u1'), isTrue);
      await account.sync();
      expect(await account.needsRecovery('u1'), isFalse);
    });

    test('of the same account sends what was left', () async {
      await leaveUnsent();

      expect((await rent()).paid, isTrue);
      await account.sync();

      expect(server.items['i1'], containsPair('paid', true));
    });

    test('of the same account brings what changed meanwhile, once what was left is sent', () async {
      await leaveUnsent();
      server.change(server.template['t1']!, {'name': 'Aluguel novo'});

      while ((await account.template()).items.single.name != 'Aluguel novo') {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }

      expect(server.items['i1'], containsPair('paid', true));
    });

    test('that can\'t reach the server still counts what was left, so signing out asks about it', () async {
      await leaveUnsent();
      server.offline = true;

      await expectLater(account.months(), throwsA(isA<ApiException>()));

      expect(account.pending, 1);
    });

    test('that ends while its copy is being written does not leave its user for the next one', () async {
      Session.instance.clear();
      account.detach();
      await account.discard();
      Session.instance.setToken('t2');
      server
        ..requests.clear()
        ..snapshotGate = Completer();
      final opening = expectLater(account.months(), throwsA(isA<ApiException>()));
      while (server.requests.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      // Something else has the database, so the copy waits to be written.
      final busy = Completer<void>();
      final other = db.transaction(() => busy.future);
      server.snapshotGate!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      Session.instance.clear(expired: true);
      account.detach();
      busy.complete();
      await other;
      await opening;

      expect(Session.instance.userId, isNull);
    });

    test('of another account asks before dropping what was left, and never sends it', () async {
      await leaveUnsent();
      server.userId = 'u2';
      final asked = <int>[];
      account.confirmDiscard = (pending) async {
        asked.add(pending);
        return true;
      };

      expect((await rent()).paid, isFalse);

      expect(asked, [1]);
      expect(server.items['i1'], containsPair('paid', false));
    });

    test('of another account ends when the person keeps what was left', () async {
      await leaveUnsent();
      server.userId = 'u2';
      account.confirmDiscard = (_) async => false;

      await expectLater(account.months(), throwsA(isA<ApiException>()));

      expect(Session.instance.signedIn, isFalse);
      expect(await db.select(db.outbox).get(), hasLength(1));
    });
  });
}
