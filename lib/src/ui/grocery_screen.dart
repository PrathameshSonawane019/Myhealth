part of 'app.dart';

class _ShoppingCard extends StatelessWidget {
  const _ShoppingCard({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Material(
    color: _white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(15),
      side: const BorderSide(color: _border),
    ),
    child: Padding(
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _spaced(children, 6),
      ),
    ),
  );
}

class _GroceryScreen extends StatefulWidget {
  const _GroceryScreen({
    required this.day,
    this.preview,
    this.previewRevision = 0,
  });
  final String day;
  final Map<MealSlot, MealSuggestion>? preview;
  final int previewRevision;
  @override
  State<_GroceryScreen> createState() => _GroceryScreenState();
}

class _GroceryScreenState extends State<_GroceryScreen> {
  late Map<MealSlot, MealSuggestion>? _preview = widget.preview;
  bool _saving = false;

  Future<void> _apply(Map<MealSlot, MealSuggestion> preview) async {
    if (_saving) return;
    final store = _AppScope.read(context);
    setState(() => _saving = true);
    final id = await _attempt(
      context,
      () => store.applyMealPlan(
        store.newId(),
        widget.day,
        widget.previewRevision,
        preview,
      ),
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (id != null) _preview = null;
    });
    if (id != null) _notice(context, 'Meal plan saved');
  }

  @override
  Widget build(BuildContext context) => _Data(
    query: ('grocery list', widget.day),
    load: (store) => store.groceryList(widget.day),
    builder: (context, list) {
      final needed = list.open
          .where((row) => row.state == GroceryState.needed)
          .toList();
      final unsure = list.open
          .where((row) => row.state == GroceryState.check)
          .toList();
      final preview = _preview;
      return _Page(
        children: [
          _Heading('Grocery list', kicker: _date(widget.day), back: true),
          if (preview != null) ...[
            const _Section('Meal plan preview'),
            for (final entry in preview.entries)
              _Tile(
                title: '${entry.key.label} · ${entry.value.name}',
                subtitle: entry.value.ingredients
                    .map((item) => '${item.label} (${item.quantity})')
                    .join(' · '),
                icon: Icons.restaurant_outlined,
              ),
            FilledButton(
              onPressed: _saving ? null : () => _apply(preview),
              child: const Text('Use plan'),
            ),
          ],
          if (needed.isNotEmpty) ...[
            const _Section('To buy'),
            for (final category in GroceryCategory.values.where(
              (category) => needed.any((row) => row.need.category == category),
            )) ...[
              _Section(category.label),
              for (final row in needed.where(
                (row) => row.need.category == category,
              ))
                _GroceryCard(day: widget.day, row: row),
            ],
          ],
          if (unsure.isNotEmpty) ...[
            const _Section('Check pantry'),
            for (final row in unsure) _GroceryCard(day: widget.day, row: row),
          ],
          if (list.checked.isNotEmpty) ...[
            const _Section('Checked items'),
            for (final row in list.checked)
              _Tile(
                title: row.need.label,
                subtitle: '${_grocerySubtitle(row)} · ${row.state.label}',
                icon: Icons.check,
                onTap: () => _push(
                  context,
                  _GroceryItemForm(day: widget.day, row: row),
                  '/food/groceries/${row.id}',
                ),
              ),
          ],
          if (preview == null && list.open.isEmpty && list.checked.isEmpty)
            const _Note(
              'Use a meal plan to add its ingredients, or add a grocery item.',
            ),
          OutlinedButton(
            onPressed: () => _push(
              context,
              _GroceryItemForm(day: widget.day),
              '/food/groceries/new',
            ),
            child: const Text('Add item'),
          ),
        ],
      );
    },
  );
}

String _grocerySubtitle(GroceryRow row) => [
  row.need.quantity,
  if (row.meals.isNotEmpty) row.meals.map((slot) => slot.label).join(', '),
  if (row.manual) 'Added manually',
].join(' · ');

class _GroceryCard extends StatelessWidget {
  const _GroceryCard({required this.day, required this.row});
  final GroceryRow row;
  final String day;

  @override
  Widget build(BuildContext context) => _ShoppingCard(
    children: [
      InkWell(
        onTap: () => _push(
          context,
          _GroceryItemForm(day: day, row: row),
          '/food/groceries/item',
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(
                row.need.label,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              Text(
                _grocerySubtitle(row),
                style: const TextStyle(color: _muted),
              ),
            ],
          ),
        ),
      ),
      _ButtonRow([
        OutlinedButton(
          onPressed: () => _markGrocery(context, day, row, GroceryState.have),
          child: const Text('Have it'),
        ),
        FilledButton(
          onPressed: () => _markGrocery(
            context,
            day,
            row,
            row.state == GroceryState.check
                ? GroceryState.needed
                : GroceryState.bought,
          ),
          child: Text(row.state == GroceryState.check ? 'Need it' : 'Bought'),
        ),
      ]),
    ],
  );
}

Future<bool> _markGrocery(
  BuildContext context,
  String day,
  GroceryRow item,
  GroceryState status,
) => _groceryChange(
  context,
  day,
  '${item.need.label} · ${status.label}',
  (store, op) => store.markGrocery(op, day, item, status),
);

Future<bool> _groceryChange(
  BuildContext context,
  String day,
  String message,
  Future<String> Function(LocalStore, String) action,
) async {
  final store = _AppScope.read(context);
  final messenger = ScaffoldMessenger.of(context);
  final id = store.newId();
  final undo = store.newId();
  final saved = await _attempt(context, () => action(store, id));
  if (saved == null) return false;
  if (messenger.mounted) {
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(message),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              try {
                await store.undoGrocery(undo, day, id);
              } catch (_) {
                if (messenger.mounted) {
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('This grocery change could not be undone.'),
                    ),
                  );
                }
              }
            },
          ),
        ),
      );
  }
  return true;
}

class _GroceryItemForm extends StatefulWidget {
  const _GroceryItemForm({required this.day, this.row});
  final String day;
  final GroceryRow? row;
  @override
  State<_GroceryItemForm> createState() => _GroceryItemFormState();
}

class _GroceryItemFormState extends State<_GroceryItemForm> {
  late final _name = TextEditingController(text: widget.row?.need.label);
  late final _amount = TextEditingController(
    text: widget.row?.need.amount?.toString(),
  );
  late PortionUnit _unit = widget.row?.need.unit ?? PortionUnit.pieces;
  late GroceryCategory _category =
      widget.row?.need.category ?? GroceryCategory.other;
  bool _busy = false;
  bool get _manual => widget.row?.manual ?? true;

  @override
  void dispose() {
    _name.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _write(
    String label,
    Future<String> Function(LocalStore, String) action,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    final ok = await _groceryChange(context, widget.day, label, action);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    double? quantity;
    try {
      quantity = _optionalDecimal(_amount.text, 'item quantity');
    } on RuleViolation catch (error) {
      _notice(context, error.message);
      return;
    }
    final before = widget.row;
    final item = IngredientNeed(_name.text.trim(), _unit, quantity, _category);
    await _write(
      before == null ? 'Grocery item added' : 'Grocery item updated',
      (store, op) => before == null
          ? store.addGrocery(op, widget.day, item)
          : store.editGrocery(op, widget.day, before, item),
    );
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.row;
    return _Page(
      children: [
        _Heading(
          item == null ? 'Add item' : 'Grocery item',
          kicker: 'Grocery list',
          back: true,
        ),
        if (_manual)
          _plainField(_name, 'Item name')
        else
          _Tile(
            title: item!.need.label,
            subtitle: _grocerySubtitle(item),
            icon: Icons.shopping_basket_outlined,
          ),
        _decimalField(_amount, 'Quantity (optional)', unit: _unit.label),
        if (_manual) ...[
          _Tile(
            title: 'Unit',
            subtitle: _unit.label,
            onTap: () async {
              final unit = await _sheetChoice(
                context,
                'Shopping unit',
                PortionUnit.values,
                (value) => value.label,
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
              final section = await _sheetChoice(
                context,
                'Grocery section',
                GroceryCategory.values,
                (value) => value.label,
              );
              if (section != null && mounted) {
                setState(() => _category = section);
              }
            },
          ),
        ],
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(item == null ? 'Add to list' : 'Save quantity'),
        ),
        if (item?.state.checked == true)
          OutlinedButton(
            onPressed: _busy
                ? null
                : () => _write(
                    'Returned to list',
                    (store, op) => item!.manual
                        ? store.markGrocery(
                            op,
                            widget.day,
                            item,
                            GroceryState.needed,
                          )
                        : store.removeGrocery(op, widget.day, item),
                  ),
            child: const Text('Return to list'),
          ),
        if (item != null)
          TextButton(
            onPressed: _busy
                ? null
                : () => _write(
                    'Grocery item removed',
                    (store, op) => store.removeGrocery(op, widget.day, item),
                  ),
            child: const Text('Remove item'),
          ),
      ],
    );
  }
}
