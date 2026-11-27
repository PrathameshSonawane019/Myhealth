part of 'store.dart';

const _versionFields = '''
  v.id AS version_id, v.food_id, v.name, v.source, v.source_note, v.basis,
  v.reference_size, v.reference_unit, v.barcode,
  (SELECT json_group_object(n.nutrient, n.value) FROM food_nutrients n
    WHERE n.food_version_id = v.id) AS label_values
''';

const _lastConfirmedMeal = '''
  SELECT m.id FROM meal_entries m
  JOIN food_versions past ON past.id = m.food_version_id
  JOIN applied_operations c ON c.id = m.confirmation_operation
  WHERE m.profile_id = f.profile_id AND past.food_id = f.id AND m.removed = 0
  ORDER BY c.rowid DESC LIMIT 1
''';

const _savedSelect =
    '''
  SELECT $_versionFields, f.favorite, r.id AS recipe_id,
    last.portion AS last_amount, last.portion_unit AS last_unit, last.confirmed_at
  FROM foods f JOIN food_versions v ON v.id = f.active_version_id
  LEFT JOIN recipes r ON r.food_id = f.id
  LEFT JOIN meal_entries last ON last.id = ($_lastConfirmedMeal)
''';

extension RecipeRepository on LocalStore {
  Future<List<SavedFood>> savedFoods() async => [
    for (final row in await _rows(
      '''
      $_savedSelect WHERE f.profile_id = ? AND f.listed = 1
      ORDER BY last.confirmed_at IS NULL, last.confirmed_at DESC, f.rowid DESC
    ''',
      [_profileId],
    ))
      _readSavedFood(row),
  ];

  Future<SavedFood?> savedFood(String foodId) async {
    final row = await _row(
      '$_savedSelect WHERE f.profile_id = ? AND f.id = ? AND f.listed = 1',
      [_profileId, foodId],
    );
    return row == null ? null : _readSavedFood(row);
  }

  Future<List<SavedFood>> barcodeMatches(String barcode) async {
    final key = normalizedBarcode(barcode);
    if (key == null) return const [];
    return [
      for (final row in await _rows(
        '''
        $_savedSelect WHERE f.profile_id = ? AND v.barcode_key = ?
          AND f.listed = 1 AND r.id IS NULL ORDER BY v.name COLLATE NOCASE
      ''',
        [_profileId, key],
      ))
        _readSavedFood(row),
    ];
  }

  SavedFood _readSavedFood(QueryRow row) {
    final amount = row.readNullable<double>('last_amount');
    return SavedFood(
      id: row.read('food_id'),
      versionId: row.read('version_id'),
      food: _readFood(row),
      favorite: row.read<int>('favorite') == 1,
      recipeId: row.readNullable('recipe_id'),
      lastPortion: amount == null
          ? null
          : Portion(amount, PortionUnit.values.byName(row.read('last_unit'))),
    );
  }

  FoodInput _readFood(QueryRow row) => FoodInput(
    name: row.read('name'),
    source: FoodSource.values.byName(row.read('source')),
    sourceNote: row.read('source_note'),
    basis: FoodBasis.values.byName(row.read('basis')),
    referenceSize: row.readNullable('reference_size'),
    referenceUnit: _enumOrNull(
      PortionUnit.values,
      row.readNullable('reference_unit'),
    ),
    barcode: row.readNullable('barcode'),
    nutrients: _readNutrients(row.read('label_values')),
  );

  Future<QueryRow?> _foodVersion(String id) => _row(
    '''
    SELECT $_versionFields FROM food_versions v JOIN foods f ON f.id = v.food_id
    WHERE f.profile_id = ? AND v.id = ?
  ''',
    [_profileId, id],
  );

  Future<String> _makeFood({bool listed = true}) async {
    final id = newId();
    await _sql(
      'INSERT INTO foods (id, profile_id, created_at, listed) VALUES (?, ?, ?, ?)',
      [id, _profileId, _now, listed ? 1 : 0],
    );
    return id;
  }

  void _validateFood(FoodInput food) {
    if (food.name.trim().isEmpty) {
      throw const RuleViolation('Enter a food or meal name.');
    }
    if (food.barcode case final code? when normalizedBarcode(code) == null) {
      throw const RuleViolation('Check the digits on the product barcode.');
    }
    food.calculate(Portion(food.basis.amount.toDouble(), food.basis.unit));
  }

  Future<String> _writeFoodVersion(
    String foodId,
    FoodInput food, {
    CaptureInfo? capture,
    String? extraction,
  }) async {
    _validateFood(food);
    _validateCapture(capture);
    final id = newId();
    final barcode = food.barcode?.trim();
    await _sql(
      '''
      INSERT INTO food_versions (id, food_id, name, source, source_note, basis, reference_size,
        reference_unit, captured_at, barcode, barcode_key, capture_meta, extraction_meta)
      VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''',
      [
        id,
        foodId,
        food.name.trim(),
        food.source.name,
        food.sourceNote.trim(),
        food.basis.name,
        food.referenceSize,
        food.referenceUnit?.name,
        _now,
        barcode,
        barcode == null ? null : normalizedBarcode(barcode),
        capture?.toStorage(),
        extraction,
      ],
    );
    for (final nutrient in food.nutrients.entries) {
      await _sql('INSERT INTO food_nutrients VALUES (?, ?, ?, ?)', [
        id,
        nutrient.key.name,
        nutrient.value,
        nutrient.key.unit,
      ]);
    }
    return id;
  }

  Future<void> _activateFood(String id, String version) => _sql(
    'UPDATE foods SET active_version_id = ? WHERE id = ? AND profile_id = ?',
    [version, id, _profileId],
  );

  Future<String> saveLibraryFood(MealDraft draft, FoodInput food) =>
      _operation(draft.id, 'library_food', draft.day, () async {
        final priorId = draft.repeatingFoodId;
        final prior = priorId == null ? null : await savedFood(priorId);
        if (priorId != null &&
            (prior == null ||
                prior.recipeId != null ||
                prior.versionId != draft.baseVersionId)) {
          throw const RuleViolation(
            'This saved food changed. Open its current version to edit it.',
          );
        }
        _validateCapture(draft.capture);
        _requireFoodBasis(draft);
        final id = prior?.id ?? await _makeFood();
        final version = await _writeFoodVersion(
          id,
          food,
          capture: draft.capture,
          extraction: await acceptedExtraction(draft.id),
        );
        await _activateFood(id, version);
        await _sql(
          'DELETE FROM capture_drafts WHERE id = ? AND profile_id = ?',
          [draft.id, _profileId],
        );
        return id;
      });

  Future<String> setFavorite(String operation, String foodId, bool favorite) =>
      _operation(operation, 'favorite_food', null, () async {
        if (await savedFood(foodId) == null) {
          throw const RuleViolation('This saved food is unavailable.');
        }
        await _sql(
          'UPDATE foods SET favorite = ? WHERE id = ? AND profile_id = ?',
          [favorite ? 1 : 0, foodId, _profileId],
        );
        return foodId;
      });

  Future<List<SavedRecipe>> recipes() async => [
    for (final row in await _rows(
      'SELECT active_version_id FROM recipes WHERE profile_id = ? ORDER BY rowid DESC',
      [_profileId],
    ))
      await recipeVersion(row.read('active_version_id')),
  ];

  Future<SavedRecipe> recipe(String id) async {
    final row = await _row(
      'SELECT active_version_id FROM recipes WHERE id = ? AND profile_id = ?',
      [id, _profileId],
    );
    if (row == null) throw const RuleViolation('This recipe is unavailable.');
    return recipeVersion(row.read('active_version_id'));
  }

  Future<SavedRecipe> recipeVersion(String id) async {
    final row = await _row(
      '''
      SELECT $_versionFields, rv.*, f.favorite, last.portion AS last_amount, last.portion_unit AS last_unit
      FROM recipe_versions rv JOIN recipes r ON r.id = rv.recipe_id
      JOIN foods f ON f.id = r.food_id JOIN food_versions v ON v.id = rv.food_version_id
      LEFT JOIN meal_entries last ON last.id = ($_lastConfirmedMeal)
      WHERE r.profile_id = ? AND rv.id = ?
    ''',
      [_profileId, id],
    );
    if (row == null) {
      throw const RuleViolation('This recipe version is unavailable.');
    }
    final food = _readSavedFood(row);
    final ingredients = await _rows(
      '''
      SELECT $_versionFields, i.amount, i.unit, i.category FROM recipe_ingredients i
      JOIN food_versions v ON v.id = i.food_version_id
      WHERE i.recipe_version_id = ? ORDER BY i.position
    ''',
      [id],
    );
    return SavedRecipe(
      id: row.read('recipe_id'),
      versionId: id,
      version: row.read('revision'),
      savedFood: food,
      input: RecipeInput(
        name: food.food.name,
        yieldGrams: row.readNullable('yield_g'),
        servings: row.readNullable('servings'),
        prepMinutes: row.readNullable('prep_min'),
        instructions: row.read('instructions'),
        ingredients: [
          for (final item in ingredients)
            RecipeIngredient(
              food: _readFood(item),
              foodVersionId: item.read('version_id'),
              portion: Portion(
                item.read('amount'),
                PortionUnit.values.byName(item.read('unit')),
              ),
              category: GroceryCategory.values.byName(item.read('category')),
            ),
        ],
      ),
    );
  }

  Future<String> saveRecipe(
    String operation,
    RecipeInput input, {
    String? recipeId,
    String? expectedVersion,
  }) => _operation(operation, 'save_recipe', null, () async {
    final prior = recipeId == null ? null : await recipe(recipeId);
    if (prior != null && prior.versionId != expectedVersion) {
      throw const RuleViolation(
        'This recipe changed. Reopen its latest version to edit it.',
      );
    }
    final pinned = <RecipeIngredient>[];
    for (final item in input.ingredients) {
      final existing = item.foodVersionId;
      if (existing == null) {
        final id = await _makeFood(listed: false);
        final version = await _writeFoodVersion(id, item.food);
        await _activateFood(id, version);
        pinned.add(
          RecipeIngredient(
            food: item.food,
            foodVersionId: version,
            portion: item.portion,
            category: item.category,
          ),
        );
      } else {
        final version = await _foodVersion(existing);
        if (version == null) {
          throw const RuleViolation('An ingredient source is unavailable.');
        }
        pinned.add(
          RecipeIngredient(
            food: _readFood(version),
            foodVersionId: existing,
            portion: item.portion,
            category: item.category,
          ),
        );
      }
    }
    final confirmed = RecipeInput(
      name: input.name,
      ingredients: pinned,
      servings: input.servings,
      yieldGrams: input.yieldGrams,
      prepMinutes: input.prepMinutes,
      instructions: input.instructions,
    )..validate();
    final id = recipeId ?? newId();
    final foodId = prior?.savedFood.id ?? await _makeFood();
    if (prior == null) {
      await _sql(
        'INSERT INTO recipes (id, food_id, profile_id, created_at) VALUES (?, ?, ?, ?)',
        [id, foodId, _profileId, _now],
      );
    }
    final version = newId();
    final foodVersion = await _writeFoodVersion(foodId, confirmed.toFood());
    await _sql(
      '''
      INSERT INTO recipe_versions (id, recipe_id, food_version_id, revision,
        yield_g, servings, prep_min, instructions, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
    ''',
      [
        version,
        id,
        foodVersion,
        (prior?.version ?? 0) + 1,
        confirmed.yieldGrams,
        confirmed.servings,
        confirmed.prepMinutes,
        confirmed.instructions.trim(),
        _now,
      ],
    );
    for (final (index, item) in pinned.indexed) {
      await _sql('INSERT INTO recipe_ingredients VALUES (?, ?, ?, ?, ?, ?)', [
        version,
        index,
        item.foodVersionId,
        item.portion.amount,
        item.portion.unit.name,
        item.category.name,
      ]);
    }
    await _sql('UPDATE recipes SET active_version_id = ? WHERE id = ?', [
      version,
      id,
    ]);
    await _activateFood(foodId, foodVersion);
    return id;
  });
}
