part of 'store.dart';

extension ProgressRepository on LocalStore {
  Future<String> correctMeasurement(
    String operation,
    Measurement expected,
    double value, {
    String? day,
  }) => _operation(operation, 'correct_measurement', expected.day, () async {
    final prior = await _currentMeasurement(expected.id);
    final metric = Metric.values.byName(prior.read('metric'));
    _validateMeasurement(metric, value);
    final originalDay = prior.read<String>('measured_on');
    final measured = day ?? originalDay;
    BerlinClock.parseDay(measured);
    if (measured.compareTo(clock.today) > 0) {
      throw const RuleViolation('Choose today or an earlier measurement date.');
    }
    if (prior.read<double>('value') == value && measured == originalDay) {
      return prior.read('id');
    }
    await _sql(
      '''
      INSERT INTO measurements (id, profile_id, metric, value, unit, measured_on, measured_at, source, correction_of)
      VALUES (?, ?, ?, ?, ?, ?, ?, 'Manual correction', ?)
    ''',
      [
        operation,
        _profileId,
        metric.name,
        value,
        metric.unit,
        measured,
        _now,
        expected.id,
      ],
    );
    return operation;
  });

  Future<String> removeMeasurement(String operation, Measurement expected) =>
      _operation(operation, 'remove_measurement', expected.day, () async {
        await _currentMeasurement(expected.id);
        await _sql('UPDATE measurements SET removed = 1 WHERE id = ?', [
          expected.id,
        ]);
        return expected.id!;
      });

  Future<QueryRow> _currentMeasurement(String? id) async {
    if (id == null) {
      throw const RuleViolation('Open the measurement from history.');
    }
    final row = await _row(
      '''
      SELECT m.* FROM measurements m WHERE m.id = ? AND m.profile_id = ? AND m.removed = 0
      AND NOT EXISTS (SELECT 1 FROM measurements revised WHERE revised.correction_of = m.id)
    ''',
      [id, _profileId],
    );
    if (row == null) {
      throw const RuleViolation(
        'This measurement has changed. Open the latest entry.',
      );
    }
    return row;
  }

  Future<Measurement?> originalMeasurement(String id) async {
    final row = await _row(
      'SELECT * FROM measurements WHERE profile_id = ? AND id = ?',
      [_profileId, id],
    );
    return row == null ? null : _readMeasurement(row);
  }

  Future<List<BodyCheck>> bodyChecksBetween(String start, String end) async => [
    for (final row in await _rows(
      '''
      SELECT local_date, answer FROM (
        SELECT local_date, answer, ROW_NUMBER() OVER (PARTITION BY local_date ORDER BY answered_at DESC, rowid DESC) AS newest
        FROM checkin_answers WHERE profile_id = ? AND field = 'body' AND local_date BETWEEN ? AND ?
      ) WHERE newest = 1 ORDER BY local_date DESC
    ''',
      [_profileId, start, end],
    ))
      BodyCheck(
        row.read('local_date'),
        CheckChoice.values.byName(row.read('answer')),
      ),
  ];

  Future<List<StrengthSeries>> strengthBetween(String start, String end) async {
    final groups = <Exercise, List<TrendPoint>>{};
    final rows = await _rows(
      '''
      SELECT exercise_key, local_date, load_kg, reps FROM (
        SELECT s.exercise_key, w.local_date, s.load_kg, s.reps,
          ROW_NUMBER() OVER (PARTITION BY s.exercise_key, w.local_date ORDER BY s.load_kg DESC, s.reps DESC, s.recorded_at DESC) AS heaviest
        FROM workout_sets s JOIN workout_sessions w ON w.id = s.session_id
        WHERE w.profile_id = ? AND w.local_date BETWEEN ? AND ? AND s.load_kg > 0 AND s.reversed = 0
      ) WHERE heaviest = 1 ORDER BY local_date
    ''',
      [_profileId, start, end],
    );
    for (final row in rows) {
      final exercise = Exercise.values.byName(row.read('exercise_key'));
      groups
          .putIfAbsent(exercise, () => [])
          .add(
            TrendPoint(
              row.read('local_date'),
              row.read('load_kg'),
              '${row.read<int>('reps')} reps at this load',
            ),
          );
    }
    return [
      for (final group in groups.entries)
        StrengthSeries(group.key, group.value),
    ];
  }

  Future<MovementCoverage> movementBetween(String start, String end) async {
    final rows = await _rows(
      '''
      SELECT a.status, COUNT(*) AS count FROM day_actions a JOIN day_plans p ON p.id = a.plan_id
      WHERE p.profile_id = ? AND p.local_date BETWEEN ? AND ? AND p.active = 1 AND a.status != 'rested'
      GROUP BY a.status
    ''',
      [_profileId, start, end],
    );
    final counts = {
      for (final row in rows)
        row.read<String>('status'): row.read<int>('count'),
    };
    final sets = await _row(
      '''
      SELECT COUNT(*) AS count FROM workout_sets s JOIN workout_sessions w ON w.id = s.session_id
      WHERE w.profile_id = ? AND w.local_date BETWEEN ? AND ? AND s.reversed = 0
    ''',
      [_profileId, start, end],
    );
    final walks = (await walksBetween(
      start,
      end,
    )).where((walk) => !walk.status.active);
    return MovementCoverage(
      counts.values.fold(0, (total, count) => total + count),
      counts['done'] ?? 0,
      counts['partial'] ?? 0,
      counts['missed'] ?? 0,
      sets!.read('count'),
      walks.length,
      Duration(
        milliseconds: walks.fold(
          0,
          (total, walk) => total + walk.timer.accumulatedMs,
        ),
      ),
    );
  }

  Future<List<ProgressPhoto>> progressPhotos() async => [
    for (final row in await _rows(
      '''
      SELECT * FROM progress_photos WHERE profile_id = ? ORDER BY local_date DESC, added_at DESC
    ''',
      [_profileId],
    ))
      ProgressPhoto(
        row.read('id'),
        row.read('local_date'),
        row.read('media_key'),
      ),
  ];

  Future<String> addProgressPhoto(
    String operation,
    String day,
    File source,
  ) async {
    String? key;
    try {
      return await _operation(operation, 'add_progress_photo', day, () async {
        if (day.compareTo(clock.today) > 0) {
          throw const RuleViolation('Choose today or an earlier date.');
        }
        final copied = await _copyPrivatePhoto(source);
        key = copied;
        await _sql('INSERT INTO progress_photos VALUES (?, ?, ?, ?, ?)', [
          operation,
          _profileId,
          day,
          copied,
          _now,
        ]);
        return operation;
      });
    } catch (_) {
      await _removeUnusedPhoto(key);
      rethrow;
    }
  }

  Future<void> removeProgressPhoto(ProgressPhoto photo) async {
    await _write(
      () => _sql(
        'DELETE FROM progress_photos WHERE profile_id = ? AND id = ?',
        [_profileId, photo.id],
      ),
    );
    await _removeUnusedPhoto(photo.mediaKey);
  }
}
