part of 'app.dart';

void _startFood(BuildContext context, String day, MealSlot slot) {
  _Tabs.of(
    context,
  ).open(1, _CaptureScreen(day: day, slot: slot), '/food/capture');
}

Future<String?> _openFoodEditor(
  BuildContext context,
  MealDraft draft, {
  bool inFood = false,
}) {
  final editor = _MealEditor(draft: draft);
  final route = draft.editingId == null && draft.repeatingFoodId == null
      ? '/food/entry'
      : '/food/review/${draft.id}';
  return inFood
      ? _push<String>(context, editor, route)
      : _Tabs.of(context).open<String>(1, editor, route);
}

Future<void> _repeatMeal(
  BuildContext context,
  MealEntry entry,
  String day,
  MealSlot slot, {
  bool editing = false,
}) async {
  final store = _AppScope.read(context);
  final draft = await _attempt(context, () async {
    final id = store.newId();
    if (editing) {
      return MealDraft.fromEntry(
        id: id,
        entry: entry,
        day: day,
        slot: slot,
        editing: true,
      );
    }
    final saved = await store.savedFood(entry.foodId);
    if (saved?.recipeId case final recipeId?) {
      final recipe = await store.recipe(recipeId);
      if (!recipe.input.ready) {
        throw const RuleViolation(
          'Open the saved recipe to complete its finished yield.',
        );
      }
      return recipe.draft(id, day, slot);
    }
    return saved?.draft(id, day, slot) ??
        MealDraft.fromEntry(
          id: id,
          entry: entry,
          day: day,
          slot: slot,
          editing: false,
        );
  });
  if (draft != null && context.mounted) {
    await _openFoodEditor(context, draft, inFood: true);
  }
}

void _resumeFoodDraft(BuildContext context, MealDraft draft) {
  if (draft.capture != null && !draft.fields.containsKey('stage')) {
    _push(
      context,
      _CaptureScreen(day: draft.day, slot: draft.slot, draft: draft),
      '/food/capture',
    );
  } else {
    _openFoodEditor(context, draft, inFood: true);
  }
}

class _DiaryScreen extends StatefulWidget {
  const _DiaryScreen({this.initialDay});
  final String? initialDay;
  @override
  State<_DiaryScreen> createState() => _DiaryScreenState();
}

class _DiaryScreenState extends State<_DiaryScreen> {
  late String? _selectedDay = widget.initialDay;
  @override
  Widget build(BuildContext context) {
    final clock = _AppScope.watch(context).clock;
    final day = _selectedDay ?? clock.today;
    final activeSlot = MealSlot.at(clock.minuteOfDay);
    return _Data(
      query: ('diary', day),
      load: (store) async => (
        entries: await store.mealsOn(day),
        recent: await store.recentMeals(),
        drafts: await store.draftsOn(day),
      ),
      builder: (context, data) {
        final totals = DiaryTotals(data.entries);
        return _Page(
          pageKey: 'food-$day',
          children: [
            _Heading(
              'Food diary',
              kicker: _date(day),
              action: _SquareButton(
                icon: Icons.calendar_today_outlined,
                label: 'Change diary date',
                onPressed: () async {
                  final date = await _chooseDate(context, day);
                  if (date != null && mounted) {
                    setState(
                      () => _selectedDay = date == clock.today ? null : date,
                    );
                  }
                },
              ),
            ),
            _Stats([
              for (final nutrient in [
                Nutrient.energy,
                Nutrient.protein,
                Nutrient.fibre,
              ])
                _Stat(nutrient.label, _loggedValue(totals, nutrient)),
            ]),
            _ButtonRow([
              FilledButton(
                onPressed: () => _startFood(context, day, activeSlot),
                child: const Text('Log food'),
              ),
              OutlinedButton(
                onPressed: () => _push(
                  context,
                  _SavedFoodsScreen(day: day, slot: activeSlot),
                  '/food/saved',
                ),
                child: const Text('Saved meals'),
              ),
            ]),
            if (data.recent case [final last, ...])
              _Tile(
                title: 'Repeat ${last.food.name}',
                subtitle:
                    'Last portion · ${last.portion.label}${_estimateSuffix(last)}',
                icon: Icons.restaurant_outlined,
                onTap: () => _repeatMeal(context, last, day, activeSlot),
              ),
            if (data.drafts.isNotEmpty) ...[
              const _Section('Drafts'),
              for (final draft in data.drafts)
                _Tile(
                  title: (draft.fields['name'] ?? '').trim().isEmpty
                      ? (draft.capture == null
                            ? 'Continue food draft'
                            : '${draft.capture!.mode.title} draft')
                      : 'Draft · ${draft.fields['name']}',
                  subtitle: draft.libraryOnly ? 'Saved food' : draft.slot.label,
                  icon: Icons.edit_note,
                  onTap: () => _resumeFoodDraft(context, draft),
                ),
            ],
            _Section(day == clock.today ? 'Today’s meals' : 'Meals'),
            for (final slot in MealSlot.values)
              _MealGroup(
                day: day,
                slot: slot,
                entries: data.entries
                    .where((meal) => meal.slot == slot)
                    .toList(),
              ),
            if (data.entries.isNotEmpty)
              _Tile(
                title: 'Nutrition totals and coverage',
                subtitle:
                    '${totals.meals} logged${totals.estimated == 0 ? '' : ' · ${totals.estimated} estimated'}',
                icon: Icons.summarize_outlined,
                onTap: () =>
                    _push(context, _NutritionTotals(day: day), '/food/totals'),
              ),
            _Tile(
              title: 'Plan and shop',
              subtitle: 'Meal suggestions and ingredients',
              icon: Icons.shopping_basket_outlined,
              onTap: () => _openSuggestions(context),
            ),
            _Tile(
              title: 'Grocery list',
              subtitle: 'To buy and checked items',
              icon: Icons.checklist,
              onTap: () => _openGroceries(context, clock.today),
            ),
          ],
        );
      },
    );
  }
}

String _estimateSuffix(MealEntry entry) =>
    entry.food.source == FoodSource.estimate ? ' · Estimated' : '';

class _MealGroup extends StatelessWidget {
  const _MealGroup({
    required this.day,
    required this.slot,
    required this.entries,
  });
  final String day;
  final MealSlot slot;
  final List<MealEntry> entries;
  @override
  Widget build(BuildContext context) => _Tile(
    icon: entries.isEmpty ? Icons.add : Icons.restaurant_outlined,
    title: slot.label,
    subtitle: entries.isEmpty
        ? 'Log to this meal'
        : [
            entries.length == 1
                ? entries.single.food.name
                : '${entries.length} entries',
            Nutrient.energy.display(
              DiaryTotals(entries).value(Nutrient.energy),
            ),
            if (entries.any(
              (entry) => entry.food.source == FoodSource.estimate,
            ))
              'Includes estimate',
          ].join(' · '),
    onTap: () => entries.isEmpty
        ? _startFood(context, day, slot)
        : _push(
            context,
            _MealGroupScreen(day: day, slot: slot),
            '/food/meal/${slot.name}',
          ),
  );
}

class _MealGroupScreen extends StatelessWidget {
  const _MealGroupScreen({required this.day, required this.slot});
  final String day;
  final MealSlot slot;
  @override
  Widget build(BuildContext context) => _Data<List<MealEntry>>(
    query: ('meal group', day, slot),
    load: (store) => store.mealsOn(day),
    builder: (context, entries) => _Page(
      children: [
        _Heading(slot.label, kicker: _date(day), back: true),
        for (final entry in entries.where((entry) => entry.slot == slot)) ...[
          _Tile(
            title: entry.food.name,
            subtitle:
                '${entry.portion.label} · ${Nutrient.energy.display(entry.snapshot[Nutrient.energy])}${_estimateSuffix(entry)}',
            icon: Icons.restaurant_outlined,
            onTap: () => _repeatMeal(context, entry, day, slot, editing: true),
          ),
          if (entry.extractionEvidence case final reading?)
            _Tile(
              title: 'Source reading',
              subtitle: entry.food.name,
              icon: Icons.document_scanner_outlined,
              onTap: () => _push(
                context,
                _FoodReadingScreen(reading),
                '/food/analysis/source',
              ),
            ),
        ],
        FilledButton(
          onPressed: () => _startFood(context, day, slot),
          child: const Text('Add food'),
        ),
        OutlinedButton(
          onPressed: () => _push(
            context,
            _RecentMeals(day: day, slot: slot),
            '/food/recent',
          ),
          child: const Text('Repeat a recent meal'),
        ),
      ],
    ),
  );
}

class _RecentMeals extends StatelessWidget {
  const _RecentMeals({required this.day, required this.slot});
  final String day;
  final MealSlot slot;
  @override
  Widget build(BuildContext context) => _Data<List<MealEntry>>(
    query: 'recent meals',
    load: (store) => store.recentMeals(),
    builder: (context, entries) => _Page(
      children: [
        _Heading(
          'Recent meals',
          kicker: '${slot.label} · ${_date(day, format: 'd MMM')}',
          back: true,
        ),
        if (entries.isEmpty) const _Note('Log a meal to repeat it from here.'),
        for (final entry in entries)
          _Tile(
            title: entry.food.name,
            subtitle:
                'Last portion · ${entry.portion.label}${_estimateSuffix(entry)}',
            icon: Icons.restaurant_outlined,
            onTap: () => _repeatMeal(context, entry, day, slot),
          ),
      ],
    ),
  );
}

class _NutritionTotals extends StatelessWidget {
  const _NutritionTotals({required this.day});
  final String day;
  @override
  Widget build(BuildContext context) => _Data<List<MealEntry>>(
    query: ('nutrition totals', day),
    load: (store) => store.mealsOn(day),
    builder: (context, entries) {
      final totals = DiaryTotals(entries);
      return _Page(
        children: [
          _Heading('Nutrition totals', kicker: _date(day), back: true),
          _Note(
            '${totals.meals} logged entries · ${totals.estimated} estimated. Totals reflect the values available for those entries.',
          ),
          for (final nutrient in Nutrient.values)
            _Tile(
              title:
                  '${nutrient.label} · ${nutrient.display(totals.value(nutrient))}',
              subtitle:
                  'Known for ${totals.covered(nutrient)} of ${totals.meals} entries',
            ),
        ],
      );
    },
  );
}

class _MealEditor extends StatefulWidget {
  const _MealEditor({required this.draft});
  final MealDraft draft;
  @override
  State<_MealEditor> createState() => _MealEditorState();
}

class _MealEditorState extends State<_MealEditor> {
  Map<String, String> get _fields => widget.draft.fields;
  late final _name = TextEditingController(text: _fields['name']);
  late final _sourceNote = TextEditingController(text: _fields['sourceNote']);
  late final _barcode = TextEditingController(text: _fields['barcode']);
  late final _portion = TextEditingController(text: _fields['portion']);
  late final _reference = TextEditingController(text: _fields['referenceSize']);
  late final _values = {
    for (final nutrient in Nutrient.values)
      nutrient: TextEditingController(text: _fields[nutrient.name]),
  };
  late String _day = widget.draft.day;
  late MealSlot _slot = widget.draft.slot;
  late FoodSource _source =
      _enum(FoodSource.values, 'source') ?? FoodSource.manual;
  late FoodBasis _basis = _enum(FoodBasis.values, 'basis') ?? FoodBasis.per100g;
  late bool _needsBasis = _fields['needsBasis'] == 'true';
  late PortionUnit _unit =
      _enum(PortionUnit.values, 'portionUnit') ?? _basis.unit;
  late PortionUnit? _refUnit = _enum(PortionUnit.values, 'referenceUnit');
  late bool _review =
      _fields['stage'] == 'review' ||
      (_fields['stage'] == null && widget.draft.repeatingFoodId != null);
  bool _allFields = false, _saving = false;
  Future<void> _draftWrites = Future.value();
  bool _draftError = false;
  bool get _library => widget.draft.libraryOnly;
  bool get _recipe => widget.draft.recipeVersionId != null;

  T? _enum<T extends Enum>(List<T> values, String field) {
    final name = _fields[field];
    return name == null ? null : values.byName(name);
  }

  MealDraft _draft() => MealDraft(
    id: widget.draft.id,
    day: _day,
    slot: _slot,
    editingId: widget.draft.editingId,
    repeatingFoodId: widget.draft.repeatingFoodId,
    baseVersionId: widget.draft.baseVersionId,
    originalOperation: widget.draft.originalOperation,
    capture: widget.draft.capture,
    libraryOnly: _library,
    recipeVersionId: widget.draft.recipeVersionId,
    fields: {
      'name': _name.text,
      'source': _source.name,
      'sourceNote': _sourceNote.text,
      'barcode': _barcode.text,
      'basis': _basis.name,
      'needsBasis': _needsBasis.toString(),
      'aiReviewed': ?_fields['aiReviewed'],
      'portion': _portion.text,
      'portionUnit': _unit.name,
      'lastPortion': ?_fields['lastPortion'],
      'referenceSize': _reference.text,
      if (_refUnit != null) 'referenceUnit': _refUnit!.name,
      'stage': _review ? 'review' : 'edit',
      for (final value in _values.entries) value.key.name: value.value.text,
    },
  );

  void _persist() {
    final store = _AppScope.read(context);
    final draft = _draft();
    _draftWrites = _draftWrites.then((_) async {
      try {
        await store.saveDraft(draft, announce: true);
        if (mounted && _draftError) setState(() => _draftError = false);
      } catch (_) {
        if (mounted && !_draftError) setState(() => _draftError = true);
      }
    });
  }

  FoodInput _input() {
    if (_name.text.trim().isEmpty) {
      throw const RuleViolation('Enter a food or meal name.');
    }
    if (_needsBasis) {
      throw const RuleViolation('Confirm the nutrition basis before saving.');
    }
    final nutrients = <Nutrient, double>{};
    for (final field in _values.entries) {
      if (field.value.text.trim().isEmpty) continue;
      final value = parseDecimal(field.value.text);
      if (value == null) {
        throw RuleViolation(
          'Enter a valid ${field.key.label.toLowerCase()} value.',
        );
      }
      nutrients[field.key] = value;
    }
    final reference = parseDecimal(_reference.text);
    if (_reference.text.trim().isNotEmpty &&
        (reference == null || reference <= 0 || _refUnit == null)) {
      throw const RuleViolation('Enter a positive amount for the source size.');
    }
    return FoodInput(
      name: _name.text.trim(),
      source: _source,
      basis: _basis,
      sourceNote: _sourceNote.text.trim(),
      barcode: _barcode.text.trim().isEmpty ? null : _barcode.text.trim(),
      nutrients: nutrients,
      referenceSize: reference,
      referenceUnit: reference == null ? null : _refUnit,
    );
  }

  Portion _confirmedPortion() {
    final amount = parseDecimal(_portion.text);
    if (amount == null || amount <= 0) {
      throw const RuleViolation('Confirm the amount you ate.');
    }
    return Portion(amount, _unit);
  }

  void _showReview() {
    try {
      _input().calculate(_confirmedPortion());
      FocusScope.of(context).unfocus();
      setState(() => _review = true);
      _persist();
    } on RuleViolation catch (error) {
      _notice(context, error.message);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final store = _AppScope.read(context);
    setState(() => _saving = true);
    final id = await _attempt(context, () async {
      await _draftWrites;
      return _library
          ? store.saveLibraryFood(_draft(), _input())
          : store.recordMeal(_draft(), _input(), _confirmedPortion());
    });
    if (!mounted) return;
    if (id != null) {
      _notice(
        context,
        _library
            ? 'Saved to your foods'
            : 'Saved to ${_slot.label.toLowerCase()}',
      );
      Navigator.pop(context, id);
    } else {
      setState(() => _saving = false);
    }
  }

  Future<void> _discard() async {
    await _draftWrites;
    if (mounted) await _discardFoodDraft(context, widget.draft.id);
  }

  Future<void> _remove() async {
    if (_saving) return;
    setState(() => _saving = true);
    final store = _AppScope.read(context);
    final op = store.newId();
    final entry = widget.draft.editingId!;
    final expected = widget.draft.originalOperation!;
    final messenger = ScaffoldMessenger.of(context);
    final saved = await _attempt(context, () async {
      await _draftWrites;
      return store.setMealRemoved(
        id: entry,
        operation: op,
        removed: true,
        expectedOperation: expected,
        discardDraftId: widget.draft.id,
      );
    });
    if (!mounted) return;
    if (saved != null) {
      _notice(
        context,
        'Meal removed',
        undo: () async {
          try {
            await store.setMealRemoved(
              id: entry,
              operation: store.newId(),
              removed: false,
              expectedOperation: op,
            );
          } catch (_) {
            if (messenger.mounted) {
              messenger.showSnackBar(
                const SnackBar(
                  content: Text('The meal could not be restored.'),
                ),
              );
            }
          }
        },
      );
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    for (final field in [
      _name,
      _sourceNote,
      _barcode,
      _portion,
      _reference,
      ..._values.values,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  void _update(VoidCallback change) {
    setState(change);
    _persist();
  }

  @override
  Widget build(BuildContext context) {
    if (_review && !_library) {
      try {
        final input = _input();
        final portion = _confirmedPortion();
        return _reviewPage(input, portion, input.calculate(portion));
      } on RuleViolation {
        return _editPage();
      }
    }
    return _editPage();
  }

  Widget _reviewPage(
    FoodInput input,
    Portion portion,
    Map<Nutrient, double> values,
  ) {
    final extra = values.containsKey(Nutrient.salt)
        ? Nutrient.salt
        : Nutrient.fibre;
    final repeat =
        widget.draft.repeatingFoodId != null && widget.draft.editingId == null;
    return _Page(
      pageKey: 'meal-review-${widget.draft.id}',
      children: [
        _Heading('Review food', kicker: 'Food · ${_slot.label}', back: true),
        _Tile(
          title: input.name,
          subtitle: [
            input.source.label,
            if (input.sourceNote.isNotEmpty) input.sourceNote,
          ].join(' · '),
          icon: Icons.receipt_long_outlined,
          attention: input.source == FoodSource.estimate,
        ),
        ..._captureAttachments(context, widget.draft.capture),
        _Tile(
          title: portion.label,
          subtitle: [
            if (repeat && _fields.containsKey('lastPortion'))
              'Last confirmed · ${_fields['lastPortion']}'
            else
              'Portion eaten',
            'Change portion',
          ].join(' · '),
          icon: Icons.scale_outlined,
          onTap: () async {
            final newPortion = await showModalBottomSheet<Portion>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              builder: (context) =>
                  _PortionSheet(portion: portion, units: input.supportedUnits),
            );
            if (newPortion == null || !mounted) return;
            _update(() {
              _unit = newPortion.unit;
              _portion.text = newPortion.amount.toString();
            });
          },
        ),
        _Stats([
          for (final nutrient in [
            Nutrient.energy,
            Nutrient.protein,
            if (values.containsKey(extra)) extra,
          ])
            _Stat(nutrient.label, nutrient.display(values[nutrient])),
        ]),
        _Tile(
          title: 'All nutrition fields',
          subtitle: '${input.basis.label} · ${values.length} known values',
          icon: Icons.notes,
          onTap: _recipe
              ? () => _push(
                  context,
                  _RecipeFacts(versionId: widget.draft.recipeVersionId!),
                  '/food/recipe/source',
                )
              : () => _update(() {
                  _allFields = true;
                  _review = false;
                }),
        ),
        _MealReviewContext(
          day: _day,
          slot: _slot,
          nutrients: values,
          editingId: widget.draft.editingId,
        ),
        _datedSlot(context),
        if (_draftError)
          const _Note(
            'The draft could not be updated. You can still try to save the entry.',
            attention: true,
          ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(
            widget.draft.editingId != null
                ? 'Confirm changes'
                : repeat
                ? 'Log ${portion.label}'
                : 'Save to ${_slot.label.toLowerCase()}',
          ),
        ),
        if (widget.draft.editingId != null)
          TextButton(
            onPressed: _saving ? null : _remove,
            child: const Text('Remove entry'),
          )
        else
          TextButton(
            onPressed: _saving ? null : _discard,
            child: const Text('Discard draft'),
          ),
      ],
    );
  }

  Widget _editPage() {
    final portionUnits = [
      _basis.unit,
      if (_refUnit != null && (parseDecimal(_reference.text) ?? 0) > 0)
        _refUnit!,
    ];
    return _Page(
      pageKey: 'meal-edit-${widget.draft.id}',
      children: [
        _Heading(
          _library
              ? 'Saved food'
              : _recipe
              ? 'Recipe portion'
              : widget.draft.capture?.image != null ||
                    _fields['aiReviewed'] == 'true'
              ? 'Review food'
              : widget.draft.editingId == null
              ? 'Manual food entry'
              : 'Edit food',
          kicker: _library ? 'Food library' : 'Food · ${_slot.label}',
          back: true,
        ),
        ..._captureAttachments(context, widget.draft.capture),
        if (_fields['aiReviewed'] == 'true')
          const _Note(
            'Check the extracted fields against your source. Enter the amount you ate.',
          ),
        if (_recipe)
          _Tile(
            title: _name.text,
            subtitle: _sourceNote.text,
            icon: Icons.menu_book_outlined,
          )
        else
          _plainField(_name, 'Food or meal name', onChanged: (_) => _persist()),
        if (!_library) ...[
          _datedSlot(context),
          const _Section('Portion eaten'),
          _ButtonRow([
            _decimalField(_portion, 'Amount', onChanged: (_) => _persist()),
            _Tile(
              title: _unit.label,
              subtitle: 'Unit',
              onTap: () async {
                final unit = await _sheetChoice(
                  context,
                  'Portion unit',
                  portionUnits,
                  (value) => value.label,
                );
                if (unit != null && unit != _unit && mounted) {
                  _update(() {
                    _unit = unit;
                    _portion.clear();
                  });
                }
              },
            ),
          ]),
        ],
        if (!_recipe) ...[
          const _Section('Source and nutrition'),
          _Tile(
            title: _source.label,
            subtitle: 'Source',
            icon: Icons.receipt_long_outlined,
            onTap: () async {
              final source = await _sheetChoice(
                context,
                'Nutrition source',
                FoodSource.values.where((value) => value != FoodSource.recipe),
                (value) => value.label,
              );
              if (source != null && mounted) _update(() => _source = source);
            },
          ),
          _Tile(
            title: _needsBasis ? 'Choose nutrition basis' : _basis.label,
            subtitle: 'Basis on the source',
            icon: Icons.scale_outlined,
            onTap: () async {
              final basis = await _sheetChoice(
                context,
                'Nutrition basis',
                FoodBasis.values,
                (value) => value.label,
              );
              if (basis != null &&
                  (_needsBasis || basis != _basis) &&
                  mounted) {
                _update(() {
                  _needsBasis = false;
                  if (basis != _basis) {
                    if (_unit != basis.unit) _portion.clear();
                    _basis = basis;
                    _unit = basis.unit;
                    _refUnit = null;
                    _reference.clear();
                  }
                });
              }
            },
          ),
          for (final nutrient in [
            Nutrient.energy,
            Nutrient.protein,
            Nutrient.fibre,
          ])
            _decimalField(
              _values[nutrient]!,
              nutrient.label,
              unit: nutrient.unit,
              onChanged: (_) => _persist(),
            ),
          _Tile(
            title: _allFields ? 'Hide extra fields' : 'All nutrition fields',
            subtitle: 'Source details, declared size, salt and other values',
            icon: Icons.notes,
            onTap: () => setState(() => _allFields = !_allFields),
          ),
          if (_allFields) ...[
            _plainField(
              _sourceNote,
              'Source details (optional)',
              onChanged: (_) => _persist(),
            ),
            TextField(
              controller: _barcode,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Product barcode (optional)',
              ),
              onChanged: (_) => _persist(),
            ),
            _Tile(
              title: 'Declared serving or package size',
              subtitle: _refUnit == null
                  ? 'Optional conversion'
                  : 'Unit · ${_refUnit!.label}',
              onTap: () async {
                final options = _basis.unit.measured
                    ? [
                        PortionUnit.serving,
                        PortionUnit.package,
                        PortionUnit.pieces,
                      ]
                    : [PortionUnit.grams, PortionUnit.millilitres];
                final unit = await _sheetChoice(
                  context,
                  'Declared size unit',
                  options,
                  (value) => value.label,
                );
                if (unit != null && unit != _refUnit && mounted) {
                  _update(() {
                    if (_unit == _refUnit) {
                      _unit = _basis.unit;
                      _portion.clear();
                    }
                    _refUnit = unit;
                    _reference.clear();
                  });
                }
              },
            ),
            if (_refUnit case final referenceUnit?)
              _decimalField(
                _reference,
                _basis.unit.measured
                    ? '${_basis.unit.label} per ${referenceUnit.label}'
                    : '${referenceUnit.label} per ${_basis.unit.label}',
                onChanged: (_) => _update(() {
                  if (_unit == _refUnit &&
                      (parseDecimal(_reference.text) ?? 0) <= 0) {
                    _unit = _basis.unit;
                    _portion.clear();
                  }
                }),
              ),
            for (final nutrient in Nutrient.values.where(
              (nutrient) => ![
                Nutrient.energy,
                Nutrient.protein,
                Nutrient.fibre,
              ].contains(nutrient),
            ))
              _decimalField(
                _values[nutrient]!,
                nutrient.label,
                unit: nutrient.unit,
                onChanged: (_) => _persist(),
              ),
          ],
        ],
        if (_draftError)
          const _Note(
            'The draft could not be updated. Try again after checking the fields.',
            attention: true,
          ),
        FilledButton(
          onPressed: _saving
              ? null
              : _library
              ? _save
              : _showReview,
          child: Text(_library ? 'Save food' : 'Review portion'),
        ),
        TextButton(onPressed: _discard, child: const Text('Discard draft')),
      ],
    );
  }

  Widget _datedSlot(BuildContext context) => _ButtonRow([
    _Tile(
      title: _slot.label,
      subtitle: 'Meal slot',
      onTap: () async {
        final slot = await _sheetChoice(
          context,
          'Meal slot',
          MealSlot.values,
          (value) => value.label,
        );
        if (slot != null && mounted) _update(() => _slot = slot);
      },
    ),
    _Tile(
      title: _date(_day, format: 'd MMM y'),
      subtitle: 'Diary date',
      onTap: () async {
        final day = await _chooseDate(context, _day);
        if (day != null && mounted) _update(() => _day = day);
      },
    ),
  ]);
}

class _PortionSheet extends StatefulWidget {
  const _PortionSheet({required this.portion, required this.units});
  final Portion portion;
  final List<PortionUnit> units;
  @override
  State<_PortionSheet> createState() => _PortionSheetState();
}

List<Widget> _captureAttachments(BuildContext context, CaptureInfo? info) {
  if (info == null) return const [];
  final store = _AppScope.read(context);
  return [
    if (info.fixture)
      const _Note(
        'Development sample · Check the example values before logging.',
      ),
    for (final (label, key) in [
      ('View captured photo', info.image),
      ('View ingredient-list photo', info.ingredientsImage),
    ])
      if (store.mediaFile(key) case final file?)
        _Tile(
          title: label,
          icon: Icons.image_outlined,
          onTap: () => showDialog<void>(
            context: context,
            builder: (context) => Dialog(
              child: SizedBox(
                height: MediaQuery.sizeOf(context).height * .65,
                child: InteractiveViewer(
                  maxScale: 5,
                  child: Image.file(
                    file,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => const Center(
                      child: Text('This local photo is unavailable.'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
  ];
}

class _MealReviewContext extends StatelessWidget {
  const _MealReviewContext({
    required this.day,
    required this.slot,
    required this.nutrients,
    this.editingId,
  });
  final String day;
  final MealSlot slot;
  final Map<Nutrient, double> nutrients;
  final String? editingId;
  @override
  Widget build(BuildContext context) => _Data(
    query: ('review context', day),
    load: (store) async =>
        (meals: await store.mealsOn(day), profile: await store.profile()),
    builder: (context, data) {
      final meals = data.meals.where((meal) => meal.id != editingId).toList();
      final energy = nutrients[Nutrient.energy];
      final target = data.profile.targets.energy;
      final totals = DiaryTotals(meals);
      final occupied = meals
          .map((meal) => meal.slot)
          .where(mainMealSlots.contains)
          .toSet()
          .length;
      final contextLine =
          energy != null &&
              target != null &&
              totals.covered(Nutrient.energy) == totals.meals
          ? '${amountText(energy + (totals.value(Nutrient.energy) ?? 0))} of your $target kcal daily target after this entry.'
          : '$occupied of ${mainMealSlots.length} main meal slots recorded before this entry.';
      final gaps = [
        Nutrient.energy,
        Nutrient.protein,
      ].where((field) => !nutrients.containsKey(field)).toList();
      return _Note(
        '${slot.label} · $contextLine${gaps.isEmpty ? '' : ' ${gaps.map((field) => field.label).join(' and ')} unknown for this portion.'}',
      );
    },
  );
}

class _PortionSheetState extends State<_PortionSheet> {
  late final _amount = TextEditingController(
    text: widget.portion.amount.toString(),
  );
  late PortionUnit _unit = widget.portion.unit;
  bool _invalid = false;
  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: _spaced([
          const _Heading('Change portion'),
          _decimalField(_amount, 'Amount'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final unit in widget.units)
                _Choice(
                  value: unit,
                  label: unit.label,
                  selected: unit == _unit,
                  onTap: (value) {
                    if (_unit == value) return;
                    setState(() {
                      _unit = value;
                      _amount.clear();
                    });
                  },
                ),
            ],
          ),
          if (_invalid)
            const _Note('Enter an amount greater than zero.', attention: true),
          FilledButton(
            onPressed: () {
              final amount = parseDecimal(_amount.text);
              if (amount == null || amount <= 0) {
                setState(() => _invalid = true);
              } else {
                Navigator.pop(context, Portion(amount, _unit));
              }
            },
            child: const Text('Use this portion'),
          ),
        ]),
      ),
    ),
  );
}
