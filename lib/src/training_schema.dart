part of 'database.dart';

const _schemaV4 = [
  '''
  CREATE TABLE workout_sessions (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    action_id TEXT NOT NULL UNIQUE REFERENCES day_actions(id),
    local_date TEXT NOT NULL,
    day_zone TEXT NOT NULL DEFAULT 'Europe/Berlin',
    gym TEXT NOT NULL,
    focus TEXT NOT NULL,
    template_key TEXT NOT NULL,
    status TEXT NOT NULL CHECK (status IN ('running','paused','done','partial')),
    revision INTEGER NOT NULL DEFAULT 1 CHECK (revision > 0),
    started_at INTEGER NOT NULL,
    ended_at INTEGER,
    elapsed_ms INTEGER NOT NULL DEFAULT 0 CHECK (elapsed_ms >= 0),
    running_since INTEGER,
    rest_deadline INTEGER,
    rest_remaining_ms INTEGER NOT NULL DEFAULT 0 CHECK (rest_remaining_ms >= 0)
  ) STRICT
  ''',
  "CREATE UNIQUE INDEX one_live_workout ON workout_sessions(profile_id) WHERE status IN ('running','paused')",
  'CREATE INDEX workouts_by_date ON workout_sessions(profile_id, local_date, started_at)',
  '''
  CREATE TABLE workout_exercises (
    id TEXT PRIMARY KEY,
    session_id TEXT NOT NULL REFERENCES workout_sessions(id),
    position INTEGER NOT NULL,
    exercise_key TEXT NOT NULL,
    original_key TEXT NOT NULL,
    target_sets INTEGER NOT NULL CHECK (target_sets > 0),
    target_reps INTEGER NOT NULL CHECK (target_reps > 0),
    rest_seconds INTEGER NOT NULL CHECK (rest_seconds >= 0),
    skipped INTEGER NOT NULL DEFAULT 0 CHECK (skipped IN (0,1)),
    UNIQUE (session_id, position)
  ) STRICT
  ''',
  '''
  CREATE TABLE workout_sets (
    id TEXT PRIMARY KEY,
    session_id TEXT NOT NULL REFERENCES workout_sessions(id),
    exercise_id TEXT NOT NULL REFERENCES workout_exercises(id),
    exercise_key TEXT NOT NULL,
    set_number INTEGER NOT NULL CHECK (set_number > 0),
    load_kg REAL CHECK (load_kg >= 0),
    reps INTEGER NOT NULL CHECK (reps > 0),
    recorded_at INTEGER NOT NULL,
    reversed INTEGER NOT NULL DEFAULT 0 CHECK (reversed IN (0,1))
  ) STRICT
  ''',
  'CREATE UNIQUE INDEX one_confirmed_set ON workout_sets(exercise_id, set_number) WHERE reversed = 0',
  'CREATE INDEX sets_by_session ON workout_sets(session_id, recorded_at)',
  'CREATE INDEX sets_by_exercise ON workout_sets(exercise_key, recorded_at DESC)',
  '''
  CREATE TABLE walk_sessions (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    local_date TEXT NOT NULL,
    day_zone TEXT NOT NULL DEFAULT 'Europe/Berlin',
    status TEXT NOT NULL CHECK (status IN ('running','paused','done','partial')),
    target_minutes INTEGER NOT NULL CHECK (target_minutes BETWEEN 1 AND 240),
    revision INTEGER NOT NULL DEFAULT 1 CHECK (revision > 0),
    started_at INTEGER NOT NULL,
    ended_at INTEGER,
    elapsed_ms INTEGER NOT NULL DEFAULT 0 CHECK (elapsed_ms >= 0),
    running_since INTEGER,
    effort TEXT
  ) STRICT
  ''',
  "CREATE UNIQUE INDEX one_live_walk ON walk_sessions(profile_id) WHERE status IN ('running','paused')",
  'CREATE INDEX walks_by_date ON walk_sessions(profile_id, local_date, started_at)',
  'ALTER TABLE symptom_issues ADD COLUMN workout_id TEXT REFERENCES workout_sessions(id)',
  'ALTER TABLE symptom_issues ADD COLUMN exercise_key TEXT',
  'ALTER TABLE measurements ADD COLUMN correction_of TEXT REFERENCES measurements(id)',
  'CREATE UNIQUE INDEX one_measurement_correction ON measurements(correction_of) WHERE correction_of IS NOT NULL',
  'ALTER TABLE measurements ADD COLUMN removed INTEGER NOT NULL DEFAULT 0 CHECK (removed IN (0,1))',
  '''
  CREATE TABLE progress_photos (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    local_date TEXT NOT NULL,
    media_key TEXT NOT NULL UNIQUE,
    added_at INTEGER NOT NULL
  ) STRICT
  ''',
  'CREATE INDEX progress_photos_by_date ON progress_photos(profile_id, local_date DESC)',
  '''
  CREATE TABLE audio_tracks (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    title TEXT NOT NULL,
    uri TEXT NOT NULL,
    position INTEGER NOT NULL,
    UNIQUE (profile_id, uri)
  ) STRICT
  ''',
  'CREATE INDEX audio_order ON audio_tracks(profile_id, position)',
  '''
  CREATE TABLE audio_preferences (
    profile_id TEXT PRIMARY KEY REFERENCES profiles(id),
    playlist_url TEXT NOT NULL
  ) STRICT
  ''',
];
