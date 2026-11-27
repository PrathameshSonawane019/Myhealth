part of 'database.dart';

const _schemaV2 = [
  'ALTER TABLE foods ADD COLUMN active_version_id TEXT REFERENCES food_versions(id)',
  'ALTER TABLE foods ADD COLUMN favorite INTEGER NOT NULL DEFAULT 0 CHECK (favorite IN (0,1))',
  'ALTER TABLE foods ADD COLUMN listed INTEGER NOT NULL DEFAULT 1 CHECK (listed IN (0,1))',
  '''
  UPDATE foods SET active_version_id = (
    SELECT id FROM food_versions WHERE food_id = foods.id ORDER BY rowid DESC LIMIT 1
  )
  ''',
  'ALTER TABLE food_versions ADD COLUMN barcode TEXT',
  'ALTER TABLE food_versions ADD COLUMN barcode_key TEXT',
  'CREATE INDEX versions_by_barcode ON food_versions(barcode_key) WHERE barcode_key IS NOT NULL',
  'ALTER TABLE food_versions ADD COLUMN capture_meta TEXT CHECK (json_valid(capture_meta))',
  '''
  CREATE TABLE recipes (
    id TEXT PRIMARY KEY,
    food_id TEXT NOT NULL UNIQUE REFERENCES foods(id),
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    active_version_id TEXT REFERENCES recipe_versions(id),
    created_at INTEGER NOT NULL
  ) STRICT
  ''',
  '''
  CREATE TABLE recipe_versions (
    id TEXT PRIMARY KEY,
    recipe_id TEXT NOT NULL REFERENCES recipes(id),
    food_version_id TEXT NOT NULL UNIQUE REFERENCES food_versions(id),
    revision INTEGER NOT NULL CHECK (revision > 0),
    yield_g REAL CHECK (yield_g > 0),
    servings REAL CHECK (servings > 0),
    prep_min INTEGER CHECK (prep_min > 0),
    instructions TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    UNIQUE(recipe_id, revision)
  ) STRICT
  ''',
  '''
  CREATE TABLE recipe_ingredients (
    recipe_version_id TEXT NOT NULL REFERENCES recipe_versions(id),
    position INTEGER NOT NULL,
    food_version_id TEXT NOT NULL REFERENCES food_versions(id),
    amount REAL NOT NULL CHECK (amount > 0),
    unit TEXT NOT NULL,
    category TEXT NOT NULL,
    PRIMARY KEY (recipe_version_id, position)
  ) STRICT
  ''',
  'ALTER TABLE meal_entries ADD COLUMN recipe_version_id TEXT REFERENCES recipe_versions(id)',
  'ALTER TABLE meal_entries ADD COLUMN capture_meta TEXT CHECK (json_valid(capture_meta))',
  'ALTER TABLE meal_entries ADD COLUMN nutrient_coverage TEXT CHECK (json_valid(nutrient_coverage))',
  'ALTER TABLE capture_drafts ADD COLUMN recipe_version_id TEXT REFERENCES recipe_versions(id)',
  'ALTER TABLE capture_drafts ADD COLUMN capture_meta TEXT CHECK (json_valid(capture_meta))',
  'ALTER TABLE capture_drafts ADD COLUMN library_only INTEGER NOT NULL DEFAULT 0 CHECK (library_only IN (0,1))',
  '''
  CREATE TABLE capture_preferences (
    profile_id TEXT PRIMARY KEY REFERENCES profiles(id),
    last_mode TEXT NOT NULL DEFAULT 'label',
    pending_gallery_id TEXT REFERENCES capture_drafts(id) ON DELETE SET NULL,
    pending_gallery_role TEXT
  ) STRICT
  ''',
  '''
  CREATE TABLE meal_plan_days (
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    local_date TEXT NOT NULL,
    day_zone TEXT NOT NULL DEFAULT 'Europe/Berlin',
    revision INTEGER NOT NULL CHECK (revision > 0),
    updated_at INTEGER NOT NULL,
    last_operation TEXT NOT NULL,
    PRIMARY KEY (profile_id, local_date)
  ) STRICT
  ''',
  '''
  CREATE TABLE planned_meals (
    profile_id TEXT NOT NULL,
    local_date TEXT NOT NULL,
    meal_slot TEXT NOT NULL,
    suggestion TEXT NOT NULL CHECK (json_valid(suggestion)),
    PRIMARY KEY (profile_id, local_date, meal_slot),
    FOREIGN KEY (profile_id, local_date) REFERENCES meal_plan_days(profile_id, local_date)
  ) STRICT
  ''',
  '''
  CREATE TABLE grocery_item_links (
    profile_id TEXT NOT NULL,
    local_date TEXT NOT NULL,
    meal_slot TEXT NOT NULL,
    position INTEGER NOT NULL,
    item_key TEXT NOT NULL,
    label TEXT NOT NULL,
    amount REAL CHECK (amount > 0),
    unit TEXT NOT NULL,
    category TEXT NOT NULL,
    PRIMARY KEY (profile_id, local_date, meal_slot, position),
    FOREIGN KEY (profile_id, local_date, meal_slot)
      REFERENCES planned_meals(profile_id, local_date, meal_slot) ON DELETE CASCADE
  ) STRICT
  ''',
  'CREATE INDEX grocery_requirements_by_item ON grocery_item_links(profile_id, local_date, item_key, unit)',
  '''
  CREATE TABLE grocery_items (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    local_date TEXT NOT NULL,
    item_key TEXT NOT NULL,
    label TEXT NOT NULL,
    amount REAL CHECK (amount > 0),
    unit TEXT NOT NULL,
    category TEXT NOT NULL,
    origin TEXT NOT NULL,
    state TEXT NOT NULL,
    requirement_key TEXT,
    removed INTEGER NOT NULL DEFAULT 0 CHECK (removed IN (0,1)),
    last_operation TEXT NOT NULL,
    updated_at INTEGER NOT NULL
  ) STRICT
  ''',
  'CREATE INDEX groceries_by_day ON grocery_items(profile_id, local_date, removed, state)',
  '''
  CREATE TABLE grocery_overrides (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    local_date TEXT NOT NULL,
    item_key TEXT NOT NULL,
    unit TEXT NOT NULL,
    choice TEXT NOT NULL,
    override_amount REAL CHECK (override_amount > 0),
    original_amount REAL CHECK (original_amount > 0),
    last_operation TEXT NOT NULL,
    UNIQUE (profile_id, local_date, item_key, unit)
  ) STRICT
  ''',
  '''
  CREATE TABLE grocery_changes (
    operation_id TEXT PRIMARY KEY,
    record_id TEXT NOT NULL,
    target TEXT NOT NULL,
    prior TEXT CHECK (json_valid(prior)),
    changed_at INTEGER NOT NULL
  ) STRICT
  ''',
  '''
  CREATE TABLE pantry_observations (
    id TEXT PRIMARY KEY,
    profile_id TEXT NOT NULL REFERENCES profiles(id),
    item_id TEXT NOT NULL REFERENCES grocery_items(id),
    item_key TEXT NOT NULL,
    unit TEXT NOT NULL,
    amount REAL CHECK (amount > 0),
    state TEXT NOT NULL,
    observed_at INTEGER NOT NULL,
    operation_id TEXT NOT NULL
  ) STRICT
  ''',
  'CREATE INDEX pantry_by_item ON pantry_observations(profile_id, item_key, unit, observed_at DESC)',
];
