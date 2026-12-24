import 'package:flutter/foundation.dart';

import '../api/models.dart';

/// The records an account edits offline, each with the fields the app can change.
///
/// Fields in the same group only make sense together: an amount goes with the expression it was
/// typed as, so a merge takes both from the same side.
enum RecordType {
  month([
    ['lockedRates'],
    ['activeDay'],
    ['note'],
  ]),
  monthItem([
    ['name'],
    ['currency'],
    ['kind'],
    ['amount', 'expression'],
    ['paid'],
    ['needsReview'],
  ]),
  dailySpend([
    ['day'],
    ['currency'],
    ['amount', 'expression'],
    ['note'],
  ]),
  templateItem([
    ['name'],
    ['currency'],
    ['kind'],
    ['amount', 'expression'],
    ['variable'],
  ]);

  const RecordType(this.groups);

  final List<List<String>> groups;

  /// The record as the app's models write it, so two copies of it compare equal whoever made them.
  Json normalize(Json json) => switch (this) {
        month => Month.fromJson(json).toJson(),
        monthItem => MonthItem.fromJson(json).toJson(),
        dailySpend => DailySpend.fromJson(json).toJson(),
        templateItem => TemplateItem.fromJson(json).toJson(),
      };
}

bool _equal(Object? a, Object? b) => a is Map && b is Map ? mapEquals(a, b) : a == b;

bool _sameGroup(List<String> group, Json a, Json b) => group.every((field) => _equal(a[field], b[field]));

/// The fields of [to] that differ from [from], whole groups at a time.
Json changedFields(RecordType type, Json from, Json to) => {
      for (final group in type.groups)
        if (!_sameGroup(group, from, to))
          for (final field in group) field: to[field],
    };

/// What the edits here started from, given that the server may have taken [sent] without its answer
/// arriving: the values of [sent] where [theirs] has them, those of [base] elsewhere.
Json startingPoint(RecordType type, {required Json base, required Json sent, required Json theirs}) => {
      ...base,
      for (final group in type.groups)
        if (_sameGroup(group, sent, theirs))
          for (final field in group) field: sent[field],
    };

/// Puts the edits [mine] made to [base] on top of [theirs], the record the server has now.
///
/// A field only one side changed takes that side's value. One that both changed, to different
/// values, keeps the server's, and `lost` has the value from [mine] that was left out.
({Json record, Json lost}) mergeRecord(RecordType type, {required Json base, required Json mine, required Json theirs}) {
  final record = {...theirs};
  final lost = <String, dynamic>{};
  for (final group in type.groups) {
    if (_sameGroup(group, mine, base) || _sameGroup(group, mine, theirs)) continue;
    final target = _sameGroup(group, theirs, base) ? record : lost;
    for (final field in group) {
      target[field] = mine[field];
    }
  }
  return (record: record, lost: lost);
}
