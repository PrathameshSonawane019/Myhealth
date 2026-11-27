part of 'store.dart';

typedef TrainingMove = ({
  DayPlan from,
  String toDay,
  int minute,
  String? targetPlanId,
});

extension TrainingRepository on LocalStore {
  Future<List<TrainingDay>> trainingWeek(
    String day,
  ) => _db.transaction(() async {
    final start = BerlinClock.shiftDay(
      day,
      1 - BerlinClock.parseDay(day).weekday,
    );
    final settings = await profile();
    final today = clock.today;
    final result = <TrainingDay>[];
    for (var index = 0; index < 7; index++) {
      final date = BerlinClock.shiftDay(start, index);
      final plan = date == today
          ? await ensurePlan(date)
          : await activePlan(date);
      final row = await _row(
        'SELECT * FROM workout_sessions WHERE profile_id = ? AND local_date = ? ORDER BY started_at DESC LIMIT 1',
        [_profileId, date],
      );
      result.add(
        TrainingDay(
          date,
          plan,
          row == null ? null : await _readWorkout(row),
          date.compareTo(today) >= 0 &&
              settings.confirmedRoutine &&
              settings.routine.days.contains(index + 1),
        ),
      );
    }
    return result;
  });

  Future<WorkoutSession?> workout(String id) async {
    final row = await _row(
      'SELECT * FROM workout_sessions WHERE profile_id = ? AND id = ?',
      [_profileId, id],
    );
    return row == null ? null : _readWorkout(row);
  }

  Future<WorkoutSession?> activeWorkout() async {
    final row = await _row(
      "SELECT * FROM workout_sessions WHERE profile_id = ? AND status IN ('running','paused')",
      [_profileId],
    );
    return row == null ? null : _readWorkout(row);
  }

  Future<WorkoutSession?> workoutForAction(String actionId) async {
    final row = await _row(
      'SELECT * FROM workout_sessions WHERE profile_id = ? AND action_id = ?',
      [_profileId, actionId],
    );
    return row == null ? null : _readWorkout(row);
  }

  Future<WorkoutSession> _readWorkout(QueryRow row) async {
    final id = row.read<String>('id');
    return WorkoutSession(
      id: id,
      day: row.read('local_date'),
      actionId: row.read('action_id'),
      gym: row.read('gym'),
      focus: TrainingFocus.values.byName(row.read('focus')),
      status: ActivityStatus.values.byName(row.read('status')),
      startedAt: _fromEpoch(row.read('started_at')),
      endedAt: _optionalEpoch(row, 'ended_at'),
      revision: row.read('revision'),
      timer: _readActivityTimer(row),
      restDeadline: _optionalEpoch(row, 'rest_deadline'),
      pausedRestMs: row.read('rest_remaining_ms'),
      exercises: [
        for (final exercise in await _rows(
          'SELECT * FROM workout_exercises WHERE session_id = ? ORDER BY position',
          [id],
        ))
          SessionExercise(
            exercise.read('id'),
            Exercise.values.byName(exercise.read('exercise_key')),
            Exercise.values.byName(exercise.read('original_key')),
            exercise.read('target_sets'),
            exercise.read('target_reps'),
            exercise.read('rest_seconds'),
            exercise.read<int>('skipped') == 1,
          ),
      ],
      sets: [
        for (final set in await _rows(
          'SELECT * FROM workout_sets WHERE session_id = ? AND reversed = 0 ORDER BY recorded_at, rowid',
          [id],
        ))
          _readWorkoutSet(set),
      ],
    );
  }

  ActivityTimer _readActivityTimer(QueryRow row) => ActivityTimer(
    row.read('elapsed_ms'),
    _optionalEpoch(row, 'running_since'),
  );

  LoggedSet _readWorkoutSet(QueryRow row) => LoggedSet(
    row.read('id'),
    row.read('exercise_id'),
    Exercise.values.byName(row.read('exercise_key')),
    row.read('set_number'),
    row.read('reps'),
    row.readNullable('load_kg'),
    _fromEpoch(row.read('recorded_at')),
  );

  Future<LoggedSet?> lastSet(Exercise exercise) async {
    final row = await _row(
      '''
      SELECT s.* FROM workout_sets s JOIN workout_sessions w ON w.id = s.session_id
      WHERE w.profile_id = ? AND s.exercise_key = ? AND s.reversed = 0
      ORDER BY s.recorded_at DESC, s.rowid DESC LIMIT 1
    ''',
      [_profileId, exercise.name],
    );
    return row == null ? null : _readWorkoutSet(row);
  }

  Future<MovementDecision> trainingSafety(Movement movement) async =>
      movementDecision(
        movement,
        await issues(activeOnly: true),
        await checkIn(clock.today),
        (await profile()).restrictions,
        reportedToday: await _reportedOn(clock.today),
        revising: true,
      );

  Future<MovementDecision> workoutSafety(
    WorkoutSession session, [
    Exercise? exercise,
  ]) => trainingSafety(
    Movement(
      id: session.actionId,
      gym: session.gym,
      focus:
          exercise?.focus ?? session.current?.exercise.focus ?? session.focus,
      status: ActionStatus.planned,
    ),
  );

  Future<void> _checkTrainingSafety(MovementDecision decision) async {
    if (!decision.canRecommend) {
      throw const RuleViolation(
        'Review the active report or movement limits before continuing.',
      );
    }
  }

  Future<String> startWorkout(
    String operation,
    DayPlan expected, {
    bool shorter = false,
  }) => _operation(operation, 'start_workout', expected.day, () async {
    if (expected.day != clock.today) {
      throw const RuleViolation('Open today’s plan to start a workout.');
    }
    final prior = await activeWorkout();
    if (prior != null) {
      if (prior.actionId == expected.movement?.id) return prior.id;
      throw const RuleViolation('Finish or resume the open workout first.');
    }
    final (plan, movement) = await _currentTrainingPlan(expected);
    final recorded = await workoutForAction(movement.id);
    if (recorded != null) return recorded.id;
    await _checkTrainingSafety(await trainingSafety(movement));
    var target = movement;
    if (shorter) {
      final minutes = WorkoutTemplate.shorterMinutes(movement);
      if (minutes == null) {
        throw const RuleViolation('This plan already uses the short template.');
      }
      await revisePlan(
        operation: newId(),
        expected: plan,
        change: PlanChange.shorten,
        reason: 'Chose the short workout preview',
        shorterMinutes: minutes,
      );
      target = (await activePlan(expected.day))!.movement!;
    }
    final template = WorkoutTemplate.forMovement(target);
    final id = newId();
    final now = _now;
    await _sql(
      '''
      INSERT INTO workout_sessions
        (id, profile_id, action_id, local_date, gym, focus, template_key, status, started_at, running_since)
      VALUES (?, ?, ?, ?, ?, ?, ?, 'running', ?, ?)
    ''',
      [
        id,
        _profileId,
        target.id,
        expected.day,
        target.gym,
        target.focus.name,
        template.key,
        now,
        now,
      ],
    );
    for (final (index, exercise) in template.exercises.indexed) {
      await _sql(
        '''
        INSERT INTO workout_exercises (id, session_id, position, exercise_key, original_key, target_sets, target_reps, rest_seconds)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
      ''',
        [
          newId(),
          id,
          index,
          exercise.name,
          exercise.name,
          template.sets,
          template.reps,
          template.restSeconds,
        ],
      );
    }
    return id;
  });

  Future<WorkoutSession> _liveWorkout(WorkoutSession expected) async {
    final current = await workout(expected.id);
    if (current == null ||
        !current.status.active ||
        current.revision != expected.revision) {
      throw const RuleViolation(
        'The workout changed. Check the current set and try again.',
      );
    }
    return current;
  }

  Future<String> completeSet(
    String operation,
    WorkoutSession expected, {
    required int reps,
    double? loadKg,
  }) => _operation(operation, 'complete_set', expected.day, () async {
    final session = await _liveWorkout(expected);
    final exercise = session.current;
    final now = clock.now;
    if (session.status != ActivityStatus.running ||
        exercise == null ||
        session.restAt(now) > Duration.zero) {
      throw const RuleViolation(
        'Resume the workout or end the rest timer to log the next set.',
      );
    }
    if (reps < 1 ||
        reps > 999 ||
        (loadKg != null && (!loadKg.isFinite || loadKg < 0 || loadKg > 1000))) {
      throw const RuleViolation('Enter whole reps and a valid load in kg.');
    }
    await _checkTrainingSafety(await workoutSafety(session));
    await _sql(
      '''
      INSERT INTO workout_sets (id, session_id, exercise_id, exercise_key, set_number, load_kg, reps, recorded_at)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ''',
      [
        operation,
        session.id,
        exercise.id,
        exercise.exercise.name,
        session.loggedFor(exercise) + 1,
        loadKg,
        reps,
        now.millisecondsSinceEpoch,
      ],
    );
    final next = (await workout(session.id))!.current;
    final rest = next == null
        ? null
        : now
              .add(Duration(seconds: exercise.restSeconds))
              .millisecondsSinceEpoch;
    await _sql(
      'UPDATE workout_sessions SET revision = revision + 1, rest_deadline = ? WHERE id = ?',
      [rest, session.id],
    );
    return operation;
  });

  Future<String> undoSet(
    String operation,
    String sessionId,
    String setId,
    int expectedRevision,
  ) => _operation(operation, 'undo_set', null, () async {
    final session = await workout(sessionId);
    if (session == null ||
        !session.status.active ||
        session.revision != expectedRevision ||
        session.sets.lastOrNull?.id != setId) {
      throw const RuleViolation('The workout has moved on since this set.');
    }
    await _sql('UPDATE workout_sets SET reversed = 1 WHERE id = ?', [setId]);
    await _sql(
      'UPDATE workout_sessions SET revision = revision + 1, rest_deadline = NULL, rest_remaining_ms = 0 WHERE id = ?',
      [sessionId],
    );
    return setId;
  });

  Future<String> changeExercise(
    String operation,
    WorkoutSession expected, {
    Exercise? replacement,
  }) => _operation(
    operation,
    replacement == null ? 'skip_exercise' : 'swap_exercise',
    expected.day,
    () async {
      final session = await _liveWorkout(expected);
      final exercise = session.current;
      if (exercise == null) {
        throw const RuleViolation('There are no remaining exercises.');
      }
      if (replacement == null) {
        await _sql('UPDATE workout_exercises SET skipped = 1 WHERE id = ?', [
          exercise.id,
        ]);
      } else {
        if (session.loggedFor(exercise) > 0 ||
            !exercise.exercise.substitutes.contains(replacement) ||
            session.exercises.any(
              (item) => item.exercise == replacement && !item.skipped,
            )) {
          throw const RuleViolation(
            'Choose a listed substitute before logging sets for this exercise.',
          );
        }
        await _checkTrainingSafety(await workoutSafety(session, replacement));
        await _sql(
          'UPDATE workout_exercises SET exercise_key = ? WHERE id = ?',
          [replacement.name, exercise.id],
        );
      }
      await _sql(
        'UPDATE workout_sessions SET revision = revision + 1 WHERE id = ?',
        [session.id],
      );
      return exercise.id;
    },
  );

  Future<String> adjustRest(
    String operation,
    WorkoutSession expected, {
    required int extensionSeconds,
  }) => _operation(operation, 'adjust_rest', expected.day, () async {
    final session = await _liveWorkout(expected);
    final now = clock.now;
    final rest = session.restAt(now);
    if (session.status != ActivityStatus.running ||
        rest == Duration.zero ||
        !{0, 30, 60}.contains(extensionSeconds)) {
      throw const RuleViolation('Open the running rest timer to change it.');
    }
    await _sql(
      'UPDATE workout_sessions SET revision = revision + 1, rest_deadline = ? WHERE id = ?',
      [
        extensionSeconds == 0
            ? null
            : now
                  .add(rest + Duration(seconds: extensionSeconds))
                  .millisecondsSinceEpoch,
        session.id,
      ],
    );
    return session.id;
  });

  Future<void> _pauseWorkout(WorkoutSession session) async {
    final now = clock.now;
    await _sql(
      '''
      UPDATE workout_sessions SET status = 'paused', revision = revision + 1,
        elapsed_ms = ?, running_since = NULL, rest_deadline = NULL, rest_remaining_ms = ? WHERE id = ?
    ''',
      [
        session.timer.at(now).inMilliseconds,
        session.restAt(now).inMilliseconds,
        session.id,
      ],
    );
  }

  Future<String> toggleWorkoutPause(
    String operation,
    WorkoutSession expected,
  ) => _operation(operation, 'pause_or_resume_workout', expected.day, () async {
    final session = await _liveWorkout(expected);
    if (session.status == ActivityStatus.running) {
      await _pauseWorkout(session);
    } else {
      if (session.current != null) {
        await _checkTrainingSafety(await workoutSafety(session));
      }
      final now = _now;
      await _sql(
        '''
        UPDATE workout_sessions SET status = 'running', revision = revision + 1,
          running_since = ?, rest_deadline = ?, rest_remaining_ms = 0 WHERE id = ?
      ''',
        [
          now,
          session.pausedRestMs > 0 ? now + session.pausedRestMs : null,
          session.id,
        ],
      );
    }
    return session.id;
  });

  Future<String> finishWorkout(String operation, WorkoutSession expected) =>
      _operation(operation, 'finish_workout', expected.day, () async {
        final session = await _liveWorkout(expected);
        final now = clock.now;
        final result = session.allSetsLogged
            ? ActivityStatus.done
            : ActivityStatus.partial;
        await _sql(
          '''
      UPDATE workout_sessions SET status = ?, revision = revision + 1, ended_at = ?, elapsed_ms = ?,
        running_since = NULL, rest_deadline = NULL, rest_remaining_ms = 0 WHERE id = ?
    ''',
          [
            result.name,
            now.millisecondsSinceEpoch,
            session.timer.at(now).inMilliseconds,
            session.id,
          ],
        );
        final row = (await _row('SELECT status FROM day_actions WHERE id = ?', [
          session.actionId,
        ]))!;
        await _recordMovementStatus(
          session.actionId,
          ActionStatus.values.byName(row.read('status')),
          result == ActivityStatus.done
              ? ActionStatus.done
              : ActionStatus.partial,
        );
        return session.id;
      });

  Future<(DayPlan, Movement)> _currentTrainingPlan(DayPlan expected) async {
    final plan = await activePlan(expected.day);
    final movement = plan?.movement;
    if (plan == null ||
        plan.id != expected.id ||
        movement == null ||
        movement.status != expected.movement?.status ||
        const {
          ActionStatus.done,
          ActionStatus.rested,
        }.contains(movement.status)) {
      throw const RuleViolation('The training plan changed. Open it again.');
    }
    return (plan, movement);
  }

  Future<TrainingMove> previewTrainingMove(
    DayPlan expected,
    String toDay,
    int minute,
  ) => _db.transaction(() async {
    final (plan, movement) = await _currentTrainingPlan(expected);
    final today = clock.today;
    final instant = clock.instantOn(toDay, minute);
    if (plan.day.compareTo(today) < 0 ||
        !instant.isAfter(clock.now) ||
        minute + (movement.minutes ?? 1) > 1440 ||
        (plan.day == toDay && movement.start == minute)) {
      throw const RuleViolation('Choose a future time where the session fits.');
    }
    if (await workoutForAction(movement.id) != null) {
      throw const RuleViolation('The session already has a workout log.');
    }
    await _checkTrainingSafety(await trainingSafety(movement));
    final target = plan.day == toDay ? plan : await activePlan(toDay);
    if (plan.day != toDay) {
      final settings = await profile();
      final weekday = BerlinClock.parseDay(toDay).weekday;
      if (target?.movement != null ||
          (target == null && settings.routine.days.contains(weekday))) {
        throw const RuleViolation('Choose a day without a scheduled session.');
      }
    }
    return (from: plan, toDay: toDay, minute: minute, targetPlanId: target?.id);
  });

  Future<String> moveTraining(String operation, TrainingMove preview) =>
      _operation(
        operation,
        'move_training_session',
        preview.from.day,
        () async {
          final refreshed = await previewTrainingMove(
            preview.from,
            preview.toDay,
            preview.minute,
          );
          if (refreshed.targetPlanId != preview.targetPlanId) {
            throw const RuleViolation(
              'The destination plan changed. Preview the move again.',
            );
          }
          final plan = refreshed.from;
          final movement = plan.movement!;
          final sameDay = plan.day == refreshed.toDay;
          final target = sameDay ? plan : await activePlan(refreshed.toDay);
          await _sql('UPDATE day_plans SET active = 0 WHERE id = ?', [plan.id]);
          if (!sameDay) {
            await _insertPlan(
              newId(),
              plan.day,
              plan.revision + 1,
              'training_move_out',
              'Moved to ${refreshed.toDay}',
              plan.id,
            );
            if (target != null) {
              await _sql('UPDATE day_plans SET active = 0 WHERE id = ?', [
                target.id,
              ]);
            }
          }
          final id = newId();
          await _insertPlan(
            id,
            refreshed.toDay,
            (target?.revision ?? 0) + 1,
            'training_move',
            'Rescheduled from ${plan.day}',
            target?.id,
          );
          await _insertMovement(
            id,
            movement.gym,
            movement.focus,
            movement.minutes,
            refreshed.minute,
            ActionStatus.moved,
          );
          return id;
        },
      );

  Future<WalkSession?> activeWalk() async {
    final row = await _row(
      "SELECT * FROM walk_sessions WHERE profile_id = ? AND status IN ('running','paused')",
      [_profileId],
    );
    return row == null ? null : _readWalk(row);
  }

  Future<List<WalkSession>> walksBetween(String start, String end) async => [
    for (final row in await _rows(
      '''
      SELECT * FROM walk_sessions WHERE profile_id = ? AND local_date BETWEEN ? AND ?
      ORDER BY started_at DESC, rowid DESC
    ''',
      [_profileId, start, end],
    ))
      _readWalk(row),
  ];

  WalkSession _readWalk(QueryRow row) => WalkSession(
    row.read('id'),
    row.read('local_date'),
    ActivityStatus.values.byName(row.read('status')),
    row.read('target_minutes'),
    row.read('revision'),
    _readActivityTimer(row),
    effort: _enumOrNull(WalkEffort.values, row.readNullable('effort')),
  );

  Future<String> startWalk(String operation, int minutes) =>
      _operation(operation, 'start_walk', clock.today, () async {
        final existing = await activeWalk();
        if (existing != null) return existing.id;
        if (minutes < 1 || minutes > 240) {
          throw const RuleViolation('Choose a duration from 1 to 240 minutes.');
        }
        final now = clock.now;
        await _sql(
          '''
      INSERT INTO walk_sessions (id, profile_id, local_date, status, target_minutes, started_at, running_since)
      VALUES (?, ?, ?, 'running', ?, ?, ?)
    ''',
          [
            operation,
            _profileId,
            clock.dayOf(now),
            minutes,
            now.millisecondsSinceEpoch,
            now.millisecondsSinceEpoch,
          ],
        );
        return operation;
      });

  Future<WalkSession> _liveWalk(WalkSession expected) async {
    final current = await activeWalk();
    if (current == null ||
        current.id != expected.id ||
        current.revision != expected.revision) {
      throw const RuleViolation('The walk changed. Open the current timer.');
    }
    return current;
  }

  Future<String> toggleWalkPause(String operation, WalkSession expected) =>
      _operation(operation, 'pause_or_resume_walk', expected.day, () async {
        final walk = await _liveWalk(expected);
        final now = clock.now;
        final pause = walk.status == ActivityStatus.running;
        await _sql(
          '''
      UPDATE walk_sessions SET status = ?, revision = revision + 1, elapsed_ms = ?, running_since = ? WHERE id = ?
    ''',
          [
            pause ? 'paused' : 'running',
            walk.timer.at(now).inMilliseconds,
            pause ? null : now.millisecondsSinceEpoch,
            walk.id,
          ],
        );
        return walk.id;
      });

  Future<String> finishWalk(
    String operation,
    WalkSession expected, {
    WalkEffort? effort,
  }) => _operation(operation, 'finish_walk', expected.day, () async {
    final walk = await _liveWalk(expected);
    final now = clock.now;
    final elapsed = walk.timer.at(now);
    final status = elapsed.inMinutes < walk.targetMinutes
        ? ActivityStatus.partial
        : ActivityStatus.done;
    await _sql(
      '''
      UPDATE walk_sessions SET status = ?, revision = revision + 1, elapsed_ms = ?, running_since = NULL,
        ended_at = ?, effort = ? WHERE id = ?
    ''',
      [
        status.name,
        elapsed.inMilliseconds,
        now.millisecondsSinceEpoch,
        effort?.name,
        walk.id,
      ],
    );
    return walk.id;
  });
}

DateTime? _optionalEpoch(QueryRow row, String field) =>
    switch (row.readNullable<int>(field)) {
      final value? => _fromEpoch(value),
      null => null,
    };
