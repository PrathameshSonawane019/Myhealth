part of 'store.dart';

typedef CoachContext = ({
  CoachScope scope,
  String movementStamp,
  String mealStamp,
});

typedef ProposalPreview = ({
  String id,
  CoachProposal proposal,
  String previous,
  String replacement,
  CoachMeal? meal,
});

extension CoachRepository on LocalStore {
  Future<({String text, String locale})> coachComposer() async {
    final row = await _row(
      'SELECT * FROM coach_preferences WHERE profile_id = ?',
      [_profileId],
    );
    return (
      text: row?.read<String>('composer') ?? '',
      locale: row?.read<String>('dictation_locale') ?? 'en-GB',
    );
  }

  Future<void> saveCoachComposer(String text) {
    if (text.length > 1200) {
      throw const RuleViolation('Use up to 1,200 characters.');
    }
    return _db.transaction(
      () => _sql(
        '''
      INSERT INTO coach_preferences (profile_id, composer) VALUES (?, ?)
      ON CONFLICT(profile_id) DO UPDATE SET composer = excluded.composer
    ''',
        [_profileId, text],
      ),
    );
  }

  Future<void> saveVoiceLocale(String locale) => _write(() async {
    if (!{'en-GB', 'de-DE'}.contains(locale)) {
      throw const RuleViolation('Choose a supported dictation language.');
    }
    await _sql(
      '''
      INSERT INTO coach_preferences (profile_id, dictation_locale) VALUES (?, ?)
      ON CONFLICT(profile_id) DO UPDATE SET dictation_locale = excluded.dictation_locale
    ''',
      [_profileId, locale],
    );
  });

  Future<List<CoachTurn>> coachTurns({
    String? weekStart,
    int limit = 20,
  }) async {
    final weekly = weekStart != null;
    final rows = await _rows(
      '''
      SELECT t.*, p.id AS proposal_id, p.status AS proposal_status FROM coach_turns t
      LEFT JOIN coach_proposals p ON p.turn_id = t.id
      WHERE t.profile_id = ? AND ${weekly ? "t.intent = 'weekly' AND t.day = ?" : "t.intent != 'weekly'"}
      ORDER BY t.created_at DESC, t.rowid DESC LIMIT ?
    ''',
      [_profileId, ?weekStart, limit],
    );
    return [for (final row in rows.reversed) _readCoachTurn(row)];
  }

  CoachTurn _readCoachTurn(QueryRow row) {
    final raw = row.readNullable<String>('reply');
    return CoachTurn(
      id: row.read('id'),
      day: row.read('day'),
      intent: CoachIntent.values.byName(row.read('intent')),
      text: row.read('user_text'),
      status: CoachStatus.values.byName(row.read('status')),
      evidence: Map<String, String>.from(
        jsonDecode(row.read('evidence')) as Map,
      ),
      error: row.readNullable('error'),
      proposalId: row.readNullable('proposal_id'),
      proposalStatus: _enumOrNull(
        ProposalStatus.values,
        row.readNullable('proposal_status'),
      ),
      feedback: _enumOrNull(CoachFeedback.values, row.readNullable('feedback')),
      reply: raw == null
          ? null
          : CoachReply.fromJson(jsonDecode(raw), stored: true),
    );
  }

  Future<CoachContext> coachContext({
    required bool shareDaily,
    bool shareLastTurn = false,
    bool mealOnly = false,
    String? excluding,
  }) => _db.transaction(() async {
    final day = clock.today;
    final minute = clock.minuteOfDay;
    final facts = <String, String>{};
    final history = <AiJson>[];
    if (shareLastTurn) {
      final earlier = (await coachTurns(limit: 6)).reversed
          .where((turn) => turn.id != excluding && turn.reply != null)
          .firstOrNull;
      if (earlier != null) {
        history.add({'role': 'user', 'text': earlier.text});
        history.add({'role': 'assistant', 'text': earlier.reply!.text});
      }
    }
    if (!shareDaily) {
      return (
        scope: CoachScope(
          day: day,
          minute: minute,
          evidence: facts,
          actions: const {},
          mealRevision: 0,
          meals: const [],
          history: history,
        ),
        movementStamp: '{}',
        mealStamp: '{}',
      );
    }
    final data = await dailyState(day);
    final profile = data.profile;
    final goal = profile.goal;
    if (goal.approvedAt != null) {
      facts['goal:$day'] =
          'Confirmed body-fat milestone ${amountText(goal.primary)}% at the ${goal.checkpoint} checkpoint.';
    }
    final answers = data.checkIn.answers;
    final recent = await _rows(
      '''
      SELECT id, field FROM checkin_answers WHERE profile_id = ? AND local_date = ?
      ORDER BY answered_at DESC, rowid DESC
    ''',
      [_profileId, day],
    );
    for (final answer in answers.entries) {
      final row = recent
          .where((row) => row.read<String>('field') == answer.key.name)
          .firstOrNull;
      if (row != null) {
        facts[row.read('id')] =
            'Today’s ${answer.key.label.toLowerCase()} answer: ${answer.value.label}.';
      }
    }
    final movement = data.plan?.movement;
    final decision = movementDecision(
      movement,
      data.issues,
      data.checkIn,
      profile.restrictions,
      reportedToday: data.reportedToday,
      revising: true,
    );
    final actions = <AiAction>{};
    CoachMovement? target;
    if (movement != null && !mealOnly) {
      facts[movement.id] =
          '${_coachText(movement.title, 120)} · ${movement.status.label}'
          '${movement.minutes == null ? '' : ' · ${movement.minutes} minutes'}.';
      if (decision.canRecommend &&
          movement.status != ActionStatus.done &&
          await workoutForAction(movement.id) == null) {
        target = CoachMovement(
          movement.id,
          data.plan!.revision,
          _coachText(movement.title, 120),
          movement.minutes,
          movement.start,
        );
        if ((movement.minutes ?? 1440) > 1) actions.add(AiAction.shorten);
        if (minute + (movement.minutes ?? 1) < 1440) actions.add(AiAction.move);
      } else if (movement.status != ActionStatus.done &&
          const {
            MovementReview.issue,
            MovementReview.restrictions,
            MovementReview.newReport,
          }.contains(decision.review)) {
        facts['movement-limit:$day'] =
            'A movement restriction or symptom requires local review before training changes.';
      }
    }
    final totals = DiaryTotals(data.meals);
    if (totals.meals > 0) {
      final known = totals.value(Nutrient.energy);
      facts['diary:$day'] =
          '${totals.meals} logged entries today, ${totals.estimated} estimated.'
          '${known == null ? ' Energy is unknown.' : ' Recorded energy ${amountText(known)} kcal across ${totals.covered(Nutrient.energy)} entries.'}';
    }
    final diet =
        profile.confirmedRoutine && profile.routine.diet.trim().isNotEmpty
        ? _coachText(profile.routine.diet, 180)
        : null;
    final meals = await _coachMealOptions(day, minute, data, diet);
    if (meals.any((item) => !item.isSwap)) actions.add(AiAction.suggestMeal);
    if (meals.any((item) => item.isSwap)) actions.add(AiAction.swapMeal);
    for (final meal in meals) {
      facts[meal.id] =
          '${meal.slot.label} option from ${meal.suggestion.recipeVersionId == null ? 'the local meal catalog' : 'your saved recipes'}: '
          '${meal.suggestion.name} · ${meal.preparation} · ${meal.availability}.';
    }
    if (facts.isEmpty) {
      facts['day:$day'] =
          'There are no confirmed entries in the shared summary so far.';
    }
    return (
      scope: CoachScope(
        day: day,
        minute: minute,
        evidence: facts,
        actions: actions,
        mealRevision: data.mealPlan.revision,
        meals: meals,
        diet: diet,
        movement: target,
        history: history,
      ),
      movementStamp: jsonEncode({
        'plan': data.plan?.id,
        'movement': movement?.status.name,
        'body': answers[CheckField.body]?.name,
        'restricted': profile.restrictions.isNotEmpty,
        'reported': data.reportedToday,
        'issues': [
          for (final issue in data.issues)
            [issue.id, issue.latest.name, issue.impact?.name],
        ],
      }),
      mealStamp: jsonEncode({
        'revision': data.mealPlan.revision,
        'diet': diet,
        'logged': [
          for (final item in data.meals) [item.id, item.lastOperation],
        ],
      }),
    );
  });

  Future<List<CoachMeal>> _coachMealOptions(
    String day,
    int minute,
    DailyState data,
    String? diet,
  ) async {
    final verifiedDiet = {
      'vegetarian plus eggs',
      'vegetarian',
      'vegan',
    }.contains(groceryKey(diet ?? ''));
    final dishes = (await recipes())
        .where((recipe) => recipe.input.ready)
        .map(MealSuggestion.fromRecipe)
        .toList();
    final logged = data.meals.map((meal) => meal.slot).toSet();
    final current = MealSlot.at(minute);
    final slots = mainMealSlots.where(
      (slot) => !logged.contains(slot) && slot.index >= current.index,
    );
    final choices = <CoachMeal>[];
    final groceries = await groceryList(day);
    for (final slot in slots) {
      final old = data.mealPlan.meals[slot];
      final candidates =
          [...dishes, if (verifiedDiet) ...mealCatalog[slot]!]
              .where(
                (item) =>
                    item.id != old?.id &&
                    item.name.length <= 120 &&
                    (item.prepMinutes == null || item.prepMinutes! <= 1440),
              )
              .toList()
            ..sort(
              (a, b) =>
                  (a.prepMinutes ?? 1441).compareTo(b.prepMinutes ?? 1441),
            );
      for (final option in candidates.take(4)) {
        choices.add(
          CoachMeal(slot, option, isSwap: old != null, groceries: groceries),
        );
      }
    }
    return choices;
  }

  Future<WeekEvidence> currentWeekEvidence({
    String? weekOf,
  }) => _db.transaction(() async {
    final today = clock.today;
    final selected = weekOf ?? today;
    final start = BerlinClock.shiftDay(
      selected,
      1 - BerlinClock.parseDay(selected).weekday,
    );
    if (start.compareTo(today) > 0) {
      throw const RuleViolation('Choose this week or an earlier week.');
    }
    final lastDay = BerlinClock.shiftDay(start, 6);
    final end = lastDay.compareTo(today) > 0 ? today : lastDay;
    final days =
        BerlinClock.parseDay(
          end,
        ).difference(BerlinClock.parseDay(start)).inDays +
        1;
    final facts = <String, String>{};
    for (final (table, date, condition, fact) in [
      ('checkin_answers', 'local_date', '', 'check-in answers were recorded'),
      (
        'meal_entries',
        'local_date',
        ' AND removed = 0',
        'food entries were logged',
      ),
      (
        'hydration_entries',
        'local_date',
        ' AND removed = 0',
        'water entries were logged',
      ),
    ]) {
      final row = await _row(
        'SELECT COUNT(DISTINCT $date) AS days FROM $table WHERE profile_id = ? AND $date BETWEEN ? AND ?$condition',
        [_profileId, start, end],
      );
      facts['week:$table:$start'] =
          '${row!.read<int>('days')} of $days days had records where $fact.';
    }
    final movement = await movementBetween(start, end);
    facts['week:movement:$start'] =
        '${movement.done} done, ${movement.partial} partial and ${movement.missed} marked missed across ${movement.planned} saved sessions. ${movement.sets} sets logged.';
    if (movement.walks > 0) {
      facts['week:walks:$start'] =
          '${movement.walks} timed walks saved, ${amountText(movement.walkTime.inSeconds / 60)} minutes total.';
    }
    final body = await bodyChecksBetween(start, end);
    final tired = body
        .where((check) => check.answer == CheckChoice.tired)
        .length;
    if (body.isNotEmpty) {
      facts['week:body:$start'] =
          'Body check-ins on ${body.length} of $days days. Tired was recorded on $tired days.';
    }
    final records = await measurements();
    final weighIns = <String, Measurement>{};
    for (final entry in records) {
      if (entry.metric == Metric.weight &&
          entry.day.compareTo(start) >= 0 &&
          entry.day.compareTo(end) <= 0) {
        weighIns.putIfAbsent(entry.day, () => entry);
      }
    }
    facts['week:weight:$start'] = weighIns.length < 3
        ? '${weighIns.length} distinct weigh-in days. A weekly trend needs at least three.'
        : '${weighIns.length} distinct weigh-in days. Earliest ${weighIns.values.last.display}, latest ${weighIns.values.first.display}.';
    return WeekEvidence(start, end, facts);
  });

  Future<void> startCoachTurn({
    required String id,
    required String attempt,
    required String day,
    required CoachIntent intent,
    required String text,
    required Map<String, String> evidence,
    bool clearComposer = false,
  }) => _write(() async {
    BerlinClock.parseDay(day);
    if (intent != CoachIntent.weekly &&
        (text.trim().isEmpty || text.length > 1200)) {
      throw const RuleViolation('Enter a message of up to 1,200 characters.');
    }
    final prior = await _row(
      'SELECT status, intent, user_text FROM coach_turns WHERE id = ? AND profile_id = ?',
      [id, _profileId],
    );
    if (prior != null &&
        (prior.read<String>('status') == 'complete' ||
            prior.read<String>('intent') != intent.name ||
            prior.read<String>('user_text') != text)) {
      throw const RuleViolation('This coach turn is already saved.');
    }
    await _sql(
      '''
      INSERT INTO coach_turns (id, profile_id, day, intent, user_text, status, attempt_id, evidence, created_at, updated_at)
      VALUES (?, ?, ?, ?, ?, 'pending', ?, ?, ?, ?) ON CONFLICT(id) DO UPDATE SET
        day = excluded.day, status = 'pending', attempt_id = excluded.attempt_id,
        evidence = excluded.evidence, error = NULL, updated_at = excluded.updated_at
    ''',
      [
        id,
        _profileId,
        day,
        intent.name,
        text,
        attempt,
        jsonEncode(evidence),
        _now,
        _now,
      ],
    );
    if (clearComposer) {
      await _sql(
        'UPDATE coach_preferences SET composer = ? WHERE profile_id = ?',
        ['', _profileId],
      );
    }
  });

  Future<void> failCoachTurn(String id, String attempt, String code) => _write(
    () => _sql(
      '''
    UPDATE coach_turns SET status = 'failed', error = ?, updated_at = ? WHERE profile_id = ?
    AND id = ? AND attempt_id = ? AND status = 'pending'
  ''',
      [code, _now, _profileId, id, attempt],
    ),
  );

  Future<void> finishCoachTurn(
    String id,
    String attempt,
    CoachReply reply, {
    CoachContext? context,
  }) => _write(() async {
    final row = await _row(
      '''
      SELECT day, evidence FROM coach_turns WHERE profile_id = ? AND id = ? AND attempt_id = ? AND status = 'pending'
    ''',
      [_profileId, id, attempt],
    );
    if (row == null) return;
    final ids = (jsonDecode(row.read('evidence')) as Map).keys
        .cast<String>()
        .toSet();
    final validated = CoachReply.fromJson(
      reply.json,
      scope: context?.scope,
      evidenceIds: ids,
    );
    final proposal = validated.proposal;
    final day = row.read<String>('day');
    await _sql(
      '''
      UPDATE coach_turns SET status = 'complete', reply = ?, error = NULL, updated_at = ? WHERE id = ?
    ''',
      [jsonEncode(validated.json), _now, id],
    );
    if (proposal != null) {
      final source = context!;
      await _sql(
        '''
        INSERT INTO coach_proposals (id, profile_id, turn_id, day, proposal, context_stamp, status, created_at, expires_at)
        VALUES (?, ?, ?, ?, ?, ?, 'pending', ?, ?)
      ''',
        [
          newId(),
          _profileId,
          id,
          day,
          jsonEncode(proposal.json),
          proposal.action.meal ? source.mealStamp : source.movementStamp,
          _now,
          clock.now.add(const Duration(minutes: 45)).millisecondsSinceEpoch,
        ],
      );
    }
  });

  Future<void> coachFeedback(String id, CoachFeedback feedback) => _write(
    () => _sql(
      '''
    UPDATE coach_turns SET feedback = ?, updated_at = ? WHERE id = ? AND profile_id = ? AND status = 'complete'
  ''',
      [feedback.name, _now, id, _profileId],
    ),
  );

  Future<void> dismissCoachProposal(String id) => _write(
    () => _sql(
      '''
    UPDATE coach_proposals SET status = 'dismissed' WHERE id = ? AND profile_id = ? AND status = 'pending'
  ''',
      [id, _profileId],
    ),
  );

  Future<ProposalPreview?> previewCoachProposal(String id) => _write(() async {
    final row = await _coachProposalRow(id);
    if (row.read<String>('status') != 'pending') return null;
    final confirmed = await _currentProposal(row);
    if (confirmed == null) {
      await _markProposalStale(id);
      return null;
    }
    final (:proposal, :context, :day) = confirmed;
    if (proposal.action.meal) {
      final item = context.scope.meals.singleWhere(
        (choice) => choice.id == proposal.target,
      );
      final prior = (await mealPlan(day)).meals[item.slot];
      return (
        id: id,
        proposal: proposal,
        previous: prior?.name ?? '${item.slot.label} is open',
        replacement: '${item.slot.label} · ${item.suggestion.name}',
        meal: item,
      );
    }
    final target = context.scope.movement!;
    return (
      id: id,
      proposal: proposal,
      previous:
          '${target.title}${target.minutes == null ? '' : ' · ${target.minutes} min'}'
          '${target.start == null ? '' : ' · ${_coachTime(target.start!)}'}',
      replacement: proposal.action == AiAction.shorten
          ? '${target.title} · ${proposal.duration} min'
          : '${target.title} · ${_coachTime(proposal.start!)}',
      meal: null,
    );
  });

  Future<CoachApplyResult> applyCoachProposal(String id) => _write(() async {
    final row = await _coachProposalRow(id);
    final status = ProposalStatus.values.byName(row.read('status'));
    if (status != ProposalStatus.pending) return CoachApplyResult(status);
    final fresh = await _currentProposal(row);
    if (fresh == null) {
      await _markProposalStale(id);
      return const CoachApplyResult(ProposalStatus.stale);
    }
    final (:proposal, :context, :day) = fresh;
    final String applied;
    try {
      if (proposal.action.meal) {
        final selected = context.scope.meals.singleWhere(
          (item) => item.id == proposal.target,
        );
        applied = await applyMealPlan(id, day, proposal.revision, {
          selected.slot: selected.suggestion,
        });
      } else {
        final plan = (await activePlan(day))!;
        applied = await revisePlan(
          operation: id,
          expected: plan,
          reason: proposal.reason,
          change: proposal.action == AiAction.shorten
              ? PlanChange.shorten
              : PlanChange.move,
          shorterMinutes: proposal.duration,
          newStart: proposal.start,
        );
      }
    } on RuleViolation {
      await _markProposalStale(id);
      return const CoachApplyResult(ProposalStatus.stale);
    }
    await _sql(
      "UPDATE coach_proposals SET status = 'applied', applied_ref = ? WHERE id = ?",
      [applied, id],
    );
    return CoachApplyResult(ProposalStatus.applied, slot: proposal.slot);
  });

  Future<QueryRow> _coachProposalRow(String id) async {
    final row = await _row(
      'SELECT * FROM coach_proposals WHERE id = ? AND profile_id = ?',
      [id, _profileId],
    );
    if (row == null) throw const RuleViolation('This proposal is unavailable.');
    return row;
  }

  Future<void> _markProposalStale(String id) =>
      _sql("UPDATE coach_proposals SET status = 'stale' WHERE id = ?", [id]);

  Future<({CoachProposal proposal, CoachContext context, String day})?>
  _currentProposal(QueryRow row) async {
    final day = row.read<String>('day');
    if (day != clock.today || row.read<int>('expires_at') <= _now) return null;
    final proposal = CoachProposal.fromJson(jsonDecode(row.read('proposal')));
    final fresh = await coachContext(shareDaily: true);
    final stamp = proposal.action.meal ? fresh.mealStamp : fresh.movementStamp;
    if (stamp != row.read<String>('context_stamp') ||
        !proposal.validFor(fresh.scope)) {
      return null;
    }
    return (proposal: proposal, context: fresh, day: day);
  }
}

String _coachText(String value, int limit) {
  final clean = value.replaceAll('\u0000', '').trim();
  return clean.length <= limit ? clean : clean.substring(0, limit);
}

String _coachTime(int minute) =>
    '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';
