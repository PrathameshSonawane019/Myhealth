part of 'store.dart';

extension SymptomRepository on LocalStore {
  Future<List<Issue>> issues({bool activeOnly = false}) async => [
    for (final row in await _rows(
      '''
      SELECT * FROM symptom_issues WHERE profile_id = ?
      ${activeOnly ? 'AND resolved_at IS NULL' : ''}
      ORDER BY resolved_at IS NOT NULL, created_at DESC, rowid DESC
    ''',
      [_profileId],
    ))
      _readIssue(row),
  ];

  Future<Issue> issue(String id) async {
    final row = await _row(
      'SELECT * FROM symptom_issues WHERE profile_id = ? AND id = ?',
      [_profileId, id],
    );
    if (row == null) throw const RuleViolation('This report is unavailable.');
    return _readIssue(row);
  }

  Issue _readIssue(QueryRow row) {
    final resolved = row.readNullable<int>('resolved_at');
    return Issue(
      id: row.read('id'),
      input: IssueInput(
        area: BodyArea.values.byName(row.read('area')),
        side: BodySide.values.byName(row.read('side')),
        trigger: Trigger.values.byName(row.read('trigger')),
        onsetDay: row.readNullable('onset_date'),
        severity: row.readNullable('severity'),
        impact: _enumOrNull(Impact.values, row.readNullable('original_impact')),
        note: row.read('note'),
        origin: row.read('origin'),
        previousIssueId: row.readNullable('previous_issue_id'),
        workoutId: row.readNullable('workout_id'),
        exerciseKey: row.readNullable('exercise_key'),
      ),
      createdAt: _fromEpoch(row.read('created_at')),
      latest: IssueUpdate.values.byName(row.read('latest')),
      impact: _enumOrNull(Impact.values, row.readNullable('impact')),
      resolvedAt: resolved == null ? null : _fromEpoch(resolved),
    );
  }

  Future<String> reportIssue(String operation, IssueInput input) {
    final day = clock.today;
    return _operation(operation, 'report_issue', day, () async {
      if (input.onsetDay case final onset?) {
        BerlinClock.parseDay(onset);
        if (onset.compareTo(day) > 0) {
          throw const RuleViolation('Choose today or an earlier onset date.');
        }
      }
      if (input.severity case final severity?
          when severity < 1 || severity > 10) {
        throw const RuleViolation('Choose a severity from 1 to 10.');
      }
      if (input.previousIssueId case final previous?) {
        if ((await issue(previous)).active) {
          throw const RuleViolation(
            'Update the active report to add to its history.',
          );
        }
      }
      if (input.workoutId case final workoutId?) {
        final session = await workout(workoutId);
        if (session == null ||
            !session.status.active ||
            (input.exerciseKey != null &&
                session.current?.exercise.name != input.exerciseKey)) {
          throw const RuleViolation(
            'Open the current workout to attach a pain report.',
          );
        }
        if (session.status == ActivityStatus.running) {
          await _pauseWorkout(session);
        }
      } else if (input.exerciseKey != null) {
        throw const RuleViolation('The exercise requires a linked workout.');
      }
      final id = newId();
      await _sql(
        '''
        INSERT INTO symptom_issues (
          id, profile_id, area, side, trigger, onset_date, severity, original_impact, impact,
          note, origin, previous_issue_id, latest, created_at, created_day, workout_id, exercise_key
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'reported', ?, ?, ?, ?)
      ''',
        [
          id,
          _profileId,
          input.area.name,
          input.side.name,
          input.trigger.name,
          input.onsetDay,
          input.severity,
          input.impact?.name,
          input.impact?.name,
          input.note.trim(),
          input.origin,
          input.previousIssueId,
          _now,
          day,
          input.workoutId,
          input.exerciseKey,
        ],
      );
      await _addIssueEvent(id, IssueUpdate.reported);
      return id;
    });
  }

  Future<List<IssueEvent>> issueHistory(String id) async => [
    for (final row in await _rows(
      '''
      SELECT e.* FROM symptom_events e JOIN symptom_issues i ON i.id = e.issue_id
      WHERE i.profile_id = ? AND i.id = ? ORDER BY e.occurred_at, e.rowid
    ''',
      [_profileId, id],
    ))
      IssueEvent(
        IssueUpdate.values.byName(row.read('kind')),
        _fromEpoch(row.read('occurred_at')),
        row.readNullable('detail'),
      ),
  ];

  Future<void> _addIssueEvent(
    String id,
    IssueUpdate kind, [
    String? detail,
  ]) => _sql(
    'INSERT INTO symptom_events (id, issue_id, kind, detail, occurred_at) VALUES (?, ?, ?, ?, ?)',
    [newId(), id, kind.name, detail, _now],
  );

  Future<String> updateIssue(String operation, String id, IssueUpdate update) =>
      _operation(operation, 'update_issue', clock.today, () async {
        if (!IssueUpdate.quick.contains(update) || !(await issue(id)).active) {
          throw const RuleViolation(
            'This report is closed. Start a linked report if it has returned.',
          );
        }
        await _sql(
          'UPDATE symptom_issues SET latest = ?, resolved_at = ? WHERE id = ?',
          [update.name, update == IssueUpdate.resolved ? _now : null, id],
        );
        await _addIssueEvent(id, update);
        return id;
      });

  Future<String> recordImpact(String operation, String id, Impact impact) =>
      _operation(operation, 'update_impact', clock.today, () async {
        if (!(await issue(id)).active) {
          throw const RuleViolation('This report is closed.');
        }
        await _sql('UPDATE symptom_issues SET impact = ? WHERE id = ?', [
          impact.name,
          id,
        ]);
        await _addIssueEvent(id, IssueUpdate.impact, impact.label);
        return id;
      });

  Future<bool> _reportedOn(String day) async {
    final start = clock.instantOn(day, 0).millisecondsSinceEpoch;
    final end = clock
        .instantOn(BerlinClock.shiftDay(day, 1), 0)
        .millisecondsSinceEpoch;
    return await _row(
          '''
      SELECT 1 FROM symptom_events e JOIN symptom_issues i ON i.id = e.issue_id
      WHERE i.profile_id = ? AND e.occurred_at >= ? AND e.occurred_at < ? LIMIT 1
    ''',
          [_profileId, start, end],
        ) !=
        null;
  }
}
