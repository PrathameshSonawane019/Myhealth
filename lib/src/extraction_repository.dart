part of 'store.dart';

extension ExtractionRepository on LocalStore {
  void _requireFoodBasis(MealDraft draft) {
    if (draft.fields['needsBasis'] == 'true') {
      throw const RuleViolation('Confirm the nutrition basis before saving.');
    }
  }

  Future<ExtractionAttempt?> foodExtraction(String draftId) async {
    final row = await _row(
      'SELECT * FROM food_ai_attempts WHERE profile_id = ? AND draft_id = ?',
      [_profileId, draftId],
    );
    if (row == null) return null;
    final raw = row.readNullable<String>('response');
    return ExtractionAttempt(
      id: row.read('attempt_id'),
      status: ExtractionStatus.values.byName(row.read('status')),
      error: row.readNullable('error'),
      text: row.readNullable('user_text'),
      extraction: raw == null ? null : FoodExtraction.fromJson(jsonDecode(raw)),
    );
  }

  Future<void> beginFoodExtraction(
    MealDraft value,
    String attempt, {
    String? text,
  }) => _write(() async {
    if (await _wasSubmitted(value.id)) {
      throw const RuleViolation('This meal has already been saved.');
    }
    final current = await draft(value.id) ?? value;
    final key = text == null ? value.capture?.image : null;
    if (text == null && (key == null || current.capture?.image != key)) {
      throw const RuleViolation('Open the current capture to select a photo.');
    }
    if (text != null && (text.trim().isEmpty || text.length > 1200)) {
      throw const RuleViolation('Describe the food in up to 1,200 characters.');
    }
    await _saveDraftRow(current);
    await _sql(
      '''
      INSERT INTO food_ai_attempts (draft_id, profile_id, attempt_id, image_key, user_text, status, updated_at)
      VALUES (?, ?, ?, ?, ?, 'pending', ?) ON CONFLICT(draft_id) DO UPDATE SET
        attempt_id = excluded.attempt_id, image_key = excluded.image_key, user_text = excluded.user_text,
        status = 'pending', response = NULL, error = NULL, updated_at = excluded.updated_at
    ''',
      [value.id, _profileId, attempt, key, text, _now],
    );
  });

  Future<void> failFoodExtraction(
    String draftId,
    String attempt,
    String code,
  ) => _write(
    () => _sql(
      '''
    UPDATE food_ai_attempts SET status = 'failed', error = ?, updated_at = ?
    WHERE draft_id = ? AND profile_id = ? AND attempt_id = ? AND status = 'pending'
  ''',
      [code, _now, draftId, _profileId, attempt],
    ),
  );

  Future<void> finishFoodExtraction(
    String draftId,
    String attempt,
    FoodExtraction output,
  ) => _write(() async {
    final row = await _row(
      '''
      SELECT image_key FROM food_ai_attempts WHERE draft_id = ? AND profile_id = ?
      AND attempt_id = ? AND status = 'pending'
    ''',
      [draftId, _profileId, attempt],
    );
    if (row == null) return;
    final current = await draft(draftId);
    if (current == null) return;
    final key = row.readNullable<String>('image_key');
    if (key != null && current.capture?.image != key) {
      await _sql(
        "UPDATE food_ai_attempts SET status = 'failed', error = 'photo', updated_at = ? WHERE draft_id = ?",
        [_now, draftId],
      );
      return;
    }
    await _sql(
      '''
      UPDATE food_ai_attempts SET status = 'review', response = ?, updated_at = ? WHERE draft_id = ?
    ''',
      [output.toStorage(), _now, draftId],
    );
  });

  Future<MealDraft> acceptFoodExtraction(
    String draftId,
    String attempt,
  ) => _write(() async {
    final current = await draft(draftId);
    final row = await _row(
      '''
      SELECT * FROM food_ai_attempts WHERE draft_id = ? AND profile_id = ? AND attempt_id = ? AND status = 'review'
    ''',
      [draftId, _profileId, attempt],
    );
    if (current == null || row == null) {
      throw const RuleViolation(
        'Open the latest food draft to review its values.',
      );
    }
    final image = row.readNullable<String>('image_key');
    if (image != null && current.capture?.image != image) {
      throw const RuleViolation('The photo changed. Analyze the current crop.');
    }
    final raw = row.read<String>('response');
    final extraction = FoodExtraction.fromJson(
      jsonDecode(raw),
      mode: image == null ? null : current.capture?.mode,
    );
    final capture = mode == StoreMode.fixtures
        ? (current.capture ?? const CaptureInfo(CaptureMode.label)).copyWith(
            fixture: true,
          )
        : current.capture;
    final updated = current.update(
      capture: capture,
      fields: extraction.reviewFields(current.fields),
    );
    await _saveDraftRow(updated);
    await _sql(
      'UPDATE food_ai_attempts SET accepted_response = ?, updated_at = ? WHERE draft_id = ?',
      [raw, _now, draftId],
    );
    return updated;
  });

  Future<String?> acceptedExtraction(String draftId) async {
    final row = await _row(
      'SELECT accepted_response FROM food_ai_attempts WHERE profile_id = ? AND draft_id = ?',
      [_profileId, draftId],
    );
    return row?.readNullable<String>('accepted_response');
  }
}
