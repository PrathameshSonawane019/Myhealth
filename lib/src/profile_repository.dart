part of 'store.dart';

extension ProfileRepository on LocalStore {
  Future<Profile> profile() async {
    final row = (await _row(
      '''
      SELECT p.*, g.primary_pct, g.stretch_pct, g.checkpoint, g.approved_at AS goal_approval,
             r.gym, r.weekdays, r.start_minute, r.minutes, r.focus, r.experience, r.equipment,
             r.diet, r.cooking, r.shopping, r.morning_end, r.confirmed,
             t.energy, t.protein, t.water, t.activity, t.bedtime
      FROM profiles p
      JOIN goals g ON g.rowid = (SELECT MAX(rowid) FROM goals WHERE profile_id = p.id)
      JOIN routine_preferences r ON r.profile_id = p.id
      LEFT JOIN targets t ON t.profile_id = p.id
      WHERE p.id = ?
    ''',
      [_profileId],
    ))!;
    final mask = row.read<int>('weekdays');
    final goalApproval = row.readNullable<int>('goal_approval');
    return Profile(
      name: row.read('display_name'),
      step: row.read('onboarding_step'),
      deferred: row.read<int>('deferred') == 1,
      waterPreset: row.readNullable('usual_drink_ml'),
      restrictions: row.read('restrictions'),
      goal: Goal(
        primary: row.read('primary_pct'),
        stretch: row.readNullable('stretch_pct'),
        checkpoint: row.read('checkpoint'),
        approvedAt: goalApproval == null ? null : _fromEpoch(goalApproval),
      ),
      routine: Routine(
        gym: row.read('gym'),
        days: {
          for (var day = 1; day <= 7; day++)
            if (mask & (1 << (day - 1)) != 0) day,
        },
        start: row.readNullable('start_minute'),
        minutes: row.readNullable('minutes'),
        focus: TrainingFocus.values.byName(row.read('focus')),
        experience: row.read('experience'),
        equipment: row.read('equipment'),
        diet: row.read('diet'),
        cooking: row.read('cooking'),
        shopping: row.read('shopping'),
        morningEnd: row.read('morning_end'),
      ),
      confirmedRoutine: row.read<int>('confirmed') == 1,
      targets: Targets(
        energy: row.readNullable('energy'),
        protein: row.readNullable('protein'),
        water: row.readNullable('water'),
        activity: row.readNullable('activity'),
        bedtime: row.readNullable('bedtime'),
      ),
    );
  }

  Future<void> deferSetup() => _write(
    () => _sql(
      'UPDATE profiles SET deferred = 1, updated_at = ? WHERE id = ?',
      [_now, _profileId],
    ),
  );

  Future<void> _advanceSetup(int step) => _sql(
    'UPDATE profiles SET onboarding_step = MAX(onboarding_step, ?), updated_at = ? WHERE id = ?',
    [step, _now, _profileId],
  );

  Future<void> confirmProfile({
    required String name,
    required Goal goal,
    required String measurementDay,
    Map<Metric, double> newMeasurements = const {},
    bool duringSetup = true,
  }) => _write(() async {
    if (name.trim().isEmpty) throw const RuleViolation('Enter a display name.');
    final stretch = goal.stretch;
    if (!(goal.primary > 0 && goal.primary <= 100) ||
        (stretch != null && !(stretch > 0 && stretch <= 100))) {
      throw const RuleViolation('Enter a goal percentage between 0 and 100.');
    }
    BerlinClock.parseDay(goal.checkpoint);
    final old = (await _row(
      'SELECT * FROM goals WHERE profile_id = ? ORDER BY rowid DESC LIMIT 1',
      [_profileId],
    ))!;
    if (old.readNullable<int>('approved_at') == null ||
        old.read<double>('primary_pct') != goal.primary ||
        old.readNullable<double>('stretch_pct') != goal.stretch ||
        old.read<String>('checkpoint') != goal.checkpoint) {
      await _sql(
        '''
        INSERT INTO goals (id, profile_id, primary_pct, stretch_pct, checkpoint, approved_at, supersedes_id)
        VALUES (?, ?, ?, ?, ?, ?, ?)
      ''',
        [
          newId(),
          _profileId,
          goal.primary,
          goal.stretch,
          goal.checkpoint,
          _now,
          old.read<String>('id'),
        ],
      );
    }
    await _sql(
      'UPDATE profiles SET display_name = ?, updated_at = ? WHERE id = ?',
      [name.trim(), _now, _profileId],
    );
    await _insertMeasurements(measurementDay, newMeasurements, 'Manual entry');
    if (duringSetup) await _advanceSetup(1);
  });

  Future<void> confirmRoutine(Routine routine, {bool duringSetup = true}) =>
      _write(() async {
        if (routine.gym.trim().isEmpty ||
            routine.days.any((day) => day < 1 || day > 7) ||
            (routine.minutes != null &&
                (routine.minutes! <= 0 || routine.minutes! > 1440))) {
          throw const RuleViolation(
            'Enter a gym or location and a valid session length in minutes.',
          );
        }
        final mask = routine.days.fold(0, (mask, day) => mask | 1 << (day - 1));
        await _sql(
          '''
      UPDATE routine_preferences SET gym = ?, weekdays = ?, start_minute = ?, minutes = ?,
        focus = ?, experience = ?, equipment = ?, diet = ?, cooking = ?, shopping = ?,
        morning_end = ?, confirmed = 1 WHERE profile_id = ?
    ''',
          [
            routine.gym.trim(),
            mask,
            routine.start,
            routine.minutes,
            routine.focus.name,
            routine.experience.trim(),
            routine.equipment.trim(),
            routine.diet.trim(),
            routine.cooking.trim(),
            routine.shopping.trim(),
            routine.morningEnd,
            _profileId,
          ],
        );
        if (duringSetup) await _advanceSetup(2);
      });

  Future<void> confirmSymptoms(
    StartingSymptoms answer,
    String restrictions, {
    bool duringSetup = true,
  }) => _write(() async {
    final active = await issues(activeOnly: true);
    if (answer == StartingSymptoms.noPain && active.isNotEmpty) {
      throw const RuleViolation(
        'Review your active reports before confirming no current pain.',
      );
    }
    if (answer == StartingSymptoms.reported && active.isEmpty) {
      throw const RuleViolation('Save a pain or strain report first.');
    }
    await _sql(
      'INSERT INTO starting_symptoms (id, profile_id, answer, answered_at) VALUES (?, ?, ?, ?)',
      [newId(), _profileId, answer.name, _now],
    );
    await _sql(
      'UPDATE profiles SET restrictions = ?, updated_at = ? WHERE id = ?',
      [restrictions.trim(), _now, _profileId],
    );
    if (duringSetup) await _advanceSetup(3);
  });

  Future<void> confirmTargets(Targets targets, {bool duringSetup = true}) =>
      _write(() async {
        if ([
              targets.energy,
              targets.protein,
              targets.water,
              targets.activity,
            ].whereType<int>().any((target) => target <= 0) ||
            (targets.bedtime != null &&
                (targets.bedtime! < 0 || targets.bedtime! > 1439))) {
          throw const RuleViolation(
            'Enter a positive amount for each target you want to set.',
          );
        }
        await _sql(
          '''
      INSERT INTO targets (profile_id, energy, protein, water, activity, bedtime, approved_at)
      VALUES (?, ?, ?, ?, ?, ?, ?) ON CONFLICT (profile_id) DO UPDATE SET
        energy = excluded.energy, protein = excluded.protein, water = excluded.water,
        activity = excluded.activity, bedtime = excluded.bedtime, approved_at = excluded.approved_at
    ''',
          [
            _profileId,
            targets.energy,
            targets.protein,
            targets.water,
            targets.activity,
            targets.bedtime,
            _now,
          ],
        );
        if (duringSetup) await _advanceSetup(4);
      });

  Future<List<Measurement>> measurements() async => [
    for (final row in await _rows(
      '''
      SELECT m.* FROM measurements m WHERE m.profile_id = ? AND m.removed = 0
      AND NOT EXISTS (SELECT 1 FROM measurements revised WHERE revised.correction_of = m.id)
      ORDER BY m.measured_on DESC, m.rowid DESC
      ''',
      [_profileId],
    ))
      _readMeasurement(row),
  ];

  Measurement _readMeasurement(QueryRow row) => Measurement(
    Metric.values.byName(row.read('metric')),
    row.read('value'),
    row.read('measured_on'),
    row.read('source'),
    id: row.read('id'),
    correctionOf: row.readNullable('correction_of'),
  );

  void _validateMeasurement(Metric metric, double value) {
    if (!value.isFinite ||
        value <= 0 ||
        (metric == Metric.fat && value > 100)) {
      throw RuleViolation(
        'Enter a valid value for ${metric.label.toLowerCase()}.',
      );
    }
  }

  Future<void> logMeasurements(String day, Map<Metric, double> values) =>
      _write(() => _insertMeasurements(day, values, 'Manual entry'));

  Future<void> _insertMeasurements(
    String day,
    Map<Metric, double> values,
    String source,
  ) async {
    if (values.isEmpty) return;
    BerlinClock.parseDay(day);
    if (source == 'Manual entry' && day.compareTo(clock.today) > 0) {
      throw const RuleViolation('Choose today or an earlier measurement date.');
    }
    for (final entry in values.entries) {
      _validateMeasurement(entry.key, entry.value);
      final duplicate = await _row(
        '''
        SELECT 1 FROM measurements m WHERE profile_id = ? AND measured_on = ?
          AND metric = ? AND value = ? AND source = ? AND removed = 0
          AND NOT EXISTS (SELECT 1 FROM measurements revised WHERE revised.correction_of = m.id) LIMIT 1
      ''',
        [_profileId, day, entry.key.name, entry.value, source],
      );
      if (duplicate != null) continue;
      await _sql(
        '''
        INSERT INTO measurements (id, profile_id, metric, value, unit, measured_on, source)
        VALUES (?, ?, ?, ?, ?, ?, ?)
      ''',
        [
          newId(),
          _profileId,
          entry.key.name,
          entry.value,
          entry.key.unit,
          day,
          source,
        ],
      );
    }
  }
}
