part of 'store.dart';

const _mealSelect = '''
  SELECT m.*, v.food_id, v.name, v.source, v.source_note, v.basis,
    v.reference_size, v.reference_unit, v.barcode, v.extraction_meta AS source_extraction,
    (SELECT json_group_object(n.nutrient, n.value) FROM food_nutrients n
      WHERE n.food_version_id = v.id) AS label_values
  FROM meal_entries m JOIN food_versions v ON v.id = m.food_version_id
''';

extension DiaryRepository on LocalStore {
  Future<List<MealEntry>> mealsOn(String day) async => [
    for (final row in await _rows(
      '''
      $_mealSelect WHERE m.profile_id = ? AND m.local_date = ? AND m.removed = 0
      ORDER BY m.occurred_at, m.rowid
    ''',
      [_profileId, day],
    ))
      _readMeal(row),
  ];

  Future<List<MealEntry>> recentMeals() async {
    final rows = await _rows(
      '''
      $_mealSelect
      JOIN applied_operations c ON c.id = m.confirmation_operation
      WHERE m.profile_id = ? AND m.removed = 0
      ORDER BY c.rowid DESC
    ''',
      [_profileId],
    );
    final seen = <String>{};
    return [
      for (final row in rows)
        if (seen.add(row.read('food_id'))) _readMeal(row),
    ];
  }

  Future<MealEntry?> meal(String id) async {
    final row = await _row(
      '$_mealSelect WHERE m.profile_id = ? AND m.id = ? AND m.removed = 0',
      [_profileId, id],
    );
    return row == null ? null : _readMeal(row);
  }

  MealEntry _readMeal(QueryRow row) {
    final at = row.readNullable<int>('occurred_at');
    return MealEntry(
      id: row.read('id'),
      foodId: row.read('food_id'),
      foodVersionId: row.read('food_version_id'),
      day: row.read('local_date'),
      slot: MealSlot.values.byName(row.read('meal_slot')),
      at: at == null ? null : _fromEpoch(at),
      food: _readFood(row),
      portion: Portion(
        row.read('portion'),
        PortionUnit.values.byName(row.read('portion_unit')),
      ),
      snapshot: _readNutrients(row.read('nutrient_snapshot')),
      lastOperation: row.read('last_operation'),
      recipeVersionId: row.readNullable('recipe_version_id'),
      capture: CaptureInfo.fromStorage(row.readNullable('capture_meta')),
      extractionEvidence:
          row.readNullable<String>('extraction_meta') ??
          row.readNullable('source_extraction'),
    );
  }

  Map<Nutrient, double> _readNutrients(String json) => {
    for (final entry in (jsonDecode(json) as Map<String, dynamic>).entries)
      Nutrient.values.byName(entry.key): (entry.value as num).toDouble(),
  };

  Future<List<MealDraft>> draftsOn(String day) async => [
    for (final row in await _rows(
      '''
      SELECT * FROM capture_drafts WHERE profile_id = ? AND local_date = ?
      ORDER BY updated_at DESC, rowid DESC
    ''',
      [_profileId, day],
    ))
      _readDraft(row),
  ];

  Future<MealDraft?> draft(String id) async {
    final row = await _row(
      'SELECT * FROM capture_drafts WHERE id = ? AND profile_id = ?',
      [id, _profileId],
    );
    return row == null ? null : _readDraft(row);
  }

  MealDraft _readDraft(QueryRow row) => MealDraft(
    id: row.read('id'),
    day: row.read('local_date'),
    slot: MealSlot.values.byName(row.read('meal_slot')),
    editingId: row.readNullable('editing_id'),
    repeatingFoodId: row.readNullable('repeating_food_id'),
    baseVersionId: row.readNullable('base_version_id'),
    originalOperation: row.readNullable('original_operation'),
    recipeVersionId: row.readNullable('recipe_version_id'),
    capture: CaptureInfo.fromStorage(row.readNullable('capture_meta')),
    libraryOnly: row.read<int>('library_only') == 1,
    fields: Map<String, String>.from(
      jsonDecode(row.read('editable_fields')) as Map,
    ),
  );

  Future<bool> _wasSubmitted(String id) async =>
      await _row('SELECT 1 FROM applied_operations WHERE id = ?', [id]) != null;

  Future<void> saveDraft(MealDraft draft, {bool announce = false}) async {
    await _db.transaction(() => _saveDraftRow(draft));
    if (announce) _changed();
  }

  Future<void> _saveDraftRow(MealDraft draft) async {
    if (await _wasSubmitted(draft.id)) return;
    _validateCapture(draft.capture);
    await _sql(
      '''
        INSERT INTO capture_drafts (
          id, profile_id, local_date, meal_slot, editing_id, repeating_food_id,
          base_version_id, original_operation, editable_fields, updated_at, recipe_version_id,
          capture_meta, library_only
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (id) DO UPDATE SET local_date = excluded.local_date,
          meal_slot = excluded.meal_slot, editable_fields = excluded.editable_fields,
          updated_at = excluded.updated_at, capture_meta = excluded.capture_meta,
          repeating_food_id = excluded.repeating_food_id, base_version_id = excluded.base_version_id
    ''',
      [
        draft.id,
        _profileId,
        draft.day,
        draft.slot.name,
        draft.editingId,
        draft.repeatingFoodId,
        draft.baseVersionId,
        draft.originalOperation,
        jsonEncode(draft.fields),
        _now,
        draft.recipeVersionId,
        draft.capture?.toStorage(),
        draft.libraryOnly ? 1 : 0,
      ],
    );
  }

  Future<void> discardDraft(String id) async {
    final removed = await _write(() async {
      final existing = await draft(id);
      await _sql('DELETE FROM capture_drafts WHERE profile_id = ? AND id = ?', [
        _profileId,
        id,
      ]);
      return existing?.capture;
    });
    for (final file in removed?.files ?? const <String>[]) {
      await _removeUnusedPhoto(file);
    }
  }

  Future<String> recordMeal(
    MealDraft draft,
    FoodInput proposed,
    Portion portion,
  ) => _operation(draft.id, 'record_meal', draft.day, () async {
    if (draft.day.compareTo(clock.today) > 0) {
      throw const RuleViolation('Choose today or an earlier meal date.');
    }
    if (draft.libraryOnly) {
      throw const RuleViolation('Choose a portion to log from the food diary.');
    }
    _validateCapture(draft.capture);
    final editingId = draft.editingId;
    final existing = editingId == null ? null : await meal(editingId);
    if (editingId != null &&
        (existing == null ||
            existing.lastOperation != draft.originalOperation)) {
      throw const RuleViolation(
        'This entry changed. Reopen it from the diary to edit it.',
      );
    }
    final recipeVersionId = draft.recipeVersionId;
    final recipe = recipeVersionId == null
        ? null
        : await _loggableRecipe(recipeVersionId, existing);
    final food = recipe?.savedFood.food ?? proposed;
    _requireFoodBasis(draft);
    final snapshot = food.calculate(portion);
    final extracted =
        await acceptedExtraction(draft.id) ?? existing?.extractionEvidence;
    final version =
        recipe?.savedFood.versionId ??
        await _confirmMealSource(draft, existing, food, extracted);
    final coverage = recipe == null
        ? null
        : jsonEncode(recipe.input.coverage.snapshot);
    final capture = draft.capture?.toStorage();
    final id = editingId ?? newId();
    final int? at = existing?.day == draft.day
        ? existing?.at?.millisecondsSinceEpoch
        : draft.day == clock.today
        ? _now
        : null;
    final nutrients = jsonEncode({
      for (final entry in snapshot.entries) entry.key.name: entry.value,
    });
    if (existing != null) {
      await _saveMealHistory(id, draft.id);
      await _sql(
        '''
        UPDATE meal_entries SET food_version_id = ?, local_date = ?, occurred_at = ?, meal_slot = ?,
          portion = ?, portion_unit = ?, nutrient_snapshot = ?, last_operation = ?,
          confirmation_operation = ?, confirmed_at = ?, recipe_version_id = ?, capture_meta = ?,
          nutrient_coverage = ?, extraction_meta = ? WHERE id = ?
      ''',
        [
          version,
          draft.day,
          at,
          draft.slot.name,
          portion.amount,
          portion.unit.name,
          nutrients,
          draft.id,
          draft.id,
          _now,
          recipeVersionId,
          capture,
          coverage,
          extracted,
          id,
        ],
      );
    } else {
      await _sql(
        '''
        INSERT INTO meal_entries (id, profile_id, food_version_id, local_date, occurred_at, meal_slot,
          portion, portion_unit, nutrient_snapshot, last_operation, confirmation_operation, confirmed_at,
          recipe_version_id, capture_meta, nutrient_coverage, extraction_meta
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      ''',
        [
          id,
          _profileId,
          version,
          draft.day,
          at,
          draft.slot.name,
          portion.amount,
          portion.unit.name,
          nutrients,
          draft.id,
          draft.id,
          _now,
          recipeVersionId,
          capture,
          coverage,
          extracted,
        ],
      );
    }
    await _sql('DELETE FROM capture_drafts WHERE id = ? AND profile_id = ?', [
      draft.id,
      _profileId,
    ]);
    return id;
  });

  Future<SavedRecipe> _loggableRecipe(
    String version,
    MealEntry? existing,
  ) async {
    final pinned = await recipeVersion(version);
    if (!pinned.input.ready) {
      throw const RuleViolation(
        'Add ingredients and a finished yield or serving count.',
      );
    }
    if (existing == null) {
      final current = await recipe(pinned.id);
      if (current.versionId != version) {
        throw const RuleViolation(
          'This recipe was updated. Review the latest version to log it.',
        );
      }
    } else if (existing.recipeVersionId != version) {
      throw const RuleViolation(
        'Open the original entry to correct its portion.',
      );
    }
    return pinned;
  }

  Future<String> _confirmMealSource(
    MealDraft draft,
    MealEntry? existing,
    FoodInput proposed,
    String? extracted,
  ) async {
    _validateFood(proposed);
    final knownId = existing?.foodId ?? draft.repeatingFoodId;
    final known = knownId == null ? null : await savedFood(knownId);
    if (knownId != null && (known == null || known.recipeId != null)) {
      throw const RuleViolation(
        'Open this food from its current saved version.',
      );
    }
    final foodId = known?.id ?? await _makeFood();
    final baseId = draft.baseVersionId;
    final base = baseId == null ? null : await _foodVersion(baseId);
    if (baseId != null &&
        (base == null || base.read<String>('food_id') != foodId)) {
      throw const RuleViolation('This food source is unavailable.');
    }
    if (base != null && _sameSource(base, proposed)) return baseId!;
    final version = await _writeFoodVersion(
      foodId,
      proposed,
      capture: draft.capture,
      extraction: extracted,
    );
    if (known == null || known.versionId == baseId) {
      await _activateFood(foodId, version);
    }
    return version;
  }

  bool _sameSource(QueryRow row, FoodInput proposed) {
    final prior = _readNutrients(row.read('label_values'));
    return row.read<String>('name') == proposed.name.trim() &&
        row.read<String>('source') == proposed.source.name &&
        row.read<String>('source_note') == proposed.sourceNote.trim() &&
        row.read<String>('basis') == proposed.basis.name &&
        row.readNullable<double>('reference_size') == proposed.referenceSize &&
        row.readNullable<String>('reference_unit') ==
            proposed.referenceUnit?.name &&
        row.readNullable<String>('barcode') == proposed.barcode?.trim() &&
        mapEquals(prior, proposed.nutrients);
  }

  Future<void> _saveMealHistory(String id, String operation) async {
    final prior = (await _row('SELECT * FROM meal_entries WHERE id = ?', [
      id,
    ]))!;
    await _sql('INSERT INTO meal_changes VALUES (?, ?, ?, ?)', [
      operation,
      id,
      jsonEncode(prior.data),
      _now,
    ]);
  }

  Future<String> setMealRemoved({
    required String id,
    required String operation,
    required bool removed,
    required String expectedOperation,
    String? discardDraftId,
  }) => _operation(operation, 'meal_visibility', null, () async {
    final prior = await _row(
      'SELECT last_operation FROM meal_entries WHERE profile_id = ? AND id = ?',
      [_profileId, id],
    );
    if (prior?.read<String>('last_operation') != expectedOperation) {
      throw const RuleViolation(
        'This meal has changed. Open the latest entry.',
      );
    }
    await _saveMealHistory(id, operation);
    await _sql(
      'UPDATE meal_entries SET removed = ?, last_operation = ? WHERE id = ?',
      [removed ? 1 : 0, operation, id],
    );
    if (discardDraftId != null) {
      await _sql('DELETE FROM capture_drafts WHERE id = ? AND profile_id = ?', [
        discardDraftId,
        _profileId,
      ]);
    }
    return id;
  });

  Future<List<WaterEntry>> waterOn(String day) async => [
    for (final row in await _rows(
      '''
      SELECT * FROM hydration_entries WHERE profile_id = ? AND local_date = ? AND removed = 0
      ORDER BY occurred_at DESC, rowid DESC
    ''',
      [_profileId, day],
    ))
      WaterEntry(
        row.read('id'),
        row.read('amount_ml'),
        row.read('local_date'),
        _fromEpoch(row.read('occurred_at')),
      ),
  ];

  Future<DateTime?> lastDrink() async {
    final row = await _row(
      '''
      SELECT occurred_at FROM hydration_entries WHERE profile_id = ? AND removed = 0
        AND occurred_at <= ? ORDER BY occurred_at DESC LIMIT 1
    ''',
      [_profileId, _now],
    );
    return row == null ? null : _fromEpoch(row.read('occurred_at'));
  }

  Future<String> logWater({
    required String operation,
    required int amount,
    required DateTime at,
    bool usual = false,
  }) => _operation(operation, 'log_water', clock.dayOf(at), () async {
    _validateWater(amount, at);
    final id = newId();
    await _sql(
      '''
      INSERT INTO hydration_entries (id, profile_id, amount_ml, local_date, occurred_at, last_operation)
      VALUES (?, ?, ?, ?, ?, ?)
    ''',
      [
        id,
        _profileId,
        amount,
        clock.dayOf(at),
        at.millisecondsSinceEpoch,
        operation,
      ],
    );
    if (usual) {
      await _sql(
        'UPDATE profiles SET usual_drink_ml = ?, updated_at = ? WHERE id = ?',
        [amount, _now, _profileId],
      );
    }
    return id;
  });

  Future<String> editWater(
    String operation,
    WaterEntry prior,
    int amount,
    DateTime at,
  ) => _operation(operation, 'edit_water', clock.dayOf(at), () async {
    _validateWater(amount, at);
    final existing = await _waterRow(prior.id);
    if (existing.read<int>('removed') == 1 ||
        existing.read<int>('amount_ml') != prior.amount ||
        existing.read<int>('occurred_at') != prior.at.millisecondsSinceEpoch) {
      throw const RuleViolation('This drink changed. Open it again to edit.');
    }
    await _saveWaterHistory(existing, operation);
    await _sql(
      '''
      UPDATE hydration_entries SET amount_ml = ?, local_date = ?, occurred_at = ?, last_operation = ?
      WHERE id = ?
    ''',
      [amount, clock.dayOf(at), at.millisecondsSinceEpoch, operation, prior.id],
    );
    return prior.id;
  });

  Future<String> setWaterRemoved({
    required String id,
    required String operation,
    required bool removed,
    String? expectedOperation,
  }) => _operation(operation, 'water_visibility', null, () async {
    final prior = await _waterRow(id);
    if (expectedOperation != null &&
        prior.read<String>('last_operation') != expectedOperation) {
      throw const RuleViolation('This drink has changed.');
    }
    await _saveWaterHistory(prior, operation);
    await _sql(
      'UPDATE hydration_entries SET removed = ?, last_operation = ? WHERE id = ?',
      [removed ? 1 : 0, operation, id],
    );
    return id;
  });

  void _validateWater(int amount, DateTime at) {
    if (amount <= 0) {
      throw const RuleViolation('Enter an amount greater than zero.');
    }
    if (at.isAfter(clock.now)) {
      throw const RuleViolation('Choose a time that has already passed.');
    }
  }

  Future<QueryRow> _waterRow(String id) async {
    final row = await _row(
      'SELECT * FROM hydration_entries WHERE profile_id = ? AND id = ?',
      [_profileId, id],
    );
    if (row == null) throw const RuleViolation('This drink is unavailable.');
    return row;
  }

  Future<void> _saveWaterHistory(QueryRow row, String operation) => _sql(
    'INSERT INTO hydration_changes VALUES (?, ?, ?, ?)',
    [operation, row.read<String>('id'), jsonEncode(row.data), _now],
  );
}
