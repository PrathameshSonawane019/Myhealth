part of 'app.dart';

void _openSuggestions(BuildContext context) => _Tabs.of(
  context,
).open(1, const _MealSuggestionsScreen(), '/food/suggestions');

void _openGroceries(BuildContext context, String day) =>
    _Tabs.of(context).open(1, _GroceryScreen(day: day), '/food/groceries');

void _openSuggestion(
  BuildContext context,
  String day,
  MealSlot slot,
  MealSuggestion suggestion,
) => _Tabs.of(context).open(
  1,
  _SuggestionDetail(day: day, slot: slot, suggestion: suggestion, saved: true),
  '/food/suggestions/${slot.name}',
);

class _MealSuggestionsScreen extends StatefulWidget {
  const _MealSuggestionsScreen();
  @override
  State<_MealSuggestionsScreen> createState() => _MealSuggestionsScreenState();
}

class _MealSuggestionsScreenState extends State<_MealSuggestionsScreen> {
  _MealPlanChoices _choices = _MealPlanChoices();
  bool _saving = false;

  Future<void> _swap(
    String day,
    MealSlot slot,
    MealSuggestion current,
    List<MealSuggestion> choices,
    MealPlan plan,
  ) async {
    if (_saving) return;
    final alternatives = choices
        .where((candidate) => candidate.id != current.id)
        .toList();
    final replacement = await _sheetChoice(
      context,
      'Swap ${slot.label.toLowerCase()}',
      alternatives,
      (candidate) => '${candidate.name} · ${_prepText(candidate)}',
    );
    if (replacement == null || !mounted) return;
    if (!plan.meals.containsKey(slot)) {
      setState(() => _choices.preview[slot] = replacement);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirm meal swap'),
        content: Text(
          '${slot.label} will be ${replacement.name}. The grocery quantities will update.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Confirm swap'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _apply(day, plan.revision, {slot: replacement});
    }
  }

  Future<void> _apply(
    String day,
    int revision,
    Map<MealSlot, MealSuggestion> changes,
  ) async {
    if (_saving || changes.isEmpty) return;
    final store = _AppScope.read(context);
    setState(() => _saving = true);
    final result = await _attempt(
      context,
      () => store.applyMealPlan(store.newId(), day, revision, changes),
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (result != null) {
        _choices.preview.removeWhere((slot, _) => changes.containsKey(slot));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = _AppScope.watch(context);
    final day = store.clock.today;
    return _Data(
      query: ('meal suggestions', day),
      load: (store) async => (
        plan: await store.mealPlan(day),
        logged: await store.mealsOn(day),
        groceries: await store.groceryList(day),
        recipes: await store.recipes(),
        profile: await store.profile(),
      ),
      builder: (context, data) {
        if (_choices.day != day) _choices = _MealPlanChoices(day: day);
        final diet = groceryKey(data.profile.routine.diet);
        final builtIn = {
          'vegetarian plus eggs',
          'vegetarian',
          'vegan',
        }.contains(diet);
        final recipes = data.recipes
            .where((item) => item.input.ready)
            .map(MealSuggestion.fromRecipe)
            .toList();
        final current = MealSlot.at(store.clock.minuteOfDay);
        final logged = {
          for (final slot in mainMealSlots)
            slot: data.logged.where((entry) => entry.slot == slot).toList(),
        };
        final slots = mainMealSlots.where(
          (slot) =>
              slot.index >= current.index ||
              logged[slot]!.isNotEmpty ||
              data.plan.meals.containsKey(slot),
        );
        final options = {
          for (final slot in slots)
            slot: _rank([
              ...recipes,
              if (builtIn) ...mealCatalog[slot]!,
            ], data.groceries),
        };
        final selected = {
          for (final slot in slots.where((slot) => logged[slot]!.isEmpty))
            slot:
                ?(data.plan.meals[slot] ??
                _choices.preview[slot] ??
                options[slot]!.firstOrNull),
        };
        final pending = {
          for (final entry in selected.entries)
            if (!data.plan.meals.containsKey(entry.key)) entry.key: entry.value,
        };
        return _Page(
          children: [
            _Heading('What to eat today', kicker: _date(day), back: true),
            Wrap(
              spacing: 6,
              runSpacing: 5,
              children: [
                for (final style in MealPlanningStyle.values)
                  _Choice(
                    value: style,
                    label: style.label,
                    selected: _choices.style == style,
                    onTap: (value) => setState(() {
                      _choices.style = value;
                      _choices.preview.clear();
                    }),
                  ),
              ],
            ),
            for (final slot in slots)
              if (logged[slot]!.isNotEmpty)
                _Tile(
                  title: slot.label,
                  subtitle:
                      'Logged · ${logged[slot]!.map((meal) => meal.food.name).join(', ')}',
                  icon: Icons.task_alt,
                  onTap: () => _push(
                    context,
                    _MealGroupScreen(day: day, slot: slot),
                    '/food/meal/${slot.name}',
                  ),
                )
              else if (selected[slot] case final suggestion?)
                _SuggestionCard(
                  slot: slot,
                  suggestion: suggestion,
                  saved: data.plan.meals.containsKey(slot),
                  availability: _availabilitySummary(
                    suggestion,
                    data.groceries,
                  ),
                  open: () => _push(
                    context,
                    _SuggestionDetail(
                      day: day,
                      slot: slot,
                      suggestion: suggestion,
                      saved: data.plan.meals.containsKey(slot),
                    ),
                    '/food/suggestions/${slot.name}',
                  ),
                  swap:
                      options[slot]!.any(
                            (option) => option.id != suggestion.id,
                          ) &&
                          !_saving
                      ? () => _swap(
                          day,
                          slot,
                          suggestion,
                          options[slot]!,
                          data.plan,
                        )
                      : null,
                ),
            if (selected.isEmpty && logged.values.any((list) => list.isEmpty))
              _Tile(
                title: 'Choose a saved recipe',
                subtitle: 'Add ingredients and a finished yield',
                icon: Icons.menu_book_outlined,
                onTap: () => _push(
                  context,
                  _SavedFoodsScreen(day: day, slot: current),
                  '/food/saved',
                ),
              ),
            _ButtonRow([
              FilledButton(
                onPressed: _saving || pending.isEmpty
                    ? null
                    : () => _apply(day, data.plan.revision, pending),
                child: Text(
                  data.plan.revision > 0 && pending.isEmpty
                      ? 'Plan saved'
                      : 'Use plan',
                ),
              ),
              OutlinedButton(
                onPressed: () => _push(
                  context,
                  _GroceryScreen(
                    day: day,
                    preview: pending.isEmpty ? null : pending,
                    previewRevision: data.plan.revision,
                  ),
                  '/food/groceries',
                ),
                child: const Text('Grocery list'),
              ),
            ]),
          ],
        );
      },
    );
  }

  List<MealSuggestion> _rank(
    List<MealSuggestion> candidates,
    GroceryList list,
  ) {
    candidates.sort((a, b) {
      final aTime = a.prepMinutes;
      final bTime = b.prepMinutes;
      final order = switch (_choices.style) {
        MealPlanningStyle.quick => (aTime ?? 9999).compareTo(bTime ?? 9999),
        MealPlanningStyle.cook => (bTime ?? 0).compareTo(aTime ?? 0),
        MealPlanningStyle.pantry => _availabilityScore(
          b,
          list,
        ).compareTo(_availabilityScore(a, list)),
      };
      return order != 0 ? order : a.name.compareTo(b.name);
    });
    return candidates;
  }
}

class _MealPlanChoices {
  _MealPlanChoices({this.day});
  final String? day;
  MealPlanningStyle style = MealPlanningStyle.quick;
  final preview = <MealSlot, MealSuggestion>{};
}

String _prepText(MealSuggestion suggestion) => suggestion.prepMinutes == null
    ? 'Prep time unknown'
    : '${suggestion.prepMinutes} min';

double _availabilityScore(MealSuggestion suggestion, GroceryList list) =>
    suggestion.ingredients
        .where((item) => list.availability(item) == GroceryState.have)
        .length /
    suggestion.ingredients.length;

String _availabilitySummary(MealSuggestion suggestion, GroceryList list) {
  if (_availabilityScore(suggestion, list) == 1) return 'Ingredients confirmed';
  final needed = suggestion.ingredients
      .where((item) => list.availability(item) == GroceryState.needed)
      .firstOrNull;
  return needed == null ? 'Check pantry' : '${needed.label} needed';
}

class _SuggestionCard extends StatelessWidget {
  const _SuggestionCard({
    required this.slot,
    required this.suggestion,
    required this.saved,
    required this.availability,
    required this.open,
    this.swap,
  });
  final MealSlot slot;
  final MealSuggestion suggestion;
  final bool saved;
  final String availability;
  final VoidCallback open;
  final VoidCallback? swap;

  @override
  Widget build(BuildContext context) => _ShoppingCard(
    children: [
      Text(
        saved ? '${slot.label} · Planned' : slot.label,
        style: const TextStyle(color: _green, fontWeight: FontWeight.w700),
      ),
      InkWell(
        onTap: open,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              suggestion.name,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ),
      ),
      Text(
        '${_prepText(suggestion)} · $availability',
        style: const TextStyle(color: _muted),
      ),
      _ButtonRow([
        OutlinedButton(onPressed: open, child: const Text('Details')),
        OutlinedButton(onPressed: swap, child: const Text('Swap')),
      ]),
    ],
  );
}

class _SuggestionDetail extends StatelessWidget {
  const _SuggestionDetail({
    required this.day,
    required this.slot,
    required this.suggestion,
    required this.saved,
  });
  final String day;
  final MealSlot slot;
  final MealSuggestion suggestion;
  final bool saved;

  @override
  Widget build(BuildContext context) => _Data(
    query: ('meal suggestion', suggestion.id, day),
    load: (store) async {
      final list = await store.groceryList(day);
      final recipe = suggestion.recipeVersionId;
      return (
        list: list,
        recipe: recipe == null ? null : await store.recipeVersion(recipe),
        status: [
          for (final ingredient in suggestion.ingredients)
            await store.ingredientStatus(day, ingredient, list),
        ],
      );
    },
    builder: (context, data) {
      final question = data.list.open
          .where(
            (row) =>
                row.state == GroceryState.check && row.meals.contains(slot),
          )
          .firstOrNull;
      final scoped = _AppScope.read(context);
      final recipe = data.recipe;
      final nutrition = recipe == null || suggestion.portion == null
          ? const <Nutrient, double>{}
          : recipe.savedFood.food.calculate(suggestion.portion!);
      final meal = suggestion;
      return _Page(
        children: [
          _Heading(meal.name, kicker: slot.label, back: true),
          _Tile(
            title: _prepText(meal),
            subtitle:
                meal.portion?.label ??
                'Confirm a portion when logging · Groceries cover the batch',
            icon: Icons.timer_outlined,
          ),
          if (nutrition.isNotEmpty)
            _Stats([
              for (final key in [Nutrient.energy, Nutrient.protein])
                _Stat(key.label, key.display(nutrition[key])),
            ])
          else
            const _Note(
              'Nutrition values are unknown for this suggestion. Enter available values when logging.',
            ),
          const _Section('Ingredients'),
          for (final (index, item) in meal.ingredients.indexed)
            _Tile(
              title: item.label,
              subtitle: _ingredientSubtitle(
                item,
                data.status[index],
                scoped.clock,
              ),
            ),
          if (saved && question != null)
            _ShoppingCard(
              children: [
                _Section('Do you have ${question.need.label.toLowerCase()}?'),
                Text(
                  '${question.need.quantity} · ${question.meals.map((item) => item.label).join(', ')}',
                ),
                _ButtonRow([
                  OutlinedButton(
                    onPressed: () =>
                        _markGrocery(context, day, question, GroceryState.have),
                    child: const Text('Have it'),
                  ),
                  OutlinedButton(
                    onPressed: () => _markGrocery(
                      context,
                      day,
                      question,
                      GroceryState.needed,
                    ),
                    child: const Text('Need it'),
                  ),
                ]),
              ],
            ),
          if (meal.instructions.isNotEmpty)
            _Tile(
              title: 'Preparation',
              subtitle: meal.instructions,
              icon: Icons.restaurant_menu,
            ),
          if (saved)
            FilledButton(
              onPressed: () async {
                final draft = await _attempt(context, () async {
                  final id = scoped.newId();
                  if (recipe != null) {
                    final current = await scoped.recipe(recipe.id);
                    if (!current.input.ready) {
                      throw const RuleViolation(
                        'Complete the recipe to log its portion.',
                      );
                    }
                    return current.draft(id, day, slot);
                  }
                  return MealDraft(
                    id: id,
                    day: day,
                    slot: slot,
                    fields: {
                      'name': meal.name,
                      'basis': FoodBasis.perServing.name,
                      if (meal.portion case final amount?) ...{
                        'portion': amount.amount.toString(),
                        'portionUnit': amount.unit.name,
                      },
                    },
                  );
                });
                if (draft != null && context.mounted) {
                  await _openFoodEditor(context, draft, inFood: true);
                }
              },
              child: const Text('Log this meal'),
            ),
          if (saved)
            OutlinedButton(
              onPressed: () => _openGroceries(context, day),
              child: const Text('Grocery list'),
            ),
        ],
      );
    },
  );
}

String _ingredientSubtitle(
  IngredientNeed item,
  PantryStatus status,
  BerlinClock clock,
) =>
    '${item.quantity} · ${status.lastSeen == null ? status.state.label : 'Seen ${_date(clock.dayOf(status.lastSeen!), format: 'd MMM')} · Confirm amount'}';
