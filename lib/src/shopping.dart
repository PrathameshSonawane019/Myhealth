import 'dart:convert';

import 'domain.dart';
import 'food.dart';
import 'recipes.dart';

enum MealPlanningStyle {
  quick('Quick meals'),
  pantry('Use what I have'),
  cook('Cook something');

  const MealPlanningStyle(this.label);
  final String label;
}

String groceryKey(String label) =>
    label.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

class IngredientNeed {
  const IngredientNeed(this.label, this.unit, this.amount, this.category);
  final String label;
  final PortionUnit unit;
  final double? amount;
  final GroceryCategory category;
  String get key => groceryKey(label);
  String get quantity =>
      amount == null ? 'Amount unknown' : Portion(amount!, unit).label;

  void validate() {
    if (key.isEmpty || (amount != null && !Portion(amount!, unit).valid)) {
      throw const RuleViolation(
        'Enter a name and a valid amount for the ingredient.',
      );
    }
  }

  Map<String, Object?> get fields => {
    'label': label,
    'unit': unit.name,
    'amount': amount,
    'category': category.name,
  };

  factory IngredientNeed.fromFields(Map<String, dynamic> fields) =>
      IngredientNeed(
        fields['label'] as String,
        PortionUnit.values.byName(fields['unit'] as String),
        (fields['amount'] as num?)?.toDouble(),
        GroceryCategory.values.byName(fields['category'] as String),
      );
}

class MealSuggestion {
  const MealSuggestion({
    required this.id,
    required this.name,
    required this.ingredients,
    required this.instructions,
    this.prepMinutes,
    this.portion,
    this.recipeVersionId,
  });

  final String id, name, instructions;
  final int? prepMinutes;
  final Portion? portion;
  final List<IngredientNeed> ingredients;
  final String? recipeVersionId;

  factory MealSuggestion.fromRecipe(SavedRecipe recipe) {
    final input = recipe.input;
    final divisor = input.servings ?? 1;
    return MealSuggestion(
      id: recipe.versionId,
      name: input.name,
      recipeVersionId: recipe.versionId,
      prepMinutes: input.prepMinutes,
      instructions: input.instructions,
      portion: input.servings == null
          ? null
          : const Portion(1, PortionUnit.serving),
      ingredients: [
        for (final item in input.ingredients)
          IngredientNeed(
            item.food.name,
            item.portion.unit,
            item.portion.amount / divisor,
            item.category,
          ),
      ],
    );
  }

  void validate() {
    if (id.isEmpty ||
        name.trim().isEmpty ||
        ingredients.isEmpty ||
        (prepMinutes != null && prepMinutes! <= 0) ||
        (portion != null && !portion!.valid)) {
      throw const RuleViolation('Choose a meal with a name and ingredients.');
    }
    for (final ingredient in ingredients) {
      ingredient.validate();
    }
  }

  String toStorage() => jsonEncode({
    'id': id,
    'name': name,
    'instructions': instructions,
    'prepMinutes': prepMinutes,
    'recipeVersionId': recipeVersionId,
    'amount': portion?.amount,
    'unit': portion?.unit.name,
    'ingredients': [for (final item in ingredients) item.fields],
  });

  factory MealSuggestion.fromStorage(String raw) {
    final values = jsonDecode(raw) as Map<String, dynamic>;
    final amount = (values['amount'] as num?)?.toDouble();
    return MealSuggestion(
      id: values['id'] as String,
      name: values['name'] as String,
      instructions: values['instructions'] as String,
      prepMinutes: values['prepMinutes'] as int?,
      recipeVersionId: values['recipeVersionId'] as String?,
      portion: amount == null
          ? null
          : Portion(
              amount,
              PortionUnit.values.byName(values['unit'] as String),
            ),
      ingredients: [
        for (final ingredient in values['ingredients'] as List<dynamic>)
          IngredientNeed.fromFields(ingredient as Map<String, dynamic>),
      ],
    );
  }
}

const mainMealSlots = [MealSlot.breakfast, MealSlot.lunch, MealSlot.dinner];

class MealPlan {
  const MealPlan(this.revision, this.meals);
  final int revision;
  final Map<MealSlot, MealSuggestion> meals;
}

enum GroceryState {
  check('Check pantry'),
  needed('To buy'),
  bought('Bought'),
  have('Have it');

  const GroceryState(this.label);
  final String label;
  bool get checked => this == bought || this == have;
}

class GroceryRow {
  const GroceryRow({
    required this.need,
    required this.state,
    this.id,
    this.manual = false,
    this.lastOperation,
    this.meals = const {},
    this.originalAmount,
    this.requirementKey,
  });
  final String? id, lastOperation, requirementKey;
  final IngredientNeed need;
  final GroceryState state;
  final bool manual;
  final Set<MealSlot> meals;
  final double? originalAmount;
  (String, PortionUnit) get identity => (need.key, need.unit);
}

class GroceryList {
  const GroceryList(this.planRevision, this.open, this.checked);
  final int planRevision;
  final List<GroceryRow> open, checked;

  GroceryState availability(IngredientNeed ingredient) {
    final identity = (ingredient.key, ingredient.unit);
    final supplied = checked.where((row) => row.identity == identity);
    final covered = supplied.fold(
      0.0,
      (sum, row) => sum + (row.need.amount ?? 0),
    );
    if (ingredient.amount != null && covered + 0.000001 >= ingredient.amount!) {
      return GroceryState.have;
    }
    return open.any(
          (row) => row.identity == identity && row.state == GroceryState.needed,
        )
        ? GroceryState.needed
        : GroceryState.check;
  }
}

class PantryStatus {
  const PantryStatus(this.state, {this.lastSeen});
  final GroceryState state;
  final DateTime? lastSeen;
}
