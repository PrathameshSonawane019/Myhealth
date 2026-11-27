part of 'app.dart';

class _FoodExtractionScreen extends StatefulWidget {
  const _FoodExtractionScreen({required this.draft, required this.description});
  final MealDraft draft;
  final bool description;
  @override
  State<_FoodExtractionScreen> createState() => _FoodExtractionScreenState();
}

class _FoodExtractionScreenState extends State<_FoodExtractionScreen> {
  final _text = TextEditingController();
  static const _initialArea = Rect.fromLTRB(.08, .08, .92, .92);
  Rect _area = _initialArea;
  bool _ready = false, _working = false;
  bool get _description => widget.description;

  @override
  void initState() {
    super.initState();
    _text.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    if (_description) unawaited(_restore());
  }

  Future<void> _restore() async {
    final saved = await _attempt(
      context,
      () => _AppScope.read(context).foodExtraction(widget.draft.id),
    );
    if (mounted && _text.text.isEmpty && saved?.text != null) {
      _setText(saved!.text!);
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _setText(String value) {
    final text = value.length <= 1200 ? value : value.substring(0, 1200);
    _text.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  Future<void> _analyze(File? photo) async {
    if (_working) return;
    final service = _AppScope.ai(context);
    final text = _text.text.trim();
    final area = _area;
    final draft = widget.draft;
    FocusScope.of(context).unfocus();
    setState(() => _working = true);
    try {
      final crop = _description || photo == null
          ? null
          : await _attempt(context, () => prepareFoodPhoto(photo, area));
      if (!mounted) return;
      if (!_description) {
        if (crop == null) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Send this crop?'),
            content: SingleChildScrollView(
              child: Image.memory(
                crop,
                fit: BoxFit.contain,
                semanticLabel: 'Photo area selected for analysis',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Adjust crop'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Send this crop'),
              ),
            ],
          ),
        );
        if (!mounted || confirmed != true) return;
      }
      await _attempt(context, () async {
        final prefs = await service.store.coachComposer();
        await service.extract(
          draft,
          text: _description ? text : null,
          crop: crop == null ? null : () async => crop,
          locale: prefs.locale,
        );
      });
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _review(ExtractionAttempt attempt) async {
    final store = _AppScope.read(context);
    setState(() => _working = true);
    final draft = await _attempt(
      context,
      () => store.acceptFoodExtraction(widget.draft.id, attempt.id),
    );
    if (!mounted) return;
    if (draft != null) {
      Navigator.pop(context, draft);
    } else {
      setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = _AppScope.read(context);
    final photo = store.mediaFile(widget.draft.capture?.image);
    final fixture = store.mode == StoreMode.fixtures;
    return _Data(
      query: ('food analysis', widget.draft.id),
      load: (store) async =>
          (attempt: await store.foodExtraction(widget.draft.id)),
      builder: (context, data) {
        final saved = data.attempt;
        final attempt = saved != null && (saved.text != null) == _description
            ? saved
            : null;
        final result = attempt?.extraction;
        return _Page(
          children: [
            _Heading(
              _description ? 'Describe your food' : 'Analyze food photo',
              kicker: 'Food · ${widget.draft.slot.label}',
              back: true,
            ),
            if (_description)
              TextField(
                controller: _text,
                enabled: !_working,
                maxLength: 1200,
                minLines: 2,
                maxLines: 5,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: 'Food description',
                  hintText: 'Include visible amounts and units',
                  suffixIcon: _DictateButton(
                    enabled: !_working,
                    onText: (text) => _setText(
                      [
                        _text.text.trim(),
                        text,
                      ].where((part) => part.isNotEmpty).join(' '),
                    ),
                  ),
                ),
              )
            else if (photo != null) ...[
              const _Note(
                'Drag a box around the label or meal. Only the area inside the box is sent.',
              ),
              _FoodCrop(
                file: photo,
                area: _area,
                enabled: !_working,
                onChanged: (area) => setState(() => _area = area),
              ),
              if (_area != _initialArea)
                TextButton(
                  onPressed: _working
                      ? null
                      : () => setState(() => _area = _initialArea),
                  child: const Text('Reset crop'),
                ),
            ] else
              const _Note(
                'The capture is unavailable. Return to Capture food to select another photo.',
                attention: true,
              ),
            _Note(
              fixture
                  ? 'Uses a local development reply.'
                  : 'Analysis sends your ${_description ? 'description' : 'selected crop'} to your private gateway and OpenAI.',
            ),
            if (_working) const LinearProgressIndicator(),
            if (!_working && attempt?.status == ExtractionStatus.pending)
              const _Note(
                'Analysis was interrupted. You can try again.',
                attention: true,
              ),
            if (attempt?.error case final code?)
              _Note(AiFailure(code).message, attention: true),
            FilledButton(
              onPressed:
                  _working ||
                      (_description ? _text.text.trim().isEmpty : photo == null)
                  ? null
                  : () => _analyze(photo),
              child: Text(
                attempt?.status == ExtractionStatus.failed
                    ? 'Retry analysis'
                    : _description
                    ? 'Analyze description'
                    : 'Preview crop',
              ),
            ),
            if (attempt?.error == 'not_enrolled' ||
                attempt?.error == 'unauthorized')
              TextButton(
                onPressed: () =>
                    _push(context, const _GatewayScreen(), '/settings/coach'),
                child: const Text('Coach settings'),
              ),
            if (result != null) ...[
              const _Section('Analysis result'),
              _FoodReading(result),
              _Note(
                _description && attempt!.text != _text.text.trim()
                    ? 'Analyze the edited description to refresh these results.'
                    : 'Check the source, values and portion before saving.',
              ),
              OutlinedButton(
                onPressed:
                    _working ||
                        (_description && attempt!.text != _text.text.trim())
                    ? null
                    : () => _review(attempt!),
                child: const Text('Use in food review'),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _FoodReadingScreen extends StatelessWidget {
  const _FoodReadingScreen(this.reading);
  final String reading;

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      const _Heading('Source reading', back: true),
      _FoodReading(FoodExtraction.fromJson(jsonDecode(reading))),
    ],
  );
}

class _FoodReading extends StatelessWidget {
  const _FoodReading(this.result);
  final FoodExtraction result;

  @override
  Widget build(BuildContext context) {
    final source = switch (result.source) {
      AiFoodSource.label => 'Package label',
      AiFoodSource.manual => 'Description',
      AiFoodSource.estimate => 'Estimate',
    };
    return _ShoppingCard(
      children: [
        _Tile(
          title: result.name ?? 'Food name unknown',
          subtitle:
              '$source · ${result.basis?.label ?? 'Basis unknown'} · ${result.quality.name}',
          icon: Icons.receipt_long_outlined,
          attention:
              result.quality != AiQuality.clear ||
              result.source == AiFoodSource.estimate,
        ),
        for (final nutrient in result.nutrients)
          Text(
            '${nutrient.key.label} · ${nutrient.amount == null ? 'Unknown' : '${amountText(nutrient.amount!)} ${nutrient.unit}'}${nutrient.quality == AiQuality.uncertain ? ' · Uncertain' : ''}',
          ),
        if (result.nutrients.every((nutrient) => nutrient.amount == null))
          const _Note('Nutrition values are unknown.'),
        if (result.question case final question?)
          _Note(question, attention: true),
        if (result.rawText case final raw?)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            title: const Text('Read source text'),
            children: [SelectableText(raw)],
          ),
      ],
    );
  }
}

class _FoodCrop extends StatefulWidget {
  const _FoodCrop({
    required this.file,
    required this.area,
    required this.enabled,
    required this.onChanged,
  });
  final File file;
  final Rect area;
  final bool enabled;
  final ValueChanged<Rect> onChanged;
  @override
  State<_FoodCrop> createState() => _FoodCropState();
}

class _FoodCropState extends State<_FoodCrop> {
  late final ImageStream _stream;
  late final ImageStreamListener _listener;
  double? _ratio;
  Offset? _origin;
  Rect? _selection;
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    _stream = ResizeImage.resizeIfNeeded(
      1040,
      null,
      FileImage(widget.file),
    ).resolve(ImageConfiguration.empty);
    _listener = ImageStreamListener(
      (image, _) {
        if (mounted) {
          setState(() => _ratio = image.image.width / image.image.height);
        }
        image.dispose();
      },
      onError: (_, _) {
        if (mounted) setState(() => _invalid = true);
      },
    );
    _stream.addListener(_listener);
  }

  @override
  void dispose() {
    _stream.removeListener(_listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_invalid) {
      return const _Note(
        'The selected photo could not be opened.',
        attention: true,
      );
    }
    final ratio = _ratio;
    if (ratio == null) return const LinearProgressIndicator();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (420 * ratio).clamp(0.0, constraints.maxWidth);
        final height = width / ratio;
        final area = _selection ?? widget.area;
        Offset normalized(Offset point) => Offset(
          (point.dx / width).clamp(0, 1),
          (point.dy / height).clamp(0, 1),
        );
        return Center(
          child: Semantics(
            label: 'Crop selection',
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: GestureDetector(
                onPanStart: widget.enabled
                    ? (gesture) => _origin = normalized(gesture.localPosition)
                    : null,
                onPanUpdate: widget.enabled
                    ? (gesture) {
                        if (_origin case final origin?) {
                          setState(
                            () => _selection = Rect.fromPoints(
                              origin,
                              normalized(gesture.localPosition),
                            ),
                          );
                        }
                      }
                    : null,
                onPanEnd: widget.enabled
                    ? (_) {
                        final selected = _selection;
                        setState(() {
                          _origin = null;
                          _selection = null;
                        });
                        if (selected != null &&
                            selected.width >= .06 &&
                            selected.height >= .06) {
                          widget.onChanged(selected);
                        }
                      }
                    : null,
                onPanCancel: widget.enabled
                    ? () => setState(() {
                        _origin = null;
                        _selection = null;
                      })
                    : null,
                child: SizedBox(
                  width: width,
                  height: height,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Image.file(
                        widget.file,
                        fit: BoxFit.fill,
                        cacheWidth: 1040,
                        excludeFromSemantics: true,
                      ),
                      CustomPaint(painter: _CropShade(area)),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CropShade extends CustomPainter {
  const _CropShade(this.area);
  final Rect area;
  @override
  void paint(Canvas canvas, Size size) {
    final selected = Rect.fromLTRB(
      area.left * size.width,
      area.top * size.height,
      area.right * size.width,
      area.bottom * size.height,
    );
    canvas.drawPath(
      Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        Path()..addRect(selected),
      ),
      Paint()..color = const Color(0xa8000000),
    );
    canvas.drawRect(
      selected,
      Paint()
        ..color = _white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_CropShade oldDelegate) => oldDelegate.area != area;
}
