part of 'database.dart';

const _schemaV3 = [
  '''
  CREATE TABLE coach_preferences (
    profile_id TEXT PRIMARY KEY REFERENCES profiles(id),
    composer TEXT NOT NULL DEFAULT '',
    dictation_locale TEXT NOT NULL DEFAULT 'en-GB'
  ) STRICT
  ''',
  '''
  CREATE TABLE coach_turns (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    day TEXT NOT NULL,
    intent TEXT NOT NULL,
    user_text TEXT NOT NULL,
    status TEXT NOT NULL,
    attempt_id TEXT NOT NULL,
    evidence TEXT NOT NULL CHECK (json_valid(evidence)),
    reply TEXT CHECK (json_valid(reply)),
    error TEXT,
    feedback TEXT,
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL
  ) STRICT
  ''',
  'CREATE INDEX coach_turns_by_day ON coach_turns(profile_id, intent, day, created_at)',
  '''
  CREATE TABLE coach_proposals (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    turn_id TEXT NOT NULL UNIQUE REFERENCES coach_turns(id),
    day TEXT NOT NULL,
    proposal TEXT NOT NULL CHECK (json_valid(proposal)),
    context_stamp TEXT NOT NULL CHECK (json_valid(context_stamp)),
    status TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL,
    applied_ref TEXT
  ) STRICT
  ''',
  '''
  CREATE TABLE food_ai_attempts (
    draft_id TEXT PRIMARY KEY REFERENCES capture_drafts(id) ON DELETE CASCADE,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    attempt_id TEXT NOT NULL,
    image_key TEXT,
    user_text TEXT,
    status TEXT NOT NULL,
    response TEXT CHECK (json_valid(response)),
    error TEXT,
    accepted_response TEXT CHECK (json_valid(accepted_response)),
    updated_at INTEGER NOT NULL
  ) STRICT
  ''',
  'ALTER TABLE food_versions ADD COLUMN extraction_meta TEXT CHECK (json_valid(extraction_meta))',
  'ALTER TABLE meal_entries ADD COLUMN extraction_meta TEXT CHECK (json_valid(extraction_meta))',
];
