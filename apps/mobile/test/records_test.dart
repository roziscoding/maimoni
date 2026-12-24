import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maimoni/data/database.dart';
import 'package:maimoni/data/records.dart';

void main() {
  const base = {'name': 'Luz', 'currency': 'EUR', 'kind': 'expense', 'amount': 5.0, 'expression': null, 'paid': false, 'needsReview': true};

  test('a merge takes an amount and its expression from the same side', () {
    final (:record, :lost) = mergeRecord(
      RecordType.monthItem,
      base: base,
      mine: {...base, 'amount': 6.0, 'expression': '2+4', 'needsReview': false},
      theirs: {...base, 'amount': 7.0, 'position': 3},
    );

    expect(record, {...base, 'amount': 7.0, 'needsReview': false, 'position': 3});
    expect(lost, {'amount': 6.0, 'expression': '2+4'});
  });

  test('the same change made on both sides is not a conflict', () {
    const month = {'lockedRates': <String, double>{}, 'activeDay': null, 'note': null};
    final locked = {...month, 'lockedRates': {'BRL': 6.0}};

    final (:record, :lost) = mergeRecord(RecordType.month, base: month, mine: {...month, 'lockedRates': {'BRL': 6.0}}, theirs: locked);

    expect(record, locked);
    expect(lost, isEmpty);
  });

  test('a database from before accounts were kept on the device keeps its data', () async {
    final folder = await Directory.systemTemp.createTemp('maimoni');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/maimoni.sqlite');
    final old = LocalDatabase(NativeDatabase(file));
    await old.into(old.currencies).insert(CurrenciesCompanion.insert(code: 'EUR', main: const Value(true)));
    for (final table in ['record_versions', 'outbox', 'conflicts']) {
      await old.customStatement('DROP TABLE $table');
    }
    await old.customStatement('PRAGMA user_version = 1');
    await old.close();

    final db = LocalDatabase(NativeDatabase(file));
    addTearDown(db.close);

    expect((await db.select(db.currencies).get()).single.code, 'EUR');
    expect(await db.select(db.outbox).get(), isEmpty);
    expect(await db.select(db.recordVersions).get(), isEmpty);
    expect(await db.select(db.conflicts).get(), isEmpty);
  });
}
