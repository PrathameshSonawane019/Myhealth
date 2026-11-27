import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

part 'shopping_schema.dart';
part 'coach_schema.dart';
part 'training_schema.dart';

class TransformationDatabase extends GeneratedDatabase {
  TransformationDatabase(super.executor) : schemaVersion = 5;

  @visibleForTesting
  TransformationDatabase.phaseOne(super.executor) : schemaVersion = 1;
  @visibleForTesting
  TransformationDatabase.phaseTwo(super.executor) : schemaVersion = 2;
  @visibleForTesting
  TransformationDatabase.phaseThree(super.executor) : schemaVersion = 3;
  @visibleForTesting
  TransformationDatabase.phaseFour(super.executor) : schemaVersion = 4;

  @override
  final int schemaVersion;

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (_) async {
      await transaction(() async {
        for (final statement in _schemaV1) {
          await customStatement(statement);
        }
        if (schemaVersion >= 2) await _run(_schemaV2);
        if (schemaVersion >= 3) await _run(_schemaV3);
        if (schemaVersion >= 4) await _run(_schemaV4);
        if (schemaVersion >= 5) await customStatement(_stepTotals);
      });
    },
    onUpgrade: (_, from, to) async {
      if (from < 1 || to > 5 || from >= to) {
        throw StateError('Unsupported diary schema upgrade from $from to $to.');
      }
      await transaction(() async {
        if (from < 2 && to >= 2) await _run(_schemaV2);
        if (from < 3 && to >= 3) await _run(_schemaV3);
        if (from < 4 && to >= 4) await _run(_schemaV4);
        if (from < 5 && to >= 5) await customStatement(_stepTotals);
      });
    },
    beforeOpen: (_) async {
      await customStatement('PRAGMA foreign_keys = ON');
      await customStatement('PRAGMA busy_timeout = 5000');
    },
  );

  Future<void> _run(List<String> statements) async {
    for (final statement in statements) {
      await customStatement(statement);
    }
  }
}

const _stepTotals = '''
  CREATE TABLE step_totals (
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    local_date TEXT NOT NULL,
    count INTEGER CHECK (count >= 0),
    checked_at INTEGER NOT NULL,
    PRIMARY KEY (profile_id, local_date)
  ) STRICT
''';

const _schemaV1 = [
  '''
  CREATE TABLE profiles (
    id TEXT PRIMARY KEY,
    singleton INTEGER NOT NULL UNIQUE CHECK (singleton = 1),
    mode TEXT NOT NULL,
    display_name TEXT NOT NULL,
    locale TEXT NOT NULL DEFAULT 'en-GB',
    time_zone TEXT NOT NULL DEFAULT 'Europe/Berlin',
    units TEXT NOT NULL DEFAULT 'metric',
    onboarding_step INTEGER NOT NULL DEFAULT 0 CHECK (onboarding_step BETWEEN 0 AND 4),
    deferred INTEGER NOT NULL DEFAULT 0 CHECK (deferred IN (0,1)),
    usual_drink_ml INTEGER CHECK (usual_drink_ml > 0),
    restrictions TEXT NOT NULL DEFAULT '',
    updated_at INTEGER NOT NULL
  ) STRICT
  ''',
  '''
  CREATE TABLE goals (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    primary_pct REAL NOT NULL,
    stretch_pct REAL,
    checkpoint TEXT NOT NULL,
    day_zone TEXT NOT NULL DEFAULT 'Europe/Berlin',
    approved_at INTEGER,
    supersedes_id TEXT REFERENCES goals(id)
  ) STRICT
  ''',
  '''
  CREATE TABLE targets (
    profile_id TEXT PRIMARY KEY REFERENCES profiles(id),
    energy INTEGER,
    protein INTEGER,
    water INTEGER,
    activity INTEGER,
    bedtime INTEGER,
    approved_at INTEGER NOT NULL
  ) STRICT
  ''',
  '''
  CREATE TABLE routine_preferences (
    profile_id TEXT PRIMARY KEY REFERENCES profiles(id),
    gym TEXT NOT NULL,
    weekdays INTEGER NOT NULL DEFAULT 0,
    start_minute INTEGER CHECK (start_minute BETWEEN 0 AND 1439),
    minutes INTEGER CHECK (minutes BETWEEN 1 AND 1440),
    focus TEXT NOT NULL DEFAULT 'general',
    experience TEXT NOT NULL DEFAULT '',
    equipment TEXT NOT NULL DEFAULT '',
    diet TEXT NOT NULL DEFAULT '',
    cooking TEXT NOT NULL DEFAULT '',
    shopping TEXT NOT NULL DEFAULT '',
    morning_end INTEGER NOT NULL DEFAULT 720 CHECK (morning_end BETWEEN 0 AND 1439),
    confirmed INTEGER NOT NULL DEFAULT 0 CHECK (confirmed IN (0,1))
  ) STRICT
  ''',
  '''
  CREATE TABLE starting_symptoms (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    answer TEXT NOT NULL,
    answered_at INTEGER NOT NULL
  ) STRICT
  ''',
  '''
  CREATE TABLE measurements (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    metric TEXT NOT NULL,
    value REAL NOT NULL CHECK (value > 0),
    unit TEXT NOT NULL,
    measured_on TEXT NOT NULL,
    day_zone TEXT NOT NULL DEFAULT 'Europe/Berlin',
    measured_at INTEGER,
    source TEXT NOT NULL
  ) STRICT
  ''',
  'CREATE INDEX measurements_by_date ON measurements(profile_id, measured_on DESC)',
  '''
  CREATE TABLE day_plans (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    local_date TEXT NOT NULL,
    revision INTEGER NOT NULL CHECK (revision >= 1),
    active INTEGER NOT NULL CHECK (active IN (0,1)),
    created_at INTEGER NOT NULL,
    source TEXT NOT NULL,
    rationale TEXT NOT NULL,
    rule_version INTEGER NOT NULL DEFAULT 1,
    replaces_id TEXT REFERENCES day_plans(id),
    UNIQUE (profile_id, local_date, revision)
  ) STRICT
  ''',
  'CREATE UNIQUE INDEX one_active_plan ON day_plans(profile_id, local_date) WHERE active = 1',
  '''
  CREATE TABLE day_actions (
    id TEXT PRIMARY KEY,
    plan_id TEXT NOT NULL UNIQUE REFERENCES day_plans(id),
    gym TEXT NOT NULL,
    focus TEXT NOT NULL,
    start_minute INTEGER,
    minutes INTEGER,
    status TEXT NOT NULL
  ) STRICT
  ''',
  '''
  CREATE TABLE action_events (
    id TEXT PRIMARY KEY,
    action_id TEXT NOT NULL REFERENCES day_actions(id),
    prior_status TEXT NOT NULL,
    status TEXT NOT NULL,
    recorded_at INTEGER NOT NULL
  ) STRICT
  ''',
  '''
  CREATE TABLE checkin_answers (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    local_date TEXT NOT NULL,
    field TEXT NOT NULL,
    answer TEXT NOT NULL,
    answered_at INTEGER NOT NULL,
    source TEXT NOT NULL DEFAULT 'manual'
  ) STRICT
  ''',
  'CREATE INDEX checkin_by_day ON checkin_answers(profile_id, local_date, field)',
  '''
  CREATE TABLE day_events (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    local_date TEXT NOT NULL,
    event_type TEXT NOT NULL,
    occurred_at INTEGER NOT NULL
  ) STRICT
  ''',
  'CREATE INDEX events_by_day ON day_events(profile_id, local_date, event_type)',
  '''
  CREATE TABLE symptom_issues (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    area TEXT NOT NULL,
    side TEXT NOT NULL,
    trigger TEXT NOT NULL,
    onset_date TEXT,
    day_zone TEXT NOT NULL DEFAULT 'Europe/Berlin',
    severity INTEGER CHECK (severity BETWEEN 1 AND 10),
    original_impact TEXT,
    impact TEXT,
    note TEXT NOT NULL,
    origin TEXT NOT NULL,
    previous_issue_id TEXT REFERENCES symptom_issues(id),
    latest TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    created_day TEXT NOT NULL,
    resolved_at INTEGER
  ) STRICT
  ''',
  'CREATE INDEX symptoms_active ON symptom_issues(profile_id, resolved_at, created_at DESC)',
  'CREATE INDEX symptoms_by_day ON symptom_issues(profile_id, created_day)',
  '''
  CREATE TABLE symptom_events (
    id TEXT PRIMARY KEY,
    issue_id TEXT NOT NULL REFERENCES symptom_issues(id),
    kind TEXT NOT NULL,
    detail TEXT,
    occurred_at INTEGER NOT NULL
  ) STRICT
  ''',
  'CREATE INDEX symptom_history ON symptom_events(issue_id, occurred_at)',
  '''
  CREATE TABLE foods (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    created_at INTEGER NOT NULL
  ) STRICT
  ''',
  '''
  CREATE TABLE food_versions (
    id TEXT PRIMARY KEY,
    food_id TEXT NOT NULL REFERENCES foods(id),
    name TEXT NOT NULL,
    source TEXT NOT NULL,
    source_note TEXT NOT NULL,
    basis TEXT NOT NULL,
    reference_size REAL,
    reference_unit TEXT,
    captured_at INTEGER NOT NULL
  ) STRICT
  ''',
  '''
  CREATE TABLE food_nutrients (
    food_version_id TEXT NOT NULL REFERENCES food_versions(id),
    nutrient TEXT NOT NULL,
    value REAL NOT NULL CHECK (value >= 0),
    unit TEXT NOT NULL,
    PRIMARY KEY (food_version_id, nutrient)
  ) STRICT
  ''',
  '''
  CREATE TABLE meal_entries (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    food_version_id TEXT NOT NULL REFERENCES food_versions(id),
    local_date TEXT NOT NULL,
    day_zone TEXT NOT NULL DEFAULT 'Europe/Berlin',
    occurred_at INTEGER,
    meal_slot TEXT NOT NULL,
    portion REAL NOT NULL CHECK (portion > 0),
    portion_unit TEXT NOT NULL,
    nutrient_snapshot TEXT NOT NULL CHECK (json_valid(nutrient_snapshot)),
    removed INTEGER NOT NULL DEFAULT 0 CHECK (removed IN (0,1)),
    last_operation TEXT NOT NULL,
    confirmation_operation TEXT NOT NULL,
    confirmed_at INTEGER NOT NULL
  ) STRICT
  ''',
  'CREATE INDEX meals_by_day ON meal_entries(profile_id, local_date, removed, meal_slot)',
  'CREATE INDEX meals_by_confirmation ON meal_entries(profile_id, removed, confirmed_at DESC)',
  '''
  CREATE TABLE meal_changes (
    operation_id TEXT PRIMARY KEY,
    meal_id TEXT NOT NULL REFERENCES meal_entries(id),
    prior_state TEXT NOT NULL CHECK (json_valid(prior_state)),
    changed_at INTEGER NOT NULL
  ) STRICT
  ''',
  '''
  CREATE TABLE capture_drafts (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    local_date TEXT NOT NULL,
    meal_slot TEXT NOT NULL,
    editing_id TEXT REFERENCES meal_entries(id),
    repeating_food_id TEXT REFERENCES foods(id),
    base_version_id TEXT REFERENCES food_versions(id),
    original_operation TEXT,
    editable_fields TEXT NOT NULL CHECK (json_valid(editable_fields)),
    updated_at INTEGER NOT NULL
  ) STRICT
  ''',
  'CREATE INDEX drafts_by_day ON capture_drafts(profile_id, local_date, updated_at DESC)',
  '''
  CREATE TABLE hydration_entries (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    amount_ml INTEGER NOT NULL CHECK (amount_ml > 0),
    local_date TEXT NOT NULL,
    day_zone TEXT NOT NULL DEFAULT 'Europe/Berlin',
    occurred_at INTEGER NOT NULL,
    source TEXT NOT NULL DEFAULT 'manual',
    removed INTEGER NOT NULL DEFAULT 0 CHECK (removed IN (0,1)),
    last_operation TEXT NOT NULL
  ) STRICT
  ''',
  'CREATE INDEX water_by_day ON hydration_entries(profile_id, local_date, removed, occurred_at)',
  '''
  CREATE TABLE hydration_changes (
    operation_id TEXT PRIMARY KEY,
    drink_id TEXT NOT NULL REFERENCES hydration_entries(id),
    prior_state TEXT NOT NULL CHECK (json_valid(prior_state)),
    changed_at INTEGER NOT NULL
  ) STRICT
  ''',
  '''
  CREATE TABLE applied_operations (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    kind TEXT NOT NULL,
    local_date TEXT,
    outcome TEXT NOT NULL,
    occurred_at INTEGER NOT NULL
  ) STRICT
  ''',
];
