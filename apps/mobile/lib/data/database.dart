import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import 'backup.dart';
import 'records.dart';

part 'database.g.dart';

/// Opens the database file on the device, in the folder [databaseFolder] picks.
LocalDatabase openLocalDatabase() => LocalDatabase(driftDatabase(
      name: 'maimoni',
      native: const DriftNativeOptions(databaseDirectory: databaseFolder),
    ));

/// Opens the copy of the signed in account's data. The same tables in a file of its own, which the
/// system never backs up: the server has the data.
LocalDatabase openAccountDatabase() => LocalDatabase(driftDatabase(
      name: 'maimoni',
      native: const DriftNativeOptions(databaseDirectory: accountFolder),
    ));

/*
 * The data. The tables mirror the server's (apps/backend/src/db/schema.ts) without the owner: the
 * whole database belongs to whoever holds the device, or to the account signed in.
 */

/// The currencies the person works with. Exactly one of them is the main one.
@DataClassName('CurrencyRow')
class Currencies extends Table {
  TextColumn get code => text()();
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();
  BoolColumn get main => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {code};
}

@DataClassName('TemplateItemRow')
class TemplateItems extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get currency => text()();
  TextColumn get kind => text()();
  RealColumn get amount => real().nullable()();
  TextColumn get expression => text().nullable()();
  BoolColumn get variable => boolean().withDefault(const Constant(false))();
  IntColumn get position => integer()();
  TextColumn get createdAt => text()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('MonthRow')
class Months extends Table {
  TextColumn get id => text()();
  IntColumn get year => integer()();
  IntColumn get month => integer()();
  TextColumn get mainCurrency => text()();

  /// JSON map of currency code to rate.
  TextColumn get lockedRates => text().withDefault(const Constant('{}'))();
  IntColumn get activeDay => integer().nullable()();
  TextColumn get note => text().nullable()();
  TextColumn get createdAt => text()();

  @override
  Set<Column> get primaryKey => {id};

  @override
  List<Set<Column>> get uniqueKeys => [
        {year, month},
      ];
}

@DataClassName('MonthItemRow')
class MonthItems extends Table {
  TextColumn get id => text()();
  TextColumn get monthId => text().references(Months, #id, onDelete: KeyAction.cascade)();
  TextColumn get templateItemId => text().nullable().references(TemplateItems, #id, onDelete: KeyAction.setNull)();
  TextColumn get name => text()();
  TextColumn get currency => text()();
  TextColumn get kind => text()();
  RealColumn get amount => real().nullable()();
  TextColumn get expression => text().nullable()();
  BoolColumn get paid => boolean().withDefault(const Constant(false))();
  BoolColumn get needsReview => boolean().withDefault(const Constant(false))();
  IntColumn get position => integer()();
  TextColumn get createdAt => text()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('DailySpendRow')
class DailySpends extends Table {
  TextColumn get id => text()();
  TextColumn get monthId => text().references(Months, #id, onDelete: KeyAction.cascade)();
  IntColumn get day => integer()();
  TextColumn get currency => text()();
  RealColumn get amount => real()();
  TextColumn get expression => text().nullable()();
  TextColumn get note => text().nullable()();
  TextColumn get createdAt => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// The last rates fetched for each base currency, served as stale when the providers can't be reached.
class StoredRates extends Table {
  TextColumn get base => text()();

  /// JSON map of currency code to rate.
  TextColumn get rates => text()();
  TextColumn get source => text()();
  TextColumn get fetchedAt => text()();

  @override
  Set<Column> get primaryKey => {base};
}

/// Loose settings that travel with the data, such as whether the first-run setup is done.
@DataClassName('MetaRow')
class Meta extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/*
 * What an account's copy keeps besides the data (account_repository.dart). The local mode has the
 * tables too, always empty.
 */

/// The version the server gave each record, by record id. One made here has none until it is sent.
@DataClassName('RecordVersionRow')
class RecordVersions extends Table {
  TextColumn get recordId => text()();
  IntColumn get version => integer()();

  @override
  Set<Column> get primaryKey => {recordId};
}

enum OutboxOp { create, update, delete }

/// Edits the server doesn't have yet, one row per record however many times it was edited. The new
/// values are the record's own row; this only has what the server is known to have.
@DataClassName('OutboxRow')
class Outbox extends Table {
  /// The order they are sent in.
  IntColumn get seq => integer().autoIncrement()();
  TextColumn get recordId => text().unique()();
  TextColumn get type => textEnum<RecordType>()();
  TextColumn get op => textEnum<OutboxOp>()();

  /// The month the record is in; null for a template item.
  IntColumn get year => integer().nullable()();
  IntColumn get month => integer().nullable()();

  /// JSON of the record as the server last answered it; null for one it never answered.
  TextColumn get base => text().nullable()();

  /// JSON of the record as last sent, while the answer is unknown: the server may or may not have it.
  TextColumn get sent => text().nullable()();
}

enum ConflictKind {
  /// Both sides changed the same fields; the server's values were kept.
  edited,

  /// Deleted here and changed there; it was put back.
  deleted,

  /// The server refused the edit for good.
  rejected,
}

/// Edits that lost to the server, waiting for the person to look at them.
@DataClassName('ConflictRow')
class Conflicts extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get recordId => text()();
  TextColumn get type => textEnum<RecordType>()();
  TextColumn get kind => textEnum<ConflictKind>()();
  IntColumn get year => integer().nullable()();
  IntColumn get month => integer().nullable()();

  /// JSON of the whole record as it was here.
  TextColumn get mine => text()();

  /// JSON of the fields that lost, which "use mine" writes back for an edit. Empty when it was the whole record.
  TextColumn get lost => text()();
  TextColumn get message => text().nullable()();
}

@DriftDatabase(tables: [Currencies, TemplateItems, Months, MonthItems, DailySpends, StoredRates, Meta, RecordVersions, Outbox, Conflicts])
class LocalDatabase extends _$LocalDatabase {
  LocalDatabase(super.executor);

  @override
  int get schemaVersion => 2;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        onUpgrade: (migrator, from, to) async {
          if (from < 2) {
            await migrator.createTable(recordVersions);
            await migrator.createTable(outbox);
            await migrator.createTable(conflicts);
          }
        },
        // SQLite leaves foreign keys off unless every connection turns them on.
        beforeOpen: (_) => customStatement('PRAGMA foreign_keys = ON'),
      );
}
