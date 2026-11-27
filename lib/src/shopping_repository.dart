part of 'store.dart';

extension ShoppingRepository on LocalStore {
  Future<MealPlan> mealPlan(String day) async {
    final header = await _row(
      'SELECT revision FROM meal_plan_days WHERE profile_id = ? AND local_date = ?',
      [_profileId, day],
    );
    if (header == null) return const MealPlan(0, {});
    final rows = await _rows(
      'SELECT * FROM planned_meals WHERE profile_id = ? AND local_date = ?',
      [_profileId, day],
    );
    return MealPlan(header.read('revision'), {
      for (final row in rows)
        MealSlot.values.byName(row.read('meal_slot')):
            MealSuggestion.fromStorage(row.read('suggestion')),
    });
  }

  Future<String> applyMealPlan(
    String operation,
    String day,
    int expectedRevision,
    Map<MealSlot, MealSuggestion> changes,
  ) => _operation(operation, 'meal_plan', day, () async {
    if (day != clock.today ||
        changes.isEmpty ||
        changes.keys.any((slot) => !mainMealSlots.contains(slot))) {
      throw const RuleViolation('Choose a meal to plan for today.');
    }
    final current = await mealPlan(day);
    if (current.revision != expectedRevision) {
      throw const RuleViolation(
        'The meal plan changed. Review the current plan again.',
      );
    }
    final logged = (await mealsOn(day)).map((entry) => entry.slot).toSet();
    if (changes.keys.any(logged.contains)) {
      throw const RuleViolation(
        'A meal has already been logged. Review the remaining meals.',
      );
    }
    final revision = current.revision + 1;
    await _sql(
      '''
      INSERT INTO meal_plan_days (profile_id, local_date, revision, updated_at, last_operation)
      VALUES (?, ?, ?, ?, ?) ON CONFLICT(profile_id, local_date) DO UPDATE SET
        revision = excluded.revision, updated_at = excluded.updated_at, last_operation = excluded.last_operation
    ''',
      [_profileId, day, revision, _now, operation],
    );
    for (final change in changes.entries) {
      final suggestion = change.value;
      suggestion.validate();
      if (suggestion.recipeVersionId case final version?) {
        final saved = await recipeVersion(version);
        if ((await recipe(saved.id)).versionId != version) {
          throw const RuleViolation(
            'A saved recipe changed. Choose its current version.',
          );
        }
      }
      final slot = change.key.name;
      await _sql(
        '''
        INSERT INTO planned_meals VALUES (?, ?, ?, ?)
        ON CONFLICT(profile_id, local_date, meal_slot) DO UPDATE SET suggestion = excluded.suggestion
      ''',
        [_profileId, day, slot, suggestion.toStorage()],
      );
      await _sql(
        'DELETE FROM grocery_item_links WHERE profile_id = ? AND local_date = ? AND meal_slot = ?',
        [_profileId, day, slot],
      );
      for (final (index, item) in suggestion.ingredients.indexed) {
        await _sql(
          '''
          INSERT INTO grocery_item_links (profile_id, local_date, meal_slot, position, item_key,
            label, amount, unit, category) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ''',
          [
            _profileId,
            day,
            slot,
            index,
            item.key,
            item.label.trim(),
            item.amount,
            item.unit.name,
            item.category.name,
          ],
        );
      }
    }
    return revision.toString();
  });

  Future<GroceryList> groceryList(String day) => _db.transaction(() async {
    final plan = await mealPlan(day);
    final purchased = await _rows(
      '''
      SELECT * FROM grocery_items WHERE profile_id = ? AND local_date = ? AND removed = 0
      ORDER BY updated_at DESC, rowid DESC
    ''',
      [_profileId, day],
    );
    final links = await _rows(
      '''
      SELECT l.* FROM grocery_item_links l WHERE l.profile_id = ? AND l.local_date = ?
      AND NOT EXISTS (
        SELECT 1 FROM meal_entries m WHERE m.profile_id = l.profile_id AND m.local_date = l.local_date
          AND m.meal_slot = l.meal_slot AND m.removed = 0
      )
      ORDER BY l.meal_slot, l.position
    ''',
      [_profileId, day],
    );
    final settings = await _rows(
      'SELECT * FROM grocery_overrides WHERE profile_id = ? AND local_date = ?',
      [_profileId, day],
    );
    final grouped = <(String, PortionUnit), List<QueryRow>>{};
    for (final row in links) {
      (grouped[_groceryIdentity(row)] ??= []).add(row);
    }
    final overrides = {for (final row in settings) _groceryIdentity(row): row};
    final manual = <GroceryRow>[];
    final checked = <GroceryRow>[];
    final coverage = <(String, PortionUnit), double>{};
    final confirmedUnmeasured = <String>{};
    for (final row in purchased) {
      final identity = _groceryIdentity(row);
      final amount = row.readNullable<double>('amount');
      final item = GroceryRow(
        id: row.read('id'),
        need: _ingredientFromRow(row, amount),
        state: GroceryState.values.byName(row.read('state')),
        manual: row.read<String>('origin') == 'manual',
        lastOperation: row.read('last_operation'),
        requirementKey: row.readNullable('requirement_key'),
        meals: _linkedSlots(grouped[identity] ?? const []),
      );
      if (item.state.checked) {
        checked.add(item);
        if (item.requirementKey case final key?) confirmedUnmeasured.add(key);
        if (amount != null) {
          coverage.update(
            identity,
            (known) => known + amount,
            ifAbsent: () => amount,
          );
        }
      } else {
        manual.add(item);
      }
    }

    final outstanding = [...manual];
    for (final group in grouped.entries) {
      final rows = group.value;
      final amounts = rows
          .map((row) => row.readNullable<double>('amount'))
          .toList();
      final total = amounts.any((value) => value == null)
          ? null
          : amounts.fold(0.0, (sum, value) => sum + value!);
      final adjustment = overrides[group.key];
      final original = adjustment?.readNullable<double>('original_amount');
      final choice = adjustment?.read<String>('choice');
      final sameRequirement =
          adjustment != null && _sameAmount(original, total);
      if (sameRequirement && choice == 'hidden') continue;
      final target =
          (sameRequirement
              ? adjustment.readNullable<double>('override_amount')
              : null) ??
          total;
      final lacking = target == null
          ? null
          : target - (coverage[group.key] ?? 0);
      if (lacking != null && lacking <= 0.000001) continue;
      final requirement = target == null
          ? jsonEncode([
              group.key.$1,
              group.key.$2.name,
              for (final row in rows)
                [
                  row.read<String>('meal_slot'),
                  plan.meals[MealSlot.values.byName(row.read('meal_slot'))]?.id,
                  row.read<int>('position'),
                  row.readNullable<double>('amount'),
                ],
            ])
          : null;
      if (confirmedUnmeasured.contains(requirement)) continue;
      outstanding.add(
        GroceryRow(
          need: _ingredientFromRow(rows.first, lacking),
          originalAmount: total,
          state: choice == 'needed' ? GroceryState.needed : GroceryState.check,
          meals: _linkedSlots(rows),
          lastOperation: adjustment?.read('last_operation'),
          requirementKey: requirement,
        ),
      );
    }
    outstanding.sort((a, b) {
      final byCategory = a.need.category.index.compareTo(b.need.category.index);
      return byCategory != 0 ? byCategory : a.need.key.compareTo(b.need.key);
    });
    return GroceryList(plan.revision, outstanding, checked);
  });

  Future<PantryStatus> ingredientStatus(
    String day,
    IngredientNeed need,
    GroceryList list,
  ) async {
    final identity = (need.key, need.unit);
    final amount = need.amount;
    final have = list.checked
        .where((row) => row.identity == identity)
        .fold(0.0, (sum, row) => sum + (row.need.amount ?? 0));
    if (amount != null && have + 0.000001 >= amount) {
      return const PantryStatus(GroceryState.have);
    }
    if (list.open.any(
      (row) => row.identity == identity && row.state == GroceryState.needed,
    )) {
      return const PantryStatus(GroceryState.needed);
    }
    final seen = await _row(
      '''
      SELECT o.observed_at FROM pantry_observations o JOIN grocery_items g ON g.id = o.item_id
      WHERE o.profile_id = ? AND o.item_key = ? AND o.unit = ? AND g.removed = 0
        AND o.operation_id = g.last_operation AND o.observed_at >= ? AND g.local_date <= ?
      ORDER BY o.observed_at DESC LIMIT 1
    ''',
      [
        _profileId,
        need.key,
        need.unit.name,
        clock.now.subtract(const Duration(hours: 36)).millisecondsSinceEpoch,
        day,
      ],
    );
    return PantryStatus(
      GroceryState.check,
      lastSeen: seen == null ? null : _fromEpoch(seen.read('observed_at')),
    );
  }

  Future<String> addGrocery(
    String operation,
    String day,
    IngredientNeed item,
  ) => _operation(operation, 'grocery_add', day, () async {
    item.validate();
    return _insertGrocery(
      operation,
      day,
      item,
      GroceryState.needed,
      manual: true,
    );
  });

  Future<String> markGrocery(
    String operation,
    String day,
    GroceryRow expected,
    GroceryState state,
  ) => _operation(operation, 'grocery_mark', day, () async {
    final current = await _currentGrocery(day, expected);
    if (state == GroceryState.check) {
      throw const RuleViolation('Choose a shopping status.');
    }
    if (current.id case final id?) {
      final prior = await _groceryRecord(id);
      await _groceryHistory(operation, id, 'item', prior);
      await _sql(
        'UPDATE grocery_items SET state = ?, last_operation = ?, updated_at = ? WHERE id = ?',
        [state.name, operation, _now, id],
      );
      if (state.checked) {
        await _observePantry(id, current.need, state, operation);
      }
      return id;
    }
    if (state.checked) {
      return _insertGrocery(
        operation,
        day,
        current.need,
        state,
        manual: false,
        requirementKey: current.requirementKey,
      );
    }
    return _setGroceryOverride(
      operation,
      day,
      current,
      'needed',
      preserveAdjustment: true,
    );
  });

  Future<String> editGrocery(
    String operation,
    String day,
    GroceryRow expected,
    IngredientNeed item,
  ) => _operation(operation, 'grocery_edit', day, () async {
    item.validate();
    final current = await _currentGrocery(day, expected);
    if (current.id case final id?) {
      final prior = await _groceryRecord(id);
      if (!current.manual && (current.identity != (item.key, item.unit))) {
        throw const RuleViolation('Keep the linked ingredient name and unit.');
      }
      await _groceryHistory(operation, id, 'item', prior);
      await _sql(
        '''
        UPDATE grocery_items SET item_key = ?, label = ?, amount = ?, unit = ?, category = ?,
          last_operation = ?, updated_at = ? WHERE id = ?
      ''',
        [
          item.key,
          item.label.trim(),
          item.amount,
          item.unit.name,
          item.category.name,
          operation,
          _now,
          id,
        ],
      );
      if (current.state.checked) {
        await _observePantry(id, item, current.state, operation);
      }
      return id;
    }
    if (current.identity != (item.key, item.unit)) {
      throw const RuleViolation('Keep the linked ingredient name and unit.');
    }
    final checked = (await groceryList(day)).checked
        .where((row) => row.identity == current.identity)
        .fold(0.0, (sum, row) => sum + (row.need.amount ?? 0));
    return _setGroceryOverride(
      operation,
      day,
      current,
      current.state == GroceryState.needed ? 'needed' : 'check',
      adjusted: item.amount == null ? null : item.amount! + checked,
    );
  });

  Future<String> removeGrocery(
    String operation,
    String day,
    GroceryRow expected,
  ) => _operation(operation, 'grocery_remove', day, () async {
    final current = await _currentGrocery(day, expected);
    if (current.id case final id?) {
      await _groceryHistory(operation, id, 'item', await _groceryRecord(id));
      await _sql(
        'UPDATE grocery_items SET removed = 1, last_operation = ?, updated_at = ? WHERE id = ?',
        [operation, _now, id],
      );
      return id;
    }
    return _setGroceryOverride(operation, day, current, 'hidden');
  });

  Future<String> undoGrocery(
    String operation,
    String day,
    String applied,
  ) => _operation(operation, 'grocery_undo', day, () async {
    final event = await _row(
      'SELECT * FROM grocery_changes WHERE operation_id = ?',
      [applied],
    );
    if (event == null) throw const RuleViolation('This change is unavailable.');
    final target = event.read<String>('target');
    final record = event.read<String>('record_id');
    final table = target == 'item' ? 'grocery_items' : 'grocery_overrides';
    final found = await _row(
      'SELECT last_operation FROM $table WHERE id = ? AND profile_id = ? AND local_date = ?',
      [record, _profileId, day],
    );
    if (found?.read<String>('last_operation') != applied) {
      throw const RuleViolation('This item changed. Open its current entry.');
    }
    final raw = event.readNullable<String>('prior');
    final before = raw == null ? null : jsonDecode(raw) as Map<String, dynamic>;
    if (target == 'override') {
      if (before == null) {
        await _sql('DELETE FROM grocery_overrides WHERE id = ?', [record]);
      } else {
        await _sql(
          '''
          UPDATE grocery_overrides SET choice = ?, override_amount = ?, original_amount = ?,
            last_operation = ? WHERE id = ?
        ''',
          [
            before['choice'],
            before['override_amount'],
            before['original_amount'],
            operation,
            record,
          ],
        );
      }
    } else if (before == null) {
      await _sql(
        'UPDATE grocery_items SET removed = 1, last_operation = ?, updated_at = ? WHERE id = ?',
        [operation, _now, record],
      );
    } else {
      await _sql(
        '''
        UPDATE grocery_items SET item_key = ?, label = ?, amount = ?, unit = ?, category = ?,
          state = ?, removed = ?, last_operation = ?, updated_at = ? WHERE id = ?
      ''',
        [
          before['item_key'],
          before['label'],
          before['amount'],
          before['unit'],
          before['category'],
          before['state'],
          before['removed'],
          operation,
          before['updated_at'],
          record,
        ],
      );
      final restored = await _groceryRecord(record);
      final state = GroceryState.values.byName(restored.read('state'));
      if (state.checked && restored.read<int>('removed') == 0) {
        await _observePantry(
          record,
          _ingredientFromRow(restored, restored.readNullable('amount')),
          state,
          operation,
          recordedAt: restored.read('updated_at'),
        );
      }
    }
    return record;
  });

  Future<GroceryRow> _currentGrocery(String day, GroceryRow expected) async {
    final list = await groceryList(day);
    for (final row in [...list.open, ...list.checked]) {
      if (row.id == expected.id &&
          row.identity == expected.identity &&
          row.state == expected.state &&
          row.lastOperation == expected.lastOperation &&
          row.requirementKey == expected.requirementKey &&
          _sameAmount(row.need.amount, expected.need.amount) &&
          _sameAmount(row.originalAmount, expected.originalAmount) &&
          setEquals(row.meals, expected.meals)) {
        return row;
      }
    }
    throw const RuleViolation(
      'The grocery list changed. Open the current item.',
    );
  }

  Future<String> _insertGrocery(
    String operation,
    String day,
    IngredientNeed item,
    GroceryState state, {
    required bool manual,
    String? requirementKey,
  }) async {
    final id = newId();
    await _sql(
      '''
      INSERT INTO grocery_items (id, profile_id, local_date, item_key, label, amount, unit, category,
        origin, state, last_operation, updated_at, requirement_key) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''',
      [
        id,
        _profileId,
        day,
        item.key,
        item.label.trim(),
        item.amount,
        item.unit.name,
        item.category.name,
        manual ? 'manual' : 'linked',
        state.name,
        operation,
        _now,
        requirementKey,
      ],
    );
    await _groceryHistory(operation, id, 'item', null);
    if (state.checked) await _observePantry(id, item, state, operation);
    return id;
  }

  Future<String> _setGroceryOverride(
    String operation,
    String day,
    GroceryRow row,
    String choice, {
    double? adjusted,
    bool preserveAdjustment = false,
  }) async {
    final prior = await _row(
      '''
      SELECT * FROM grocery_overrides WHERE profile_id = ? AND local_date = ? AND item_key = ? AND unit = ?
    ''',
      [_profileId, day, row.need.key, row.need.unit.name],
    );
    final id = prior?.read<String>('id') ?? newId();
    final amount =
        preserveAdjustment &&
            _sameAmount(
              prior?.readNullable('original_amount'),
              row.originalAmount,
            )
        ? prior?.readNullable<double>('override_amount')
        : adjusted;
    await _groceryHistory(operation, id, 'override', prior);
    await _sql(
      '''
      INSERT INTO grocery_overrides VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
      ON CONFLICT(id) DO UPDATE SET choice = excluded.choice, override_amount = excluded.override_amount,
        original_amount = excluded.original_amount, last_operation = excluded.last_operation
    ''',
      [
        id,
        _profileId,
        day,
        row.need.key,
        row.need.unit.name,
        choice,
        amount,
        row.originalAmount,
        operation,
      ],
    );
    return id;
  }

  Future<QueryRow> _groceryRecord(String id) async => (await _row(
    'SELECT * FROM grocery_items WHERE profile_id = ? AND id = ?',
    [_profileId, id],
  ))!;

  Future<void> _groceryHistory(
    String op,
    String record,
    String target,
    QueryRow? prior,
  ) => _sql('INSERT INTO grocery_changes VALUES (?, ?, ?, ?, ?)', [
    op,
    record,
    target,
    prior == null ? null : jsonEncode(prior.data),
    _now,
  ]);

  Future<void> _observePantry(
    String item,
    IngredientNeed ingredient,
    GroceryState state,
    String operation, {
    int? recordedAt,
  }) => _sql(
    'INSERT INTO pantry_observations VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
    [
      newId(),
      _profileId,
      item,
      ingredient.key,
      ingredient.unit.name,
      ingredient.amount,
      state.name,
      recordedAt ?? _now,
      operation,
    ],
  );
}

(String, PortionUnit) _groceryIdentity(QueryRow row) =>
    (row.read('item_key'), PortionUnit.values.byName(row.read('unit')));

IngredientNeed _ingredientFromRow(QueryRow row, double? amount) =>
    IngredientNeed(
      row.read('label'),
      PortionUnit.values.byName(row.read('unit')),
      amount,
      GroceryCategory.values.byName(row.read('category')),
    );

Set<MealSlot> _linkedSlots(List<QueryRow> rows) => {
  for (final row in rows) MealSlot.values.byName(row.read('meal_slot')),
};

bool _sameAmount(double? a, double? b) =>
    a == b || (a != null && b != null && (a - b).abs() < 0.000001);
