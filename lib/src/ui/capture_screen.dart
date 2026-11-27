part of 'app.dart';

Future<void> _recoverFoodGallery(LocalStore store, FoodDevice device) async {
  final pending = await store.pendingGallery();
  if (pending == null) return;
  try {
    final photo = await device.recoverGallery();
    if (photo != null) {
      final attached = await store.attachPhoto(
        pending.draft,
        photo,
        pending.role,
        fromGallery: true,
      );
      if (pending.role == PhotoRole.primary) {
        await _readCapturedPhoto(store, device, attached);
      }
    }
  } catch (_) {
    final draft = await store.draft(pending.draft.id);
    if (draft != null && draft.capture?.image == null) {
      await store.saveDraft(
        draft.update(
          capture: draft.capture!.copyWith(status: CaptureStatus.unavailable),
        ),
        announce: true,
      );
    }
  } finally {
    await store.endGallery(pending.draft.id);
  }
}

Future<MealDraft> _readCapturedPhoto(
  LocalStore store,
  FoodDevice device,
  MealDraft draft,
) async {
  final capture = draft.capture!;
  if (capture.mode == CaptureMode.barcode) {
    final file = store.mediaFile(capture.image);
    var codes = <String>[];
    if (file != null) {
      try {
        codes = await device.barcodes(file);
      } catch (_) {
        // A failed read leaves the photograph and the selected diary slot available.
      }
    }
    return store.readBarcode(draft, codes);
  }
  final updated = draft.update(
    capture: capture.copyWith(status: CaptureStatus.needsReview),
  );
  await store.saveDraft(updated, announce: true);
  return updated;
}

class _CaptureScreen extends StatefulWidget {
  const _CaptureScreen({
    required this.day,
    required this.slot,
    this.draft,
    this.libraryOnly = false,
  });
  final String day;
  final MealSlot slot;
  final MealDraft? draft;
  final bool libraryOnly;

  @override
  State<_CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<_CaptureScreen> {
  late Future<MealDraft> _opened = _open();
  Future<MealDraft> _open() async {
    final store = _AppScope.read(context);
    return widget.draft ??
        await store.newCapture(
          widget.day,
          widget.slot,
          libraryOnly: widget.libraryOnly,
        );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: _opened,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return _Page(
          children: [
            const _Heading('Capture food', back: true),
            const _Note(
              'The capture draft could not be opened.',
              attention: true,
            ),
            OutlinedButton(
              onPressed: () => setState(() => _opened = _open()),
              child: const Text('Try again'),
            ),
          ],
        );
      }
      return snapshot.hasData
          ? _CaptureSession(draft: snapshot.requireData)
          : const Center(child: CircularProgressIndicator());
    },
  );
}

class _CaptureSession extends StatefulWidget {
  const _CaptureSession({required this.draft});
  final MealDraft draft;
  @override
  State<_CaptureSession> createState() => _CaptureSessionState();
}

class _CaptureSessionState extends State<_CaptureSession>
    with WidgetsBindingObserver {
  late MealDraft _draft = widget.draft;
  late bool _showCamera =
      _draft.capture!.image == null && !_draft.capture!.fixture;
  late final LocalStore _store = _AppScope.read(context);
  late final FoodDevice _device = _AppScope.device(context);
  FoodCamera? _feed;
  Future<void> _cameraWork = Future.value();
  bool _visible = false, _paused = false, _wantCamera = false;
  bool _busy = false, _picking = false, _flash = false;
  int _cameraRequest = 0;
  PhotoRole _role = PhotoRole.primary;
  CaptureStatus? _cameraError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    final tab = _Tabs.watchIndex(context);
    _visible = current && tab == 1;
    _syncCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _paused = state != AppLifecycleState.resumed;
    _syncCamera();
  }

  void _syncCamera({bool retry = false}) {
    final desired = _visible && !_paused && !_picking && _showCamera;
    if (_wantCamera == desired && !retry) return;
    _wantCamera = desired;
    final request = ++_cameraRequest;
    _cameraWork = _cameraWork.then((_) async {
      if (request != _cameraRequest) return;
      final old = _feed;
      if (mounted) {
        setState(() {
          _feed = null;
          _flash = false;
          if (desired) _cameraError = null;
        });
      }
      await _disposeFeed(old);
      if (!mounted || !desired || request != _cameraRequest) return;
      try {
        final feed = await _device.openCamera();
        if (!mounted || request != _cameraRequest) {
          await _disposeFeed(feed);
          return;
        }
        setState(() => _feed = feed);
      } catch (error) {
        if (!mounted || request != _cameraRequest) return;
        final reason = error is FoodCameraException && error.permissionDenied
            ? CaptureStatus.permissionDenied
            : CaptureStatus.unavailable;
        setState(() => _cameraError = reason);
        if (_draft.capture!.image == null && _draft.capture!.status != reason) {
          final retained = _draft.update(
            capture: _draft.capture!.copyWith(status: reason),
          );
          setState(() => _draft = retained);
          try {
            await _store.saveDraft(retained, announce: true);
          } catch (_) {
            if (mounted) {
              _notice(context, 'The capture draft could not be saved.');
            }
          }
        }
      }
    });
  }

  Future<void> _disposeFeed(FoodCamera? feed) async {
    try {
      await feed?.dispose();
    } catch (_) {
      // Android may already have closed the camera while the app was in the background.
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cameraRequest++;
    final feed = _feed;
    _feed = null;
    unawaited(_disposeFeed(feed));
    super.dispose();
  }

  Future<void> _mode(CaptureMode mode) async {
    if (_busy || mode == _draft.capture!.mode) return;
    final next = _draft.update(
      capture: _draft.capture!.copyWith(
        mode: mode,
        status: CaptureStatus.framing,
      ),
    );
    setState(() => _busy = true);
    final saved = await _attempt(context, () async {
      await _store.saveCaptureMode(next, mode);
      return next;
    });
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (saved != null) {
        _draft = saved;
        _role = PhotoRole.primary;
        _showCamera = true;
      }
    });
    _syncCamera();
  }

  Future<void> _capture({required bool gallery}) async {
    if (_busy || (!gallery && _feed == null)) return;
    final role = _role;
    final original = _draft;
    final feed = _feed;
    setState(() {
      _busy = true;
      _picking = gallery;
    });
    if (gallery) _syncCamera();
    MealDraft? updated;
    try {
      if (gallery) {
        await _cameraWork;
        await _store.beginGallery(original, role);
      }
      final source = gallery
          ? await _device.gallery()
          : await feed!.takePhoto();
      if (source != null) {
        updated = await _store.attachPhoto(
          original,
          source,
          role,
          fromGallery: gallery,
        );
        if (role == PhotoRole.primary) {
          updated = await _readCapturedPhoto(_store, _device, updated);
        }
      }
    } on RuleViolation catch (error) {
      if (mounted) _notice(context, error.message);
    } catch (_) {
      if (mounted) {
        _notice(
          context,
          'The photo could not be opened. Try again or enter the details manually.',
        );
      }
    } finally {
      if (gallery) await _store.endGallery(original.id);
      if (mounted) {
        setState(() {
          _busy = false;
          _picking = false;
          if (updated != null) {
            _draft = updated;
            _showCamera = false;
          }
        });
        _syncCamera();
      }
    }
  }

  void _retake(PhotoRole role) {
    setState(() {
      _role = role;
      _showCamera = true;
    });
    _syncCamera(retry: _feed == null);
  }

  Future<void> _retryBarcodes() async {
    setState(() => _busy = true);
    final read = await _attempt(
      context,
      () => _readCapturedPhoto(_store, _device, _draft),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (read != null) _draft = read;
    });
  }

  Future<void> _demo() async {
    setState(() => _busy = true);
    final result = await _attempt(context, () => _store.fixtureCapture(_draft));
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result != null) {
        _draft = result;
        _showCamera = false;
      }
    });
    _syncCamera();
    if (result != null) await _review(result);
  }

  MealDraft _reviewDraft({bool manual = false}) {
    final capture = _draft.capture!;
    final source = switch (capture.mode) {
      CaptureMode.label when capture.image != null => FoodSource.packageLabel,
      CaptureMode.mealPhoto when capture.image != null => FoodSource.estimate,
      _ => FoodSource.manual,
    };
    return _draft.update(
      fields: {
        'source': source.name,
        ..._draft.fields,
        if (manual) 'stage': 'edit',
      },
    );
  }

  Future<void> _review(MealDraft draft) async {
    setState(() => _busy = true);
    final ready = await _attempt(context, () async {
      await _store.saveDraft(draft, announce: true);
      return true;
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ready != true) return;
    final id = await _openFoodEditor(context, draft, inFood: true);
    if (!mounted) return;
    if (id != null) {
      Navigator.pop(context, id);
    } else {
      final retained = await _store.draft(draft.id);
      if (!mounted) return;
      if (retained == null) {
        Navigator.pop(context);
      } else {
        setState(() => _draft = retained);
      }
    }
  }

  Future<void> _analyze({required bool description}) async {
    final result = await _push<MealDraft>(
      context,
      _FoodExtractionScreen(draft: _draft, description: description),
      '/food/analysis',
    );
    if (mounted && result != null) {
      setState(() => _draft = result);
      await _review(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final capture = _draft.capture!;
    final image = _store.mediaFile(
      _role == PhotoRole.primary ? capture.image : capture.ingredientsImage,
    );
    final denied = _cameraError == CaptureStatus.permissionDenied;
    final noCamera = _cameraError != null && _showCamera;
    final mode = capture.mode;
    return _Page(
      children: [
        _Heading(
          'Capture food',
          kicker: _draft.libraryOnly
              ? 'Saved foods'
              : 'Food · ${_draft.slot.label} · ${_date(_draft.day, format: 'd MMM')}',
          back: true,
        ),
        Wrap(
          spacing: 6,
          runSpacing: 5,
          children: [
            for (final option in CaptureMode.values)
              _Choice(
                value: option,
                label: option.title,
                selected: mode == option,
                onTap: _busy ? null : _mode,
              ),
          ],
        ),
        ClipRRect(
          borderRadius: BorderRadius.circular(17),
          child: AspectRatio(
            aspectRatio: 1.52,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: _forest),
                if (_showCamera && _feed != null) _feed!.preview(),
                if (!_showCamera && image != null)
                  Image.file(
                    image,
                    fit: BoxFit.contain,
                    cacheWidth: 850,
                    errorBuilder: (_, _, _) => const Center(
                      child: Icon(Icons.broken_image_outlined, color: _white),
                    ),
                  ),
                if (_showCamera && !noCamera)
                  Positioned.fill(
                    left: 27,
                    right: 27,
                    top: 30,
                    bottom: 48,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        border: Border.all(color: _leaf),
                        borderRadius: BorderRadius.circular(13),
                      ),
                    ),
                  ),
                if (_showCamera)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: IconButton.filledTonal(
                      tooltip: _flash ? 'Flash on' : 'Flash off',
                      icon: Icon(_flash ? Icons.flash_on : Icons.flash_off),
                      onPressed: _feed == null || _busy
                          ? null
                          : () async {
                              final feed = _feed!;
                              final enabled = !_flash;
                              final set = await _attempt(context, () async {
                                await feed.flash(enabled);
                                return enabled;
                              });
                              if (set != null && mounted && _feed == feed) {
                                setState(() => _flash = set);
                              }
                            },
                    ),
                  ),
                if (noCamera || (!_showCamera && image == null))
                  Center(
                    child: Icon(
                      noCamera
                          ? Icons.no_photography_outlined
                          : Icons.receipt_long,
                      size: 44,
                      color: _leaf,
                    ),
                  ),
                if (_showCamera || image == null)
                  Positioned(
                    bottom: 8,
                    left: 15,
                    right: 15,
                    child: Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: _forest,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 5,
                          ),
                          child: Text(
                            noCamera
                                ? (denied
                                      ? 'Camera access is off'
                                      : 'Camera unavailable')
                                : capture.fixture
                                ? 'Development sample'
                                : _role == PhotoRole.ingredients
                                ? 'Fit the ingredient list inside the frame'
                                : mode.guide,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: _white,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (noCamera)
          _Note(
            denied
                ? 'Enable camera access in Android settings, or continue with Gallery or Manual entry.'
                : 'Open a photo from Gallery or enter the label manually.',
            attention: true,
          ),
        if (denied && _showCamera)
          TextButton(
            onPressed: _busy ? null : () => _attempt(context, _device.settings),
            child: const Text('Camera settings'),
          ),
        _ButtonRow([
          OutlinedButton(
            onPressed: _busy ? null : () => _capture(gallery: true),
            child: const Text('Gallery'),
          ),
          if (_showCamera)
            FilledButton(
              onPressed: _busy || _feed == null
                  ? null
                  : () => _capture(gallery: false),
              child: const Text('Take photo'),
            )
          else
            OutlinedButton(
              onPressed: _busy ? null : () => _retake(_role),
              child: const Text('Retake'),
            ),
        ]),
        if (!_showCamera &&
            capture.image != null &&
            capture.mode == CaptureMode.label)
          _Tile(
            title: capture.ingredientsImage == null
                ? 'Add ingredient-list photo'
                : 'Refresh ingredient-list photo',
            icon: Icons.receipt_long_outlined,
            onTap: _busy ? null : () => _retake(PhotoRole.ingredients),
          ),
        if (!_showCamera &&
            capture.mode == CaptureMode.barcode &&
            !capture.fixture)
          ..._barcodeActions(capture),
        if (!_showCamera &&
            capture.image != null &&
            capture.mode != CaptureMode.barcode)
          _Tile(
            title: 'Analyze photo',
            subtitle: 'Choose a crop and review the reading',
            icon: Icons.crop_free,
            onTap: _busy ? null : () => _analyze(description: false),
          ),
        if (!_showCamera || capture.status == CaptureStatus.matched)
          FilledButton(
            onPressed: _busy ? null : () => _review(_reviewDraft()),
            child: Text(
              capture.status == CaptureStatus.matched
                  ? 'Review saved match'
                  : 'Review food',
            ),
          ),
        _ButtonRow([
          OutlinedButton(
            onPressed: _busy ? null : () => _analyze(description: true),
            child: const Text(
              'Describe or dictate food',
              textAlign: TextAlign.center,
            ),
          ),
          OutlinedButton(
            onPressed: _busy ? null : () => _review(_reviewDraft(manual: true)),
            child: const Text('Manual entry'),
          ),
        ]),
        if (!_draft.libraryOnly)
          _Tile(
            title: 'Recent meals',
            subtitle: 'Reuse a saved portion',
            icon: Icons.restaurant_outlined,
            onTap: _busy
                ? null
                : () => _push(
                    context,
                    _RecentMeals(day: _draft.day, slot: _draft.slot),
                    '/food/recent',
                  ),
          ),
        if (_store.mode == StoreMode.fixtures && !capture.fixture)
          TextButton(
            onPressed: _busy ? null : _demo,
            child: const Text('Use demo result'),
          ),
        if (capture.image != null ||
            capture.ingredientsImage != null ||
            _draft.fields.isNotEmpty)
          TextButton(
            onPressed: _busy
                ? null
                : () => _discardFoodDraft(context, _draft.id),
            child: const Text('Discard draft'),
          ),
      ],
    );
  }

  List<Widget> _barcodeActions(CaptureInfo capture) => [
    if (capture.status == CaptureStatus.matched)
      _Note('Saved match · ${_draft.fields['name']}'),
    if ([
      CaptureStatus.unreadable,
      CaptureStatus.captured,
    ].contains(capture.status)) ...[
      const _Note(
        'Barcode needs another read. Try a clearer photo or enter the label.',
      ),
      TextButton(
        onPressed: _busy ? null : _retryBarcodes,
        child: const Text('Read barcode again'),
      ),
    ],
    if (capture.status == CaptureStatus.unknownBarcode ||
        capture.status == CaptureStatus.multipleMatches) ...[
      _Note(
        capture.status == CaptureStatus.multipleMatches
            ? 'More than one possible match. Capture the label to confirm the product.'
            : 'No saved food matches this barcode. Capture the label or enter the details manually.',
      ),
      OutlinedButton(
        onPressed: _busy ? null : () => _mode(CaptureMode.label),
        child: const Text('Capture label'),
      ),
    ],
  ];
}

Future<bool> _discardFoodDraft(BuildContext context, String id) async {
  final allow = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Discard this draft?'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Keep draft'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Discard draft'),
        ),
      ],
    ),
  );
  if (allow != true || !context.mounted) return false;
  final store = _AppScope.read(context);
  final deleted = await _attempt(context, () async {
    await store.discardDraft(id);
    return true;
  });
  if (deleted == true && context.mounted) Navigator.pop(context);
  return deleted == true;
}
