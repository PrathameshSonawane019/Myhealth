part of 'store.dart';

extension CaptureRepository on LocalStore {
  Future<CaptureMode> captureMode() async {
    final row = await _row(
      'SELECT last_mode FROM capture_preferences WHERE profile_id = ?',
      [_profileId],
    );
    return row == null
        ? CaptureMode.label
        : CaptureMode.values.byName(row.read('last_mode'));
  }

  Future<MealDraft> newCapture(
    String day,
    MealSlot slot, {
    bool libraryOnly = false,
  }) async {
    final mode = await captureMode();
    return MealDraft(
      id: newId(),
      day: day,
      slot: slot,
      capture: CaptureInfo(mode),
      libraryOnly: libraryOnly,
    );
  }

  Future<void> saveCaptureMode(MealDraft draft, CaptureMode mode) =>
      _write(() async {
        await _saveDraftRow(draft);
        await _sql(
          '''
      INSERT INTO capture_preferences (profile_id, last_mode) VALUES (?, ?)
      ON CONFLICT (profile_id) DO UPDATE SET last_mode = excluded.last_mode
    ''',
          [_profileId, mode.name],
        );
      });

  Future<void> beginGallery(MealDraft draft, PhotoRole role) =>
      _write(() async {
        await _saveDraftRow(draft);
        await _sql(
          '''
      INSERT INTO capture_preferences (profile_id, last_mode, pending_gallery_id, pending_gallery_role)
      VALUES (?, ?, ?, ?) ON CONFLICT (profile_id) DO UPDATE SET
        pending_gallery_id = excluded.pending_gallery_id, pending_gallery_role = excluded.pending_gallery_role
    ''',
          [_profileId, draft.capture!.mode.name, draft.id, role.name],
        );
      });

  Future<({MealDraft draft, PhotoRole role})?> pendingGallery() async {
    final row = await _row(
      '''
      SELECT d.*, p.pending_gallery_role FROM capture_preferences p
      JOIN capture_drafts d ON d.id = p.pending_gallery_id
      WHERE p.profile_id = ?
    ''',
      [_profileId],
    );
    return row == null
        ? null
        : (
            draft: _readDraft(row),
            role: PhotoRole.values.byName(row.read('pending_gallery_role')),
          );
  }

  Future<void> endGallery(String draftId) =>
      _db.transaction(() => _clearGallery(draftId));

  Future<void> _clearGallery(String draftId) => _sql(
    '''
    UPDATE capture_preferences SET pending_gallery_id = NULL, pending_gallery_role = NULL
    WHERE profile_id = ? AND pending_gallery_id = ?
  ''',
    [_profileId, draftId],
  );

  void _validateCapture(CaptureInfo? capture) {
    if (capture?.fixture == true && mode != StoreMode.fixtures) {
      throw const RuleViolation(
        'Sample scan results belong in the development profile.',
      );
    }
    for (final key in capture?.files ?? const <String>[]) {
      if (!_safeMediaKey.hasMatch(key)) {
        throw const RuleViolation('This capture file is unavailable.');
      }
    }
  }

  File? mediaFile(String? key) {
    final dir = _mediaDirectory;
    if (dir == null || key == null || !_safeMediaKey.hasMatch(key)) return null;
    return File.fromUri(dir.uri.resolve(key));
  }

  Future<String> _copyPrivatePhoto(File source) async {
    final dir = _mediaDirectory;
    if (dir == null) throw const RuleViolation('Photo storage is unavailable.');
    final size = await source.length();
    if (size <= 0 || size > 32 * 1024 * 1024) {
      throw const RuleViolation('Choose an image smaller than 32 MB.');
    }
    final suffix = source.uri.pathSegments.last.split('.').last.toLowerCase();
    final extension =
        {
          'jpg',
          'jpeg',
          'png',
          'webp',
          'heic',
          'heif',
          'gif',
          'bmp',
        }.contains(suffix)
        ? suffix
        : 'img';
    final key = '${newId()}.$extension';
    await dir.create(recursive: true);
    final target = mediaFile(key)!;
    try {
      await source.copy(target.path);
    } catch (_) {
      await _removeUnusedPhoto(key);
      rethrow;
    }
    return key;
  }

  Future<MealDraft> attachPhoto(
    MealDraft draft,
    File source,
    PhotoRole role, {
    bool fromGallery = false,
  }) async {
    final capture = draft.capture!;
    final key = await _copyPrivatePhoto(source);
    final old = role == PhotoRole.primary
        ? capture.image
        : capture.ingredientsImage;
    final updated = draft.update(
      capture: role == PhotoRole.primary
          ? capture.copyWith(image: key, status: CaptureStatus.captured)
          : capture.copyWith(ingredientsImage: key),
    );
    try {
      await _write(() async {
        if (await _wasSubmitted(draft.id)) {
          throw const RuleViolation('This draft has already been saved.');
        }
        await _saveDraftRow(updated);
        if (fromGallery) await _clearGallery(draft.id);
      });
    } catch (_) {
      await _removeUnusedPhoto(key);
      rethrow;
    }
    await _removeUnusedPhoto(old);
    return updated;
  }

  Future<MealDraft> readBarcode(MealDraft draft, List<String> codes) async {
    final unique = <String, String>{};
    for (final raw in codes) {
      final key = normalizedBarcode(raw);
      if (key != null) unique[key] = raw.trim();
    }
    if (unique.length != 1) {
      final status = unique.isEmpty
          ? CaptureStatus.unreadable
          : CaptureStatus.multipleMatches;
      final result = draft.update(
        capture: draft.capture!.copyWith(status: status),
        clearFoodLink: draft.repeatingFoodId != null,
        fields: draft.repeatingFoodId == null ? draft.fields : const {},
      );
      await saveDraft(result, announce: true);
      return result;
    }
    final code = unique.values.single;
    final matches = await barcodeMatches(code);
    final capture = draft.capture!.copyWith(
      barcode: code,
      status: switch (matches.length) {
        0 => CaptureStatus.unknownBarcode,
        1 => CaptureStatus.matched,
        _ => CaptureStatus.multipleMatches,
      },
    );
    if (matches.length == 1) {
      final match = matches.single;
      final selected = match.draft(
        draft.id,
        draft.day,
        draft.slot,
        libraryOnly: draft.libraryOnly,
      );
      final updated = selected.update(capture: capture);
      await saveDraft(updated, announce: true);
      return updated;
    }
    final updated = draft.update(
      capture: capture,
      clearFoodLink: draft.repeatingFoodId != null,
      fields: {
        if (draft.repeatingFoodId == null) ...draft.fields,
        'barcode': code,
      },
    );
    await saveDraft(updated, announce: true);
    return updated;
  }

  Future<MealDraft> fixtureCapture(MealDraft draft) async {
    if (mode != StoreMode.fixtures) {
      throw const RuleViolation(
        'Sample scan results belong in the development profile.',
      );
    }
    final photo = draft.capture!.mode == CaptureMode.mealPhoto;
    final fixture = FoodInput(
      name: photo ? 'Demo lentil bowl' : 'Demo chickpea packet',
      source: photo ? FoodSource.estimate : FoodSource.packageLabel,
      sourceNote: 'Development fixture',
      basis: FoodBasis.per100g,
      nutrients: {
        Nutrient.energy: photo ? 140 : 122,
        Nutrient.protein: 8,
        Nutrient.fibre: 5,
      },
      barcode: draft.capture!.mode == CaptureMode.barcode
          ? '4006381333931'
          : null,
    );
    final updated = draft.update(
      capture: draft.capture!.copyWith(
        fixture: true,
        status: CaptureStatus.needsReview,
      ),
      fields: {
        ...fixture.editorFields(portion: const Portion(180, PortionUnit.grams)),
        'stage': 'review',
      },
    );
    await saveDraft(updated, announce: true);
    return updated;
  }

  Future<void> _removeUnusedPhoto(String? key) async {
    final file = mediaFile(key);
    if (file == null) return;
    try {
      final ref = await _row(
        r'''
        WITH attachments(info) AS (
          SELECT capture_meta FROM capture_drafts WHERE profile_id = ?
          UNION ALL SELECT capture_meta FROM meal_entries WHERE profile_id = ?
          UNION ALL SELECT v.capture_meta FROM food_versions v JOIN foods f ON f.id = v.food_id
            WHERE f.profile_id = ?
        )
        SELECT 1 FROM attachments WHERE json_extract(info, '$.image') = ?
          OR json_extract(info, '$.ingredientsImage') = ?
        UNION ALL SELECT 1 FROM progress_photos WHERE profile_id = ? AND media_key = ? LIMIT 1
      ''',
        [_profileId, _profileId, _profileId, key!, key, _profileId, key],
      );
      if (ref == null && await file.exists()) await file.delete();
    } on FileSystemException {
      // The diary transaction remains authoritative if Android cannot remove the file.
    }
  }
}

final _safeMediaKey = RegExp(r'^[0-9a-f-]{36}\.[a-z]{3,4}$');
