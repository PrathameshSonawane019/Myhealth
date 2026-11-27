part of 'app.dart';

enum _LibraryFilter {
  recent('Recent'),
  favorites('Favorites'),
  recipes('Recipes');

  const _LibraryFilter(this.label);
  final String label;
}

class _SavedFoodsScreen extends StatefulWidget {
  const _SavedFoodsScreen({required this.day, required this.slot});
  final String day;
  final MealSlot slot;
  @override
  State<_SavedFoodsScreen> createState() => _SavedFoodsScreenState();
}

class _SavedFoodsScreenState extends State<_SavedFoodsScreen> {
  _LibraryFilter _filter = _LibraryFilter.recent;
  String _search = '';

  @override
  Widget build(BuildContext context) => _Data(
    query: 'saved foods',
    load: (store) => store.savedFoods(),
    builder: (context, foods) {
      final matches = foods.where((food) {
        final nameMatches = food.food.name.toLowerCase().contains(_search);
        return nameMatches &&
            switch (_filter) {
              _LibraryFilter.recent => true,
              _LibraryFilter.favorites => food.favorite,
              _LibraryFilter.recipes => food.recipeId != null,
            };
      });
      return _Page(
        children: [
          const _Heading('Saved foods and recipes', kicker: 'Food', back: true),
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: [
              for (final filter in _LibraryFilter.values)
                _Choice(
                  value: filter,
                  label: filter.label,
                  selected: _filter == filter,
                  onTap: (value) => setState(() => _filter = value),
                ),
            ],
          ),
          TextField(
            decoration: const InputDecoration(
              labelText: 'Search saved foods',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (value) =>
                setState(() => _search = value.trim().toLowerCase()),
          ),
          if (matches.isEmpty)
            _Note(
              _search.isNotEmpty
                  ? 'No saved foods match that search.'
                  : switch (_filter) {
                      _LibraryFilter.recent =>
                        'Log a meal or add a food to start your library.',
                      _LibraryFilter.favorites =>
                        'Open a saved food to add it to favorites.',
                      _LibraryFilter.recipes =>
                        'Create a recipe from your ingredients and finished yield.',
                    },
            ),
          for (final food in matches)
            _Tile(
              title: food.food.name,
              subtitle: [
                if (food.recipeId != null) 'Recipe',
                if (food.lastPortion != null)
                  'Last portion · ${food.lastPortion!.label}'
                else if (food.food.sourceNote.isNotEmpty)
                  food.food.sourceNote
                else
                  food.food.source.label,
                if (food.favorite) 'Favorite',
              ].join(' · '),
              icon: food.recipeId == null
                  ? Icons.restaurant_outlined
                  : Icons.menu_book_outlined,
              onTap: () => _push(
                context,
                _SavedFoodDetails(
                  foodId: food.id,
                  day: widget.day,
                  slot: widget.slot,
                ),
                '/food/saved/${food.id}',
              ),
            ),
          _ButtonRow([
            FilledButton(
              onPressed: () =>
                  _push(context, const _RecipeEditor(), '/food/recipe/new'),
              child: const Text('Create recipe'),
            ),
            OutlinedButton(
              onPressed: () async {
                final method = await _sheetChoice(context, 'Add food', const [
                  'Capture label',
                  'Manual entry',
                ], (value) => value);
                if (method == null || !context.mounted) return;
                if (method == 'Capture label') {
                  await _push(
                    context,
                    _CaptureScreen(
                      day: widget.day,
                      slot: widget.slot,
                      libraryOnly: true,
                    ),
                    '/food/capture',
                  );
                } else {
                  final store = _AppScope.read(context);
                  await _openFoodEditor(
                    context,
                    MealDraft(
                      id: store.newId(),
                      day: widget.day,
                      slot: widget.slot,
                      libraryOnly: true,
                    ),
                    inFood: true,
                  );
                }
              },
              child: const Text('Add food'),
            ),
          ]),
        ],
      );
    },
  );
}

class _SavedFoodDetails extends StatelessWidget {
  const _SavedFoodDetails({
    required this.foodId,
    required this.day,
    required this.slot,
  });
  final String foodId, day;
  final MealSlot slot;
  @override
  Widget build(BuildContext context) => _Data(
    query: ('saved food', foodId),
    load: (store) async {
      final food = await store.savedFood(foodId);
      final recipe = food?.recipeId;
      return (
        food: food,
        recipe: recipe == null ? null : await store.recipe(recipe),
      );
    },
    builder: (context, data) {
      final food = data.food;
      final recipe = data.recipe;
      final store = _AppScope.read(context);
      if (food == null) {
        return const _Page(
          children: [
            _Heading('Saved food', back: true),
            _Note('This food is unavailable.'),
          ],
        );
      }
      return _Page(
        children: [
          _Heading(
            food.food.name,
            kicker: recipe != null ? 'Saved recipe' : 'Saved food',
            action: _SquareButton(
              icon: Icons.chevron_left,
              label: 'Back',
              onPressed: () => Navigator.of(context).maybePop(),
            ),
          ),
          _Tile(
            title: food.food.source.label,
            subtitle: food.food.sourceNote.isNotEmpty
                ? food.food.sourceNote
                : food.food.basis.label,
            icon: Icons.receipt_long_outlined,
          ),
          if (food.lastPortion case final portion?)
            _Tile(
              title: '${portion.label} last confirmed',
              icon: Icons.scale_outlined,
            ),
          if (recipe != null) ..._recipeFacts(recipe),
          if (recipe == null) ...[
            if (food.food.barcode case final code?)
              _Tile(
                title: code,
                subtitle: 'Product barcode',
                icon: Icons.qr_code,
              ),
            _Tile(
              title: 'Label values',
              subtitle: food.food.basis.label,
              icon: Icons.notes,
              onTap: () => _push(
                context,
                _FoodLabelFacts(food: food.food),
                '/food/saved/label',
              ),
            ),
          ],
          FilledButton(
            onPressed: recipe?.input.ready == false
                ? null
                : () {
                    final id = store.newId();
                    _openFoodEditor(
                      context,
                      recipe?.draft(id, day, slot) ?? food.draft(id, day, slot),
                      inFood: true,
                    );
                  },
            child: const Text('Log portion'),
          ),
          _ButtonRow([
            OutlinedButton(
              onPressed: () => recipe == null
                  ? _openFoodEditor(
                      context,
                      food.draft(store.newId(), day, slot, libraryOnly: true),
                      inFood: true,
                    )
                  : _push(
                      context,
                      _RecipeEditor(recipe: recipe),
                      '/food/recipe/edit',
                    ),
              child: Text(recipe == null ? 'Edit food' : 'Edit recipe'),
            ),
            OutlinedButton(
              onPressed: () => _attempt(
                context,
                () => store.setFavorite(store.newId(), food.id, !food.favorite),
              ),
              child: Text(food.favorite ? 'Remove favorite' : 'Add favorite'),
            ),
          ]),
        ],
      );
    },
  );
}

class _FoodLabelFacts extends StatelessWidget {
  const _FoodLabelFacts({required this.food});
  final FoodInput food;
  @override
  Widget build(BuildContext context) => _Page(
    children: [
      _Heading(food.name, kicker: food.basis.label, back: true),
      for (final nutrient in Nutrient.values)
        _Tile(
          title: nutrient.label,
          subtitle: nutrient.display(food.nutrients[nutrient]),
        ),
    ],
  );
}

class _RecipeFacts extends StatelessWidget {
  const _RecipeFacts({required this.versionId});
  final String versionId;
  @override
  Widget build(BuildContext context) => _Data(
    query: ('recipe source', versionId),
    load: (store) => store.recipeVersion(versionId),
    builder: (context, recipe) => _Page(
      children: [
        _Heading(
          recipe.input.name,
          kicker: 'Recipe nutrition and ingredients',
          back: true,
        ),
        ..._recipeFacts(recipe),
        _Section(recipe.savedFood.food.basis.label),
        for (final nutrient in Nutrient.values)
          _Tile(
            title: nutrient.label,
            subtitle: nutrient.display(
              recipe.savedFood.food.nutrients[nutrient],
            ),
          ),
      ],
    ),
  );
}

List<Widget> _recipeFacts(SavedRecipe recipe) {
  final input = recipe.input;
  final coverage = input.coverage;
  return [
    if (!input.ready)
      const _Note(
        'Add ingredients and a finished weight or serving count before logging this recipe.',
      ),
    if (input.ready)
      _Tile(
        title: 'Finished yield',
        subtitle: [
          if (input.yieldGrams case final grams?) '${amountText(grams)} g',
          if (input.servings case final servings?)
            '${amountText(servings)} servings',
          if (input.prepMinutes case final minutes?) '$minutes min prep',
        ].join(' · '),
        icon: Icons.scale_outlined,
      ),
    if (input.ingredients.isNotEmpty) ...[
      const _Section('Ingredients'),
      for (final item in input.ingredients)
        _Tile(
          title: item.food.name,
          subtitle: '${item.portion.label} · ${item.food.source.label}',
        ),
      _Note(
        'Energy known for ${coverage.known[Nutrient.energy] ?? 0} of ${coverage.ingredients} ingredients. '
        'Protein known for ${coverage.known[Nutrient.protein] ?? 0} of ${coverage.ingredients}.',
      ),
    ],
    if (input.instructions.isNotEmpty)
      _Tile(title: 'Preparation', subtitle: input.instructions),
  ];
}

enum _IngredientMethod {
  saved('Saved food'),
  scan('Capture label'),
  manual('Manual ingredient');

  const _IngredientMethod(this.label);
  final String label;
}

class _RecipeEditor extends StatefulWidget {
  const _RecipeEditor({this.recipe});
  final SavedRecipe? recipe;
  @override
  State<_RecipeEditor> createState() => _RecipeEditorState();
}

class _RecipeEditorState extends State<_RecipeEditor> {
  RecipeInput? get _previous => widget.recipe?.input;
  late final _name = TextEditingController(text: _previous?.name);
  late final _yield = TextEditingController(
    text: _previous?.yieldGrams?.toString(),
  );
  late final _servings = TextEditingController(
    text: _previous?.servings?.toString(),
  );
  late final _prep = TextEditingController(
    text: _previous?.prepMinutes?.toString(),
  );
  late final _steps = TextEditingController(text: _previous?.instructions);
  late final _ingredients = [...?_previous?.ingredients];
  String? _operation;
  bool _saving = false;

  @override
  void dispose() {
    for (final field in [_name, _yield, _servings, _prep, _steps]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _add() async {
    final method = await _sheetChoice(
      context,
      'Add ingredient',
      _IngredientMethod.values,
      (value) => value.label,
    );
    if (method == null || !mounted) return;
    final store = _AppScope.read(context);
    SavedFood? source;
    switch (method) {
      case _IngredientMethod.saved:
        final foods = await _attempt(context, store.savedFoods);
        if (foods == null || !mounted) return;
        final ingredients = foods.where((food) => food.recipeId == null);
        if (ingredients.isEmpty) {
          _notice(context, 'Add a label or enter the ingredient manually.');
          return;
        }
        source = await _sheetChoice(
          context,
          'Choose saved food',
          ingredients,
          (food) => food.food.name,
        );
        if (source == null) return;
      case _IngredientMethod.scan:
        final id = await _push<String>(
          context,
          _CaptureScreen(
            day: store.clock.today,
            slot: MealSlot.lunch,
            libraryOnly: true,
          ),
          '/food/capture',
        );
        if (id == null || !mounted) return;
        source = await _attempt<SavedFood?>(context, () => store.savedFood(id));
        if (source == null) return;
      case _IngredientMethod.manual:
        break;
    }
    if (!mounted) return;
    final item = await _push<RecipeIngredient>(
      context,
      _RecipeIngredientForm(source: source),
      '/food/recipe/ingredient',
    );
    if (item != null && mounted) setState(() => _ingredients.add(item));
  }

  Future<void> _save() async {
    if (_saving) return;
    final store = _AppScope.read(context);
    setState(() => _saving = true);
    final id = await _attempt(context, () {
      final grams = _optionalDecimal(_yield.text, 'finished weight');
      final servings = _optionalDecimal(_servings.text, 'serving count');
      final prep = int.tryParse(_prep.text.trim());
      if (_prep.text.trim().isNotEmpty && (prep == null || prep <= 0)) {
        throw const RuleViolation('Enter a preparation time in whole minutes.');
      }
      return store.saveRecipe(
        _operation ??= store.newId(),
        RecipeInput(
          name: _name.text,
          ingredients: _ingredients,
          yieldGrams: grams,
          servings: servings,
          prepMinutes: prep,
          instructions: _steps.text,
        ),
        recipeId: widget.recipe?.id,
        expectedVersion: widget.recipe?.versionId,
      );
    });
    if (!mounted) return;
    if (id == null) {
      setState(() => _saving = false);
    } else {
      _notice(context, 'Recipe saved');
      Navigator.pop(context, id);
    }
  }

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      _Heading(
        widget.recipe == null ? 'Create recipe' : 'Edit recipe',
        kicker: 'Saved foods',
        back: true,
      ),
      _plainField(_name, 'Recipe name'),
      const _Section('Finished yield'),
      _ButtonRow([
        _decimalField(_yield, 'Cooked weight', unit: 'g'),
        _decimalField(_servings, 'Servings'),
      ]),
      _integerField(_prep, 'Preparation time', unit: 'min'),
      const _Section('Ingredients'),
      for (final (index, item) in _ingredients.indexed)
        _Tile(
          title: item.food.name,
          subtitle: '${item.portion.label} · ${item.category.label}',
          icon: Icons.restaurant_outlined,
          onTap: () async {
            final result = await _push<RecipeIngredient>(
              context,
              _RecipeIngredientForm(original: item),
              '/food/recipe/ingredient',
            );
            if (result != null && mounted) {
              setState(() => _ingredients[index] = result);
            }
          },
        ),
      OutlinedButton(
        onPressed: _saving ? null : _add,
        child: const Text('Add ingredient'),
      ),
      if (_ingredients.isNotEmpty)
        TextButton(
          onPressed: _saving
              ? null
              : () async {
                  final index = await _sheetChoice(
                    context,
                    'Remove ingredient',
                    Iterable.generate(_ingredients.length),
                    (index) => _ingredients[index].food.name,
                  );
                  if (index != null && context.mounted) {
                    final ingredient = _ingredients[index];
                    setState(() => _ingredients.removeAt(index));
                    _notice(
                      context,
                      'Ingredient removed',
                      undo: () {
                        if (mounted) {
                          setState(
                            () => _ingredients.insert(
                              index.clamp(0, _ingredients.length),
                              ingredient,
                            ),
                          );
                        }
                      },
                    );
                  }
                },
          child: const Text('Remove ingredient'),
        ),
      TextField(
        controller: _steps,
        minLines: 2,
        maxLines: 6,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(labelText: 'Preparation notes'),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: const Text('Save recipe'),
      ),
    ],
  );
}

class _RecipeIngredientForm extends StatefulWidget {
  const _RecipeIngredientForm({this.source, this.original});
  final SavedFood? source;
  final RecipeIngredient? original;
  @override
  State<_RecipeIngredientForm> createState() => _RecipeIngredientFormState();
}

class _RecipeIngredientFormState extends State<_RecipeIngredientForm> {
  FoodInput? get _linked =>
      widget.source?.food ??
      (widget.original?.foodVersionId == null ? null : widget.original?.food);
  late final _label = TextEditingController(
    text: widget.original?.food.name ?? _linked?.name,
  );
  late final _amount = TextEditingController(
    text: widget.original?.portion.amount.toString(),
  );
  late PortionUnit _unit =
      widget.original?.portion.unit ?? _linked?.basis.unit ?? PortionUnit.grams;
  late GroceryCategory _category =
      widget.original?.category ?? GroceryCategory.other;

  @override
  void dispose() {
    _label.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _confirm() {
    final amount = parseDecimal(_amount.text);
    if (amount == null || amount <= 0 || _label.text.trim().isEmpty) {
      _notice(context, 'Enter an ingredient name and a positive amount.');
      return;
    }
    final portion = Portion(amount, _unit);
    final food = _linked;
    final source = food == null
        ? RecipeIngredient.manual(_label.text.trim(), portion, _category)
        : RecipeIngredient(
            food: food,
            portion: portion,
            foodVersionId:
                widget.source?.versionId ?? widget.original?.foodVersionId,
            category: _category,
          );
    Navigator.pop(context, source);
  }

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      _Heading(
        widget.original == null ? 'Add ingredient' : 'Edit ingredient',
        kicker: 'Recipe',
        back: true,
      ),
      if (_linked == null)
        _plainField(_label, 'Ingredient name')
      else
        _Tile(
          title: _linked!.name,
          subtitle: _linked!.basis.label,
          icon: Icons.receipt_long_outlined,
        ),
      _decimalField(_amount, 'Ingredient amount', unit: _unit.label),
      _Tile(
        title: 'Unit',
        subtitle: _unit.label,
        onTap: () async {
          final unit = await _sheetChoice(
            context,
            'Ingredient unit',
            _linked?.supportedUnits ?? PortionUnit.values,
            (unit) => unit.label,
          );
          if (unit != null && unit != _unit && mounted) {
            setState(() {
              _unit = unit;
              _amount.clear();
            });
          }
        },
      ),
      _Tile(
        title: 'Grocery section',
        subtitle: _category.label,
        onTap: () async {
          final category = await _sheetChoice(
            context,
            'Grocery section',
            GroceryCategory.values,
            (value) => value.label,
          );
          if (category != null && mounted) setState(() => _category = category);
        },
      ),
      FilledButton(onPressed: _confirm, child: const Text('Use ingredient')),
    ],
  );
}

double? _optionalDecimal(String raw, String field) {
  if (raw.trim().isEmpty) return null;
  final amount = parseDecimal(raw);
  if (amount == null || amount <= 0) {
    throw RuleViolation('Enter a positive $field.');
  }
  return amount;
}
