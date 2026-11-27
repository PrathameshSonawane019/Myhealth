import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show QueryExecutor, QueryRow, Variable;
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import 'ai_contracts.dart';
import 'audio.dart';
import 'capture.dart';
import 'coach_models.dart';
import 'database.dart';
import 'domain.dart';
import 'food.dart';
import 'meal_catalog.dart';
import 'progress.dart';
import 'recipes.dart';
import 'shopping.dart';
import 'steps.dart';
import 'training.dart';

part 'audio_repository.dart';
part 'capture_repository.dart';
part 'coach_repository.dart';
part 'day_repository.dart';
part 'diary_repository.dart';
part 'extraction_repository.dart';
part 'personal_setup.dart';
part 'profile_repository.dart';
part 'progress_repository.dart';
part 'recipe_repository.dart';
part 'shopping_repository.dart';
part 'step_repository.dart';
part 'symptom_repository.dart';
part 'training_repository.dart';

class LocalStore extends ChangeNotifier {
  LocalStore._(this._db, this.mode, this.clock, this._mediaDirectory);

  final TransformationDatabase _db;
  final StoreMode mode;
  final BerlinClock clock;
  final Directory? _mediaDirectory;
  late final String _profileId;
  int _revision = 0;
  int get revision => _revision;
  String newId() => const Uuid().v4();

  static File fileFor(Directory directory, StoreMode mode) =>
      File.fromUri(directory.uri.resolve('${mode.name}.sqlite3'));

  static Future<LocalStore> open(
    Directory directory,
    StoreMode mode, {
    BerlinClock? clock,
  }) async {
    await directory.create(recursive: true);
    return connect(
      NativeDatabase.createInBackground(fileFor(directory, mode)),
      mode,
      clock: clock,
      mediaDirectory: Directory.fromUri(
        directory.uri.resolve('${mode.name}-photos/'),
      ),
    );
  }

  static Future<LocalStore> connect(
    QueryExecutor executor,
    StoreMode mode, {
    BerlinClock? clock,
    bool seedFixtureDiary = true,
    Directory? mediaDirectory,
  }) async {
    final store = LocalStore._(
      TransformationDatabase(executor),
      mode,
      clock ?? BerlinClock(),
      mediaDirectory,
    );
    try {
      await store._initialize(seedFixtureDiary);
      return store;
    } catch (_) {
      await store.close();
      rethrow;
    }
  }

  Future<void> close() async {
    await _db.close();
    dispose();
  }

  Future<List<QueryRow>> _rows(String sql, [List<Object> values = const []]) =>
      _db
          .customSelect(
            sql,
            variables: values.map(Variable<Object>.new).toList(),
          )
          .get();

  Future<QueryRow?> _row(String sql, [List<Object> values = const []]) => _db
      .customSelect(sql, variables: values.map(Variable<Object>.new).toList())
      .getSingleOrNull();

  Future<void> _sql(String sql, [List<Object?> values = const []]) =>
      _db.customStatement(sql, values);

  int get _now => clock.now.millisecondsSinceEpoch;

  void _changed() {
    _revision++;
    notifyListeners();
  }

  Future<T> _write<T>(Future<T> Function() action) async {
    final result = await _db.transaction(action);
    _changed();
    return result;
  }

  Future<String> _operation(
    String id,
    String kind,
    String? day,
    Future<String> Function() action,
  ) => _write(() async {
    final prior = await _row(
      'SELECT kind, outcome FROM applied_operations WHERE id = ? AND profile_id = ?',
      [id, _profileId],
    );
    if (prior != null) {
      if (prior.read<String>('kind') != kind) {
        throw const RuleViolation('This action has already been used.');
      }
      return prior.read<String>('outcome');
    }
    if (day != null) BerlinClock.parseDay(day);
    final result = await action();
    await _sql(
      'INSERT INTO applied_operations (id, profile_id, kind, local_date, outcome, occurred_at) VALUES (?, ?, ?, ?, ?, ?)',
      [id, _profileId, kind, day, result, _now],
    );
    return result;
  });

  Future<void> _initialize(bool seedFixtureDiary) => _db.transaction(() async {
    final profile = await _row(
      'SELECT id, mode FROM profiles WHERE singleton = 1',
    );
    if (profile != null) {
      if (profile.read<String>('mode') != mode.name) {
        throw const RuleViolation('This diary belongs to a different profile.');
      }
      _profileId = profile.read<String>('id');
      return;
    }
    _profileId = newId();
    final personal = mode == StoreMode.personal;
    final starting = personal ? _PersonalSetup.load(clock.today) : null;
    final goal =
        starting?.goal ?? const Goal(primary: 22, checkpoint: '2027-06-01');
    await _sql(
      'INSERT INTO profiles (id, singleton, mode, display_name, onboarding_step, updated_at) VALUES (?, 1, ?, ?, ?, ?)',
      [
        _profileId,
        mode.name,
        starting?.name ?? 'Fixture profile',
        personal ? 0 : 4,
        _now,
      ],
    );
    await _sql(
      'INSERT INTO goals (id, profile_id, primary_pct, stretch_pct, checkpoint) VALUES (?, ?, ?, ?, ?)',
      [newId(), _profileId, goal.primary, goal.stretch, goal.checkpoint],
    );
    await _sql(
      'INSERT INTO routine_preferences (profile_id, gym, diet, weekdays, start_minute, minutes, focus, confirmed) VALUES (?, ?, ?, ?, ?, ?, ?, ?)',
      [
        _profileId,
        starting?.gym ?? 'Demo gym',
        starting?.diet ?? 'Vegetarian plus eggs',
        personal ? 0 : 127,
        personal ? null : 320,
        personal ? null : 35,
        personal ? 'general' : 'lower',
        personal ? 0 : 1,
      ],
    );
    if (starting?.baselineDay case final day?) {
      await _insertMeasurements(
        day,
        starting!.measurements,
        'Historical baseline',
      );
    } else if (!personal && seedFixtureDiary) {
      await _seedFixtureDiary();
    }
  });

  Future<void> _seedFixtureDiary() async {
    final day = BerlinClock.shiftDay(clock.today, -1);
    await _insertMeasurements(day, {
      Metric.weight: 75,
      Metric.waist: 81,
    }, 'Fixture');
    final draft = MealDraft(id: newId(), day: day, slot: MealSlot.breakfast);
    await recordMeal(
      draft,
      const FoodInput(
        name: 'Demo yoghurt bowl',
        source: FoodSource.packageLabel,
        basis: FoodBasis.per100g,
        nutrients: {Nutrient.energy: 150, Nutrient.protein: 9},
      ),
      const Portion(240, PortionUnit.grams),
    );
  }
}

DateTime _fromEpoch(int millis) =>
    DateTime.fromMillisecondsSinceEpoch(millis, isUtc: true);

T? _enumOrNull<T extends Enum>(List<T> values, String? name) =>
    name == null ? null : values.byName(name);
