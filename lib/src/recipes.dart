import 'domain.dart';
import 'food.dart';

enum GroceryCategory {
  produce('Produce'),
  chilled('Chilled'),
  pantry('Pantry'),
  bakery('Bakery'),
  frozen('Frozen'),
  other('Other');

  const GroceryCategory(this.label);
  final String label;
}

class SavedFood {
  const SavedFood({
    required this.id,
    required this.versionId,
    required this.food,
    required this.favorite,
    this.lastPortion,
    this.recipeId,
  });

  final String id, versionId;
  final FoodInput food;
  final bool favorite;
  final Portion? lastPortion;
  final String? recipeId;

  MealDraft draft(
    String operation,
    String day,
    MealSlot slot, {
    bool libraryOnly = false,
  }) {
    final supported = food.supportedUnits.contains(lastPortion?.unit);
    return MealDraft(
      id: operation,
      day: day,
      slot: slot,
      repeatingFoodId: id,
      baseVersionId: versionId,
      libraryOnly: libraryOnly,
      fields: {
        ...food.editorFields(portion: supported ? lastPortion : null),
        if (!libraryOnly && supported) 'lastPortion': lastPortion!.label,
      },
    );
  }
}

class RecipeIngredient {
  const RecipeIngredient({
    required this.food,
    required this.portion,
    this.foodVersionId,
    this.category = GroceryCategory.other,
  });

  factory RecipeIngredient.manual(
    String name,
    Portion portion,
    GroceryCategory category,
  ) => RecipeIngredient(
    food: FoodInput(
      name: name,
      source: FoodSource.manual,
      nutrients: const {},
      basis: FoodBasis.values.firstWhere((basis) => basis.unit == portion.unit),
    ),
    portion: portion,
    category: category,
  );

  final FoodInput food;
  final Portion portion;
  final String? foodVersionId;
  final GroceryCategory category;
}

class RecipeInput {
  const RecipeInput({
    required this.name,
    required this.ingredients,
    this.yieldGrams,
    this.servings,
    this.prepMinutes,
    this.instructions = '',
  });

  final String name, instructions;
  final double? yieldGrams, servings;
  final int? prepMinutes;
  final List<RecipeIngredient> ingredients;
  bool get ready =>
      ingredients.isNotEmpty && (yieldGrams != null || servings != null);

  void validate() {
    if (name.trim().isEmpty) {
      throw const RuleViolation('Enter a recipe name.');
    }
    if ([
          yieldGrams,
          servings,
        ].whereType<double>().any((n) => !n.isFinite || n <= 0) ||
        (prepMinutes != null && prepMinutes! <= 0)) {
      throw const RuleViolation(
        'Enter a positive yield, serving count or preparation time.',
      );
    }
    for (final ingredient in ingredients) {
      if (ingredient.food.name.trim().isEmpty) {
        throw const RuleViolation('Enter a name for each ingredient.');
      }
      ingredient.food.calculate(ingredient.portion);
    }
  }

  RecipeCoverage get coverage {
    final totals = <Nutrient, double>{};
    final counts = <Nutrient, int>{};
    for (final ingredient in ingredients) {
      for (final entry
          in ingredient.food.calculate(ingredient.portion).entries) {
        totals.update(
          entry.key,
          (value) => value + entry.value,
          ifAbsent: () => entry.value,
        );
        counts.update(entry.key, (value) => value + 1, ifAbsent: () => 1);
      }
    }
    return RecipeCoverage(ingredients.length, totals, counts);
  }

  FoodInput toFood() {
    final grams = yieldGrams;
    final count = servings;
    final recipeCoverage = coverage;
    final factor = grams != null
        ? 100 / grams
        : count != null
        ? 1 / count
        : 0.0;
    final estimated = ingredients.any(
      (ingredient) => ingredient.food.source == FoodSource.estimate,
    );
    return FoodInput(
      name: name.trim(),
      source: estimated ? FoodSource.estimate : FoodSource.recipe,
      sourceNote: grams == null
          ? 'Finished recipe · ${count == null ? 'yield pending' : '${amountText(count)} servings'}'
          : 'Finished recipe · ${amountText(grams)} g cooked yield',
      basis: grams == null ? FoodBasis.perServing : FoodBasis.per100g,
      referenceSize: grams != null && count != null ? grams / count : null,
      referenceUnit: grams != null && count != null
          ? PortionUnit.serving
          : null,
      nutrients: {
        if (ready)
          for (final item in recipeCoverage.totals.entries)
            if (recipeCoverage.known[item.key] == recipeCoverage.ingredients)
              item.key: item.value * factor,
      },
    );
  }
}

class RecipeCoverage {
  const RecipeCoverage(this.ingredients, this.totals, this.known);
  final int ingredients;
  final Map<Nutrient, double> totals;
  final Map<Nutrient, int> known;

  Map<String, Object> get snapshot => {
    'ingredients': ingredients,
    'known': {for (final entry in known.entries) entry.key.name: entry.value},
  };
}

class SavedRecipe {
  const SavedRecipe({
    required this.id,
    required this.versionId,
    required this.version,
    required this.savedFood,
    required this.input,
  });
  final String id, versionId;
  final int version;
  final SavedFood savedFood;
  final RecipeInput input;

  MealDraft draft(String operation, String day, MealSlot slot) {
    final foodDraft = savedFood.draft(operation, day, slot);
    return MealDraft(
      id: operation,
      day: day,
      slot: slot,
      recipeVersionId: versionId,
      repeatingFoodId: savedFood.id,
      baseVersionId: savedFood.versionId,
      fields: foodDraft.fields,
    );
  }
}
