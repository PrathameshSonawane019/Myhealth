import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transformation/src/capture.dart';
import 'package:transformation/src/database.dart';
import 'package:transformation/src/domain.dart';
import 'package:transformation/src/food.dart';
import 'package:transformation/src/recipes.dart';
import 'package:transformation/src/shopping.dart';
import 'package:transformation/src/store.dart';

const _day = '2026-11-30';
const _previous = '2026-11-29';
const _code = '4006381333931';
final _clock = BerlinClock(now: () => DateTime.utc(2026, 11, 30, 4, 10));

const _label = FoodInput(
  name: 'Tofu Natur',
  source: FoodSource.packageLabel,
  basis: FoodBasis.per100g,
  barcode: _code,
  nutrients: {Nutrient.energy: 140, Nutrient.protein: 17},
);

Future<LocalStore> _memory({StoreMode mode = StoreMode.personal}) =>
    LocalStore.connect(
      NativeDatabase.memory(),
      mode,
      clock: _clock,
      seedFixtureDiary: false,
    );

MealDraft _libraryDraft(LocalStore store) => MealDraft(
  id: store.newId(),
  day: _day,
  slot: MealSlot.lunch,
  libraryOnly: true,
);

MealSuggestion _suggestion(String id, double grams) => MealSuggestion(
  id: id,
  name: id,
  instructions: 'Mix and serve.',
  portion: const Portion(1, PortionUnit.serving),
  ingredients: [
    IngredientNeed(
      'Baby spinach',
      PortionUnit.grams,
      grams,
      GroceryCategory.produce,
    ),
  ],
);

void main() {
  test('Phase 1 SQLite upgrades in place with previous meal snapshots and drafts', () async {
    final folder = await Directory.systemTemp.createTemp(
      'transformation-upgrade-',
    );
    addTearDown(() => folder.delete(recursive: true));
    final database = LocalStore.fileFor(folder, StoreMode.personal);
    final legacy = TransformationDatabase.phaseOne(NativeDatabase(database));
    try {
      final statements = [
        "INSERT INTO profiles (id, singleton, mode, display_name, onboarding_step, updated_at) VALUES ('pilot',1,'personal','Pilot',4,1)",
        "INSERT INTO goals (id, profile_id, primary_pct, checkpoint) VALUES ('goal','pilot',20,'2027-05-15')",
        "INSERT INTO routine_preferences (profile_id, gym, diet) VALUES ('pilot','Gym','Vegetarian')",
        "INSERT INTO foods (id, profile_id, created_at) VALUES ('food','pilot',1)",
        "INSERT INTO food_versions (id, food_id, name, source, source_note, basis, captured_at) VALUES ('label','food','Original oats','packageLabel','','per100g',1)",
        "INSERT INTO food_nutrients VALUES ('label','energy',150,'kcal')",
        "INSERT INTO meal_entries (id, profile_id, food_version_id, local_date, meal_slot, portion, portion_unit, nutrient_snapshot, last_operation, confirmation_operation, confirmed_at) VALUES ('meal','pilot','label','$_previous','breakfast',240,'grams','{\"energy\":360}','save','save',1)",
        "INSERT INTO applied_operations (id, profile_id, kind, outcome, occurred_at) VALUES ('save','pilot','record_meal','meal',1)",
        "INSERT INTO capture_drafts (id, profile_id, local_date, meal_slot, editable_fields, updated_at) VALUES ('draft','pilot','$_day','dinner','{\"name\":\"Unfinished food\"}',1)",
        "INSERT INTO hydration_entries (id, profile_id, amount_ml, local_date, occurred_at, last_operation) VALUES ('water','pilot',250,'$_day',1,'drink')",
      ];
      for (final statement in statements) {
        await legacy.customStatement(statement);
      }
    } finally {
      await legacy.close();
    }
    final store = await LocalStore.open(
      folder,
      StoreMode.personal,
      clock: _clock,
    );
    addTearDown(store.close);
    expect((await store.profile()).name, 'Pilot');
    final meal = (await store.mealsOn(_previous)).single;
    expect(meal.foodVersionId, 'label');
    expect(meal.snapshot, {Nutrient.energy: 360});
    expect((await store.savedFoods()).single.lastPortion?.label, '240 g');
    expect(
      (await store.draftsOn(_day)).single.fields['name'],
      'Unfinished food',
    );
    expect((await store.waterOn(_day)).single.amount, 250);
    expect(await store.captureMode(), CaptureMode.label);
    expect((await store.groceryList(_day)).open, isEmpty);
  });

  test(
    'camera mode, selected date and pending gallery survive reopening',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'transformation-capture-',
      );
      addTearDown(() => folder.delete(recursive: true));
      final photo = File.fromUri(folder.uri.resolve('sample.png'));
      await photo.writeAsBytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aG1sAAAAASUVORK5CYII=',
        ),
      );
      final initial = await LocalStore.open(
        folder,
        StoreMode.personal,
        clock: _clock,
      );
      try {
        final draft = await initial.newCapture(_previous, MealSlot.dinner);
        expect(draft.capture?.mode, CaptureMode.label);
        final chosen = draft.update(
          capture: const CaptureInfo(
            CaptureMode.barcode,
            status: CaptureStatus.permissionDenied,
          ),
        );
        await initial.saveCaptureMode(chosen, CaptureMode.barcode);
        await initial.beginGallery(chosen, PhotoRole.primary);
      } finally {
        await initial.close();
      }
      final reopened = await LocalStore.open(
        folder,
        StoreMode.personal,
        clock: _clock,
      );
      addTearDown(reopened.close);
      expect(await reopened.captureMode(), CaptureMode.barcode);
      final pending = (await reopened.pendingGallery())!;
      expect(pending.draft.day, _previous);
      expect(pending.draft.slot, MealSlot.dinner);
      final attached = await reopened.attachPhoto(
        pending.draft,
        photo,
        pending.role,
        fromGallery: true,
      );
      final scanned = await reopened.readBarcode(attached, const []);
      expect(scanned.capture?.status, CaptureStatus.unreadable);
      expect(scanned.day, _previous);
      expect(scanned.slot, MealSlot.dinner);
      expect(await reopened.pendingGallery(), isNull);
      final retained = reopened.mediaFile(scanned.capture?.image)!;
      expect(await retained.exists(), isTrue);
      expect(reopened.mediaFile('../sample.png'), isNull);
      await reopened.discardDraft(scanned.id);
      expect(await retained.exists(), isFalse);
      expect(await photo.exists(), isTrue);
    },
  );

  test(
    'barcode matches current saved labels offline and flags missing or conflicting results',
    () async {
      final store = await _memory();
      addTearDown(store.close);
      expect(normalizedBarcode(_code), '0$_code');
      expect(normalizedBarcode('4006381333932'), isNull);
      final raw = MealDraft(
        id: store.newId(),
        day: _previous,
        slot: MealSlot.lunch,
        capture: const CaptureInfo(CaptureMode.barcode),
      );
      final missing = await store.readBarcode(raw, [_code]);
      expect(missing.capture?.status, CaptureStatus.unknownBarcode);
      expect(missing.fields['barcode'], _code);
      final foodId = await store.saveLibraryFood(_libraryDraft(store), _label);
      final matched = await store.readBarcode(raw, ['0$_code', _code]);
      expect(matched.capture?.status, CaptureStatus.matched);
      expect(matched.repeatingFoodId, foodId);
      expect(matched.fields['name'], 'Tofu Natur');
      expect(matched.day, _previous);
      expect(matched.slot, MealSlot.lunch);
      await store.saveLibraryFood(
        _libraryDraft(store),
        const FoodInput(
          name: 'Alternative label',
          source: FoodSource.packageLabel,
          basis: FoodBasis.per100g,
          barcode: _code,
          nutrients: {},
        ),
      );
      final conflict = await store.readBarcode(raw, [_code]);
      expect(conflict.capture?.status, CaptureStatus.multipleMatches);
      expect(conflict.repeatingFoodId, isNull);
      expect(await store.mealsOn(_previous), isEmpty);
    },
  );

  test(
    'fixture photo estimates save once and are rejected by the personal profile',
    () async {
      final personal = await _memory();
      addTearDown(personal.close);
      final fixture = await _memory(mode: StoreMode.fixtures);
      addTearDown(fixture.close);
      final request = MealDraft(
        id: fixture.newId(),
        day: _day,
        slot: MealSlot.dinner,
        capture: const CaptureInfo(CaptureMode.mealPhoto),
      );
      await expectLater(
        personal.fixtureCapture(request),
        throwsA(isA<RuleViolation>()),
      );
      final demo = await fixture.fixtureCapture(request);
      expect(demo.fields['source'], FoodSource.estimate.name);
      expect(demo.capture?.fixture, isTrue);
      const estimate = FoodInput(
        name: 'Demo lentil bowl',
        source: FoodSource.estimate,
        sourceNote: 'Development fixture',
        basis: FoodBasis.per100g,
        nutrients: {Nutrient.energy: 140, Nutrient.protein: 8},
      );
      const portion = Portion(180, PortionUnit.grams);
      await expectLater(
        personal.saveDraft(demo),
        throwsA(isA<RuleViolation>()),
      );
      await expectLater(
        personal.recordMeal(demo, estimate, portion),
        throwsA(isA<RuleViolation>()),
      );
      final receipts = await Future.wait([
        fixture.recordMeal(demo, estimate, portion),
        fixture.recordMeal(demo, estimate, portion),
      ]);
      expect(receipts.toSet(), hasLength(1));
      expect(
        (await fixture.mealsOn(_day)).single.food.source,
        FoodSource.estimate,
      );
      expect(
        (await fixture.mealsOn(_day)).single.snapshot[Nutrient.energy],
        252,
      );
      expect(await personal.mealsOn(_day), isEmpty);
    },
  );

  test(
    'recipe logged portions use cooked yield, preserve coverage and pin historical versions',
    () async {
      final store = await _memory();
      addTearDown(store.close);
      final id = await store.saveLibraryFood(_libraryDraft(store), _label);
      final tofu = (await store.savedFood(id))!;
      final riceId = await store.saveLibraryFood(
        _libraryDraft(store),
        const FoodInput(
          name: 'Cooked rice',
          source: FoodSource.packageLabel,
          basis: FoodBasis.per100g,
          nutrients: {Nutrient.energy: 100},
        ),
      );
      final rice = (await store.savedFood(riceId))!;
      final ingredients = [
        for (final food in [tofu, rice])
          RecipeIngredient(
            food: food.food,
            foodVersionId: food.versionId,
            portion: const Portion(200, PortionUnit.grams),
            category: GroceryCategory.pantry,
          ),
      ];
      final recipeId = await store.saveRecipe(
        store.newId(),
        RecipeInput(
          name: 'Tofu rice bowl',
          ingredients: ingredients,
          yieldGrams: 400,
          servings: 2,
        ),
      );
      var recipe = await store.recipe(recipeId);
      final version = recipe.versionId;
      expect(recipe.input.coverage.known[Nutrient.protein], 1);
      expect(recipe.savedFood.food.nutrients[Nutrient.protein], isNull);
      final draft = recipe.draft(store.newId(), _previous, MealSlot.lunch);
      await store.recordMeal(
        draft,
        recipe.savedFood.food,
        const Portion(1, PortionUnit.serving),
      );
      final stale = recipe.draft(store.newId(), _day, MealSlot.dinner);
      await store.saveRecipe(
        store.newId(),
        RecipeInput(
          name: recipe.input.name,
          ingredients: ingredients,
          yieldGrams: 480,
          servings: 3,
        ),
        recipeId: recipeId,
        expectedVersion: version,
      );
      recipe = await store.recipe(recipeId);
      expect(recipe.version, 2);
      expect(recipe.savedFood.lastPortion?.label, '1 serving');
      await expectLater(
        store.recordMeal(
          stale,
          recipe.savedFood.food,
          const Portion(1, PortionUnit.serving),
        ),
        throwsA(isA<RuleViolation>()),
      );
      await store.recordMeal(
        recipe.draft(store.newId(), _day, MealSlot.dinner),
        recipe.savedFood.food,
        const Portion(1, PortionUnit.serving),
      );
      expect(
        (await store.mealsOn(_previous)).single.snapshot[Nutrient.energy],
        240,
      );
      expect((await store.mealsOn(_previous)).single.recipeVersionId, version);
      expect((await store.mealsOn(_day)).single.snapshot[Nutrient.energy], 160);
      expect(
        (await store.mealsOn(_day)).single.snapshot[Nutrient.protein],
        isNull,
      );
    },
  );

  test(
    'incomplete recipes can be saved and favorited while logging needs a confirmed yield',
    () async {
      final store = await _memory();
      addTearDown(store.close);
      final id = await store.saveRecipe(
        store.newId(),
        RecipeInput(
          name: 'Lentil bowl',
          ingredients: [
            RecipeIngredient.manual(
              'Lentils',
              const Portion(100, PortionUnit.grams),
              GroceryCategory.pantry,
            ),
          ],
        ),
      );
      final saved = await store.recipe(id);
      expect(saved.input.ready, isFalse);
      await store.setFavorite(store.newId(), saved.savedFood.id, true);
      expect((await store.savedFoods()).single.favorite, isTrue);
      await expectLater(
        store.recordMeal(
          saved.draft(store.newId(), _day, MealSlot.lunch),
          saved.savedFood.food,
          const Portion(1, PortionUnit.serving),
        ),
        throwsA(isA<RuleViolation>()),
      );
    },
  );

  test(
    'unknown quantities stay unknown and a purchase covers only its linked requirement',
    () async {
      final store = await _memory();
      addTearDown(store.close);
      MealSuggestion withUnknown(String name) => MealSuggestion(
        id: name,
        name: name,
        instructions: 'Serve with the ingredient.',
        ingredients: const [
          IngredientNeed(
            'Parsley',
            PortionUnit.grams,
            null,
            GroceryCategory.produce,
          ),
        ],
      );
      await store.applyMealPlan(store.newId(), _day, 0, {
        MealSlot.lunch: withUnknown('First bowl'),
      });
      var list = await store.groceryList(_day);
      expect(list.open.single.need.amount, isNull);
      await store.markGrocery(
        store.newId(),
        _day,
        list.open.single,
        GroceryState.have,
      );
      list = await store.groceryList(_day);
      expect(list.open, isEmpty);
      expect(list.checked.single.need.amount, isNull);
      await store.applyMealPlan(store.newId(), _day, 1, {
        MealSlot.lunch: withUnknown('Second bowl'),
      });
      list = await store.groceryList(_day);
      expect(list.open.single.need.amount, isNull);
      expect(list.checked.single.state, GroceryState.have);
    },
  );

  test(
    'plan swaps recompute linked amounts while checked and manual items survive Undo',
    () async {
      final store = await _memory();
      addTearDown(store.close);
      final initial = {
        MealSlot.lunch: _suggestion('Lunch salad', 30),
        MealSlot.dinner: _suggestion('Dinner greens', 40),
      };
      final apply = store.newId();
      await store.applyMealPlan(apply, _day, 0, initial);
      expect(await store.applyMealPlan(apply, _day, 0, initial), '1');
      var list = await store.groceryList(_day);
      final spinach = list.open.single;
      expect(spinach.need.amount, 70);
      expect(spinach.meals, {MealSlot.lunch, MealSlot.dinner});
      await store.markGrocery(
        store.newId(),
        _day,
        spinach,
        GroceryState.needed,
      );
      list = await store.groceryList(_day);
      final buying = store.newId();
      await store.markGrocery(
        buying,
        _day,
        list.open.single,
        GroceryState.bought,
      );
      await store.addGrocery(
        store.newId(),
        _day,
        const IngredientNeed(
          'Apples',
          PortionUnit.pieces,
          2,
          GroceryCategory.produce,
        ),
      );
      await store.applyMealPlan(store.newId(), _day, 1, {
        MealSlot.lunch: _suggestion('Large spinach salad', 100),
      });
      list = await store.groceryList(_day);
      expect(list.checked.single.state, GroceryState.bought);
      expect(list.checked.single.need.amount, 70);
      expect(list.open.singleWhere((row) => !row.manual).need.amount, 70);
      expect(list.open.singleWhere((row) => row.manual).need.label, 'Apples');
      expect(
        (await store.mealPlan(_day)).meals[MealSlot.dinner]?.name,
        'Dinner greens',
      );
      final undo = store.newId();
      await store.undoGrocery(undo, _day, buying);
      await store.undoGrocery(undo, _day, buying);
      list = await store.groceryList(_day);
      expect(list.checked, isEmpty);
      expect(list.open.singleWhere((row) => !row.manual).need.amount, 140);
      expect(list.open.singleWhere((row) => row.manual).need.amount, 2);
      expect(await store.mealsOn(_day), isEmpty);
    },
  );
}
