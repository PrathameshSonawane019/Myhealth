part of 'store.dart';

extension StepRepository on LocalStore {
  Future<StepTotal?> latestStepTotal() async {
    final row = await _row(
      '''
      SELECT local_date, count, checked_at FROM step_totals
        WHERE profile_id = ? ORDER BY checked_at DESC LIMIT 1
    ''',
      [_profileId],
    );
    return row == null
        ? null
        : StepTotal(
            row.read('local_date'),
            row.readNullable('count'),
            _fromEpoch(row.read('checked_at')),
          );
  }

  Future<void> saveStepTotal(StepTotal total) => _db.transaction(() async {
    BerlinClock.parseDay(total.day);
    if ((total.count ?? 0) < 0) {
      throw const RuleViolation('The step total is invalid.');
    }
    await _sql(
      '''
      INSERT INTO step_totals (profile_id, local_date, count, checked_at)
      VALUES (?, ?, ?, ?) ON CONFLICT(profile_id, local_date) DO UPDATE SET
        count = excluded.count, checked_at = excluded.checked_at
      WHERE excluded.checked_at >= step_totals.checked_at
    ''',
      [
        _profileId,
        total.day,
        total.count,
        total.checkedAt.millisecondsSinceEpoch,
      ],
    );
  });
}
