part of 'store.dart';

class DailyState {
  const DailyState({
    required this.profile,
    required this.checkIn,
    required this.plan,
    required this.issues,
    required this.meals,
    required this.mealPlan,
    required this.water,
    required this.reportedToday,
  });
  final Profile profile;
  final CheckIn checkIn;
  final DayPlan? plan;
  final List<Issue> issues;
  final List<MealEntry> meals;
  final MealPlan mealPlan;
  final List<WaterEntry> water;
  final bool reportedToday;
  MovementDecision get decision => movementDecision(
    plan?.movement,
    issues,
    checkIn,
    profile.restrictions,
    reportedToday: reportedToday,
  );
  int get waterMl => water.fold(0, (sum, entry) => sum + entry.amount);
}

extension DayRepository on LocalStore {
  Future<DailyState> dailyState(String day) => _db.transaction(
    () async => DailyState(
      profile: await profile(),
      plan: await ensurePlan(day),
      checkIn: await checkIn(day),
      issues: await issues(activeOnly: true),
      meals: await mealsOn(day),
      mealPlan: await mealPlan(day),
      water: await waterOn(day),
      reportedToday: await _reportedOn(day),
    ),
  );

  Future<CheckIn> checkIn(String day) async {
    final answers = <CheckField, CheckChoice>{};
    for (final row in await _rows(
      '''
      SELECT field, answer FROM checkin_answers WHERE profile_id = ? AND local_date = ?
      ORDER BY answered_at, rowid
    ''',
      [_profileId, day],
    )) {
      answers[CheckField.values.byName(row.read('field'))] = CheckChoice.values
          .byName(row.read('answer'));
    }
    final dismissed = await _row(
      '''
      SELECT 1 FROM day_events WHERE profile_id = ? AND local_date = ?
      AND event_type IN ('skip', 'continue') LIMIT 1
    ''',
      [_profileId, day],
    );
    return CheckIn(answers, dismissed != null);
  }

  Future<String> answerCheckIn(
    String operation,
    String day,
    CheckChoice answer,
  ) => _operation(operation, 'answer_checkin', day, () async {
    await _sql(
      'INSERT INTO checkin_answers (id, profile_id, local_date, field, answer, answered_at) VALUES (?, ?, ?, ?, ?, ?)',
      [operation, _profileId, day, answer.field.name, answer.name, _now],
    );
    return operation;
  });

  Future<String> dismissCheckIn(
    String operation,
    String day, {
    required bool skipped,
  }) => _operation(operation, 'dismiss_checkin', day, () async {
    await _sql(
      'INSERT INTO day_events (id, profile_id, local_date, event_type, occurred_at) VALUES (?, ?, ?, ?, ?)',
      [operation, _profileId, day, skipped ? 'skip' : 'continue', _now],
    );
    return operation;
  });

  Future<DayPlan?> ensurePlan(String day) async {
    final existing = await activePlan(day);
    if (existing != null) return existing;
    final date = BerlinClock.parseDay(day);
    return _db.transaction(() async {
      final current = await activePlan(day);
      if (current != null) return current;
      final settings = await profile();
      if (!settings.confirmedRoutine) return null;
      final routine = settings.routine;
      final id = newId();
      await _insertPlan(id, day, 1, 'routine', 'Confirmed weekly routine');
      if (routine.days.contains(date.weekday)) {
        await _insertMovement(
          id,
          routine.gym,
          routine.focus,
          routine.minutes,
          routine.start,
          ActionStatus.planned,
        );
      }
      return activePlan(day);
    });
  }

  Future<DayPlan?> activePlan(String day) async {
    final row = await _row(
      '''
      SELECT p.*, a.id AS action_id, a.gym, a.focus, a.start_minute, a.minutes, a.status
      FROM day_plans p LEFT JOIN day_actions a ON a.plan_id = p.id
      WHERE p.profile_id = ? AND p.local_date = ? AND p.active = 1
    ''',
      [_profileId, day],
    );
    return row == null ? null : _readPlan(row);
  }

  Future<List<DayPlan>> planHistory(String day) async => [
    for (final row in await _rows(
      '''
      SELECT p.*, a.id AS action_id, a.gym, a.focus, a.start_minute, a.minutes, a.status
      FROM day_plans p LEFT JOIN day_actions a ON a.plan_id = p.id
      WHERE p.profile_id = ? AND p.local_date = ? ORDER BY p.revision DESC
    ''',
      [_profileId, day],
    ))
      _readPlan(row),
  ];

  DayPlan _readPlan(QueryRow row) => DayPlan(
    id: row.read('id'),
    day: row.read('local_date'),
    revision: row.read('revision'),
    createdAt: _fromEpoch(row.read('created_at')),
    reason: row.read('rationale'),
    source: row.read('source'),
    movement: switch (row.readNullable<String>('action_id')) {
      final id? => Movement(
        id: id,
        gym: row.read('gym'),
        focus: TrainingFocus.values.byName(row.read('focus')),
        minutes: row.readNullable('minutes'),
        start: row.readNullable('start_minute'),
        status: ActionStatus.values.byName(row.read('status')),
      ),
      null => null,
    },
  );

  Future<void> _insertPlan(
    String id,
    String day,
    int revision,
    String source,
    String rationale, [
    String? replaces,
  ]) => _sql(
    '''
    INSERT INTO day_plans (id, profile_id, local_date, revision, active, created_at, source, rationale, replaces_id)
    VALUES (?, ?, ?, ?, 1, ?, ?, ?, ?)
  ''',
    [id, _profileId, day, revision, _now, source, rationale, replaces],
  );

  Future<void> _insertMovement(
    String id,
    String gym,
    TrainingFocus focus,
    int? minutes,
    int? start,
    ActionStatus status,
  ) => _sql(
    '''
    INSERT INTO day_actions (id, plan_id, gym, focus, start_minute, minutes, status)
    VALUES (?, ?, ?, ?, ?, ?, ?)
  ''',
    [newId(), id, gym, focus.name, start, minutes, status.name],
  );

  Future<String> revisePlan({
    required String operation,
    required DayPlan expected,
    required PlanChange change,
    required String reason,
    int? shorterMinutes,
    int? newStart,
  }) => _operation(operation, 'revise_plan', expected.day, () async {
    final current = await activePlan(expected.day);
    final movement = current?.movement;
    if (current == null ||
        current.id != expected.id ||
        movement == null ||
        movement.status != expected.movement?.status ||
        expected.day != clock.today) {
      throw const RuleViolation('The plan changed. Open Plan B again.');
    }
    if (movement.status == ActionStatus.done ||
        movement.status == ActionStatus.rested) {
      throw const RuleViolation(
        'This day’s movement choice is already recorded.',
      );
    }
    if (await workoutForAction(movement.id) != null) {
      throw const RuleViolation('Open the workout log to finish this session.');
    }
    final decision = movementDecision(
      movement,
      await issues(activeOnly: true),
      await checkIn(expected.day),
      (await profile()).restrictions,
      reportedToday: await _reportedOn(expected.day),
      revising: true,
    );
    if (change != PlanChange.rest && !decision.canRecommend) {
      throw const RuleViolation(
        'Review the active pain report or movement restriction first.',
      );
    }
    if (reason.trim().isEmpty) {
      throw const RuleViolation('Enter a reason for the change.');
    }
    var start = movement.start;
    var minutes = movement.minutes;
    var status = movement.status == ActionStatus.moved
        ? ActionStatus.moved
        : ActionStatus.planned;
    switch (change) {
      case PlanChange.shorten:
        if (shorterMinutes == null ||
            shorterMinutes <= 0 ||
            shorterMinutes >= (minutes ?? 1440)) {
          throw const RuleViolation('Choose a shorter duration in minutes.');
        }
        minutes = shorterMinutes;
      case PlanChange.move:
        if (newStart == null ||
            newStart <= clock.minuteOfDay ||
            newStart == movement.start ||
            newStart + (minutes ?? 1) > 1440) {
          throw const RuleViolation(
            'Choose a different time later today that fits the session.',
          );
        }
        clock.instantOn(expected.day, newStart);
        start = newStart;
        status = ActionStatus.moved;
      case PlanChange.rest:
        start = null;
        minutes = null;
        status = ActionStatus.rested;
    }
    final id = newId();
    await _sql('UPDATE day_plans SET active = 0 WHERE id = ?', [current.id]);
    await _insertPlan(
      id,
      current.day,
      current.revision + 1,
      change.name,
      reason.trim(),
      current.id,
    );
    await _insertMovement(
      id,
      movement.gym,
      movement.focus,
      minutes,
      start,
      status,
    );
    return id;
  });

  Future<String> recordMovement(
    String operation,
    DayPlan expected,
    ActionStatus status,
  ) => _operation(operation, 'movement_status', expected.day, () async {
    final current = await activePlan(expected.day);
    final movement = current?.movement;
    if (current?.id != expected.id ||
        movement == null ||
        movement.status != expected.movement?.status ||
        movement.status == ActionStatus.rested ||
        status == ActionStatus.rested) {
      throw const RuleViolation(
        'The plan changed. Reopen the movement details.',
      );
    }
    if (await workoutForAction(movement.id) != null) {
      throw const RuleViolation('Open the workout log to review this session.');
    }
    await _recordMovementStatus(movement.id, movement.status, status);
    return movement.id;
  });

  Future<void> _recordMovementStatus(
    String actionId,
    ActionStatus prior,
    ActionStatus status,
  ) async {
    await _sql('UPDATE day_actions SET status = ? WHERE id = ?', [
      status.name,
      actionId,
    ]);
    await _sql(
      '''
      INSERT INTO action_events (id, action_id, prior_status, status, recorded_at) VALUES (?, ?, ?, ?, ?)
    ''',
      [newId(), actionId, prior.name, status.name, _now],
    );
  }
}
