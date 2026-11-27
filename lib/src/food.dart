import 'capture.dart';
import 'domain.dart';

enum MealSlot {
  breakfast('Breakfast'),
  lunch('Lunch'),
  dinner('Dinner'),
  snacks('Snacks');

  const MealSlot(this.label);
  final String label;
  static MealSlot at(int minute) => switch (minute) {
    < 660 => breakfast,
    < 1020 => lunch,
    _ => dinner,
  };
}

enum Nutrient {
  energy('Energy', 'kcal'),
  protein('Protein', 'g'),
  fibre('Fibre', 'g'),
  salt('Salt', 'g'),
  carbohydrate('Carbohydrate', 'g'),
  sugars('Sugars', 'g'),
  fat('Fat', 'g'),
  saturates('Saturates', 'g'),
  sodium('Sodium', 'mg');

  const Nutrient(this.label, this.unit);
  final String label;
  final String unit;
  String display(double? value) =>
      value == null ? 'Unknown' : '${amountText(value)} $unit';
}

enum PortionUnit {
  grams('g'),
  millilitres('ml'),
  serving('serving'),
  package('package'),
  pieces('piece');

  const PortionUnit(this.label);
  final String label;
  bool get measured => this == grams || this == millilitres;
}

class Portion {
  const Portion(this.amount, this.unit);
  final double amount;
  final PortionUnit unit;
  bool get valid => amount.isFinite && amount > 0;

  String get label {
    final plural = !unit.measured && amount > 1 ? 's' : '';
    return '${amountText(amount)} ${unit.label}$plural';
  }
}

enum FoodBasis {
  per100g('Per 100 g', PortionUnit.grams, 100),
  per100ml('Per 100 ml', PortionUnit.millilitres, 100),
  perServing('Per serving', PortionUnit.serving, 1),
  perPackage('Per package', PortionUnit.package, 1),
  perPiece('Per piece', PortionUnit.pieces, 1);

  const FoodBasis(this.label, this.unit, this.amount);
  final String label;
  final PortionUnit unit;
  final int amount;
}

enum FoodSource {
  manual('Manual entry'),
  packageLabel('Package label'),
  estimate('Estimated'),
  recipe('Recipe');

  const FoodSource(this.label);
  final String label;
}

class FoodInput {
  const FoodInput({
    required this.name,
    required this.source,
    required this.basis,
    required this.nutrients,
    this.referenceSize,
    this.referenceUnit,
    this.sourceNote = '',
    this.barcode,
  });
  final String name, sourceNote;
  final String? barcode;
  final FoodSource source;
  final FoodBasis basis;
  final Map<Nutrient, double> nutrients;

  // A source-declared size bridges a serving/package and a mass/volume unit.
  final double? referenceSize;
  final PortionUnit? referenceUnit;

  List<PortionUnit> get supportedUnits => [basis.unit, ?referenceUnit];

  Map<String, String> editorFields({Portion? portion}) => {
    'name': name,
    'source': source.name,
    'sourceNote': sourceNote,
    'basis': basis.name,
    'barcode': ?barcode,
    if (portion != null) ...{
      'portion': portion.amount.toString(),
      'portionUnit': portion.unit.name,
    },
    if (referenceSize case final size?) 'referenceSize': size.toString(),
    if (referenceUnit case final unit?) 'referenceUnit': unit.name,
    for (final item in nutrients.entries) item.key.name: item.value.toString(),
  };

  Map<Nutrient, double> calculate(Portion portion) {
    if (!portion.valid) {
      throw const RuleViolation('Confirm a portion greater than zero.');
    }
    final size = referenceSize;
    final unit = referenceUnit;
    if ((size == null) != (unit == null) ||
        (size != null && (!size.isFinite || size <= 0)) ||
        (unit != null && unit.measured == basis.unit.measured)) {
      throw const RuleViolation('Confirm the source size and its unit.');
    }
    final double factor;
    if (portion.unit == basis.unit) {
      factor = portion.amount / basis.amount;
    } else if (size != null && portion.unit == unit) {
      factor = basis.unit.measured
          ? portion.amount * size / basis.amount
          : portion.amount / size;
    } else {
      throw const RuleViolation(
        'Choose a portion unit supported by the source.',
      );
    }
    final result = <Nutrient, double>{};
    for (final entry in nutrients.entries) {
      final calculated = entry.value * factor;
      if (!entry.value.isFinite || entry.value < 0 || !calculated.isFinite) {
        throw const RuleViolation(
          'Enter valid, non-negative nutrition values.',
        );
      }
      result[entry.key] = calculated;
    }
    return result;
  }
}

class MealEntry {
  const MealEntry({
    required this.id,
    required this.foodId,
    required this.foodVersionId,
    required this.day,
    required this.slot,
    required this.at,
    required this.food,
    required this.portion,
    required this.snapshot,
    required this.lastOperation,
    this.recipeVersionId,
    this.capture,
    this.extractionEvidence,
  });
  final String id, foodId, foodVersionId, day;
  final MealSlot slot;
  final DateTime? at;
  final FoodInput food;
  final Portion portion;
  final Map<Nutrient, double> snapshot;
  final String lastOperation;
  final String? recipeVersionId;
  final CaptureInfo? capture;
  final String? extractionEvidence;
}

class DiaryTotals {
  DiaryTotals(Iterable<MealEntry> entries) {
    for (final entry in entries) {
      meals++;
      if (entry.food.source == FoodSource.estimate) estimated++;
      for (final value in entry.snapshot.entries) {
        _totals.update(
          value.key,
          (total) => total + value.value,
          ifAbsent: () => value.value,
        );
        _covered.update(value.key, (count) => count + 1, ifAbsent: () => 1);
      }
    }
  }

  final _totals = <Nutrient, double>{};
  final _covered = <Nutrient, int>{};
  int meals = 0;
  int estimated = 0;
  double? value(Nutrient nutrient) => _totals[nutrient];
  int covered(Nutrient nutrient) => _covered[nutrient] ?? 0;
}

class MealDraft {
  const MealDraft({
    required this.id,
    required this.day,
    required this.slot,
    this.editingId,
    this.repeatingFoodId,
    this.baseVersionId,
    this.originalOperation,
    this.recipeVersionId,
    this.capture,
    this.libraryOnly = false,
    this.fields = const {},
  });
  final String id, day;
  final MealSlot slot;
  final String? editingId, repeatingFoodId, baseVersionId, originalOperation;
  final String? recipeVersionId;
  final CaptureInfo? capture;
  final bool libraryOnly;
  final Map<String, String> fields;

  MealDraft update({
    String? day,
    MealSlot? slot,
    String? foodId,
    String? baseVersion,
    bool clearFoodLink = false,
    CaptureInfo? capture,
    Map<String, String>? fields,
  }) => MealDraft(
    id: id,
    day: day ?? this.day,
    slot: slot ?? this.slot,
    repeatingFoodId: clearFoodLink ? null : foodId ?? repeatingFoodId,
    baseVersionId: clearFoodLink ? null : baseVersion ?? baseVersionId,
    editingId: editingId,
    originalOperation: originalOperation,
    recipeVersionId: recipeVersionId,
    capture: capture ?? this.capture,
    libraryOnly: libraryOnly,
    fields: fields ?? this.fields,
  );

  factory MealDraft.fromEntry({
    required String id,
    required MealEntry entry,
    required String day,
    required MealSlot slot,
    required bool editing,
  }) => MealDraft(
    id: id,
    day: day,
    slot: slot,
    editingId: editing ? entry.id : null,
    repeatingFoodId: entry.foodId,
    baseVersionId: entry.foodVersionId,
    originalOperation: editing ? entry.lastOperation : null,
    recipeVersionId: entry.recipeVersionId,
    capture: editing ? entry.capture : null,
    fields: {
      ...entry.food.editorFields(portion: entry.portion),
      if (!editing) 'lastPortion': entry.portion.label,
    },
  );
}
