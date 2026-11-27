import 'food.dart';
import 'recipes.dart';
import 'shopping.dart';

const _one = Portion(1, PortionUnit.serving);
const _g = PortionUnit.grams,
    _piece = PortionUnit.pieces,
    _ml = PortionUnit.millilitres;
const _produce = GroceryCategory.produce, _pantry = GroceryCategory.pantry;
const _bakery = GroceryCategory.bakery, _chilled = GroceryCategory.chilled;

// Pantry templates supply prep steps and shopping amounts. Labels or saved
// recipe ingredients supply nutrition when the user confirms a meal.
const mealCatalog = {
  MealSlot.breakfast: [
    MealSuggestion(
      id: 'apple-oats',
      name: 'Apple and oat bowl',
      prepMinutes: 6,
      portion: _one,
      instructions:
          'Warm the oats in oat drink until soft. Dice the apple and fold it in.',
      ingredients: [
        IngredientNeed('Rolled oats', _g, 50, _pantry),
        IngredientNeed('Apple', _piece, 1, _produce),
        IngredientNeed('Oat drink', _ml, 180, _pantry),
      ],
    ),
    MealSuggestion(
      id: 'banana-toast',
      name: 'Banana and peanut toast',
      prepMinutes: 5,
      portion: _one,
      instructions:
          'Toast the bread, spread peanut butter on it, and add sliced banana.',
      ingredients: [
        IngredientNeed('Wholegrain bread', _g, 75, _bakery),
        IngredientNeed('Banana', _piece, 1, _produce),
        IngredientNeed('Peanut butter', _g, 20, _pantry),
      ],
    ),
    MealSuggestion(
      id: 'tomato-beans',
      name: 'Tomato beans on toast',
      prepMinutes: 16,
      portion: _one,
      instructions:
          'Simmer diced tomato with drained canned beans. Spoon over toasted bread.',
      ingredients: [
        IngredientNeed('Wholegrain bread', _g, 75, _bakery),
        IngredientNeed('White beans, drained', _g, 130, _pantry),
        IngredientNeed('Tomato', _piece, 1, _produce),
      ],
    ),
  ],
  MealSlot.lunch: [
    MealSuggestion(
      id: 'chickpea-couscous',
      name: 'Chickpea and lemon couscous',
      prepMinutes: 12,
      portion: _one,
      instructions:
          'Prepare couscous as directed. Mix with drained chickpeas and a squeeze of lemon.',
      ingredients: [
        IngredientNeed('Couscous', _g, 65, _pantry),
        IngredientNeed('Chickpeas, drained', _g, 130, _pantry),
        IngredientNeed('Lemon', _piece, .5, _produce),
      ],
    ),
    MealSuggestion(
      id: 'hummus-carrot-wrap',
      name: 'Hummus and carrot wrap',
      prepMinutes: 8,
      portion: _one,
      instructions:
          'Spread hummus on the wrap. Grate the carrot and roll it up with the greens.',
      ingredients: [
        IngredientNeed('Wholegrain wrap', _piece, 1, _bakery),
        IngredientNeed('Hummus', _g, 70, _chilled),
        IngredientNeed('Carrot', _piece, 1, _produce),
        IngredientNeed('Baby spinach', _g, 30, _produce),
      ],
    ),
    MealSuggestion(
      id: 'spinach-lentil-soup',
      name: 'Spinach and lentil soup',
      prepMinutes: 28,
      portion: _one,
      instructions:
          'Simmer lentils and chopped carrot in vegetable stock until tender. Stir in the spinach.',
      ingredients: [
        IngredientNeed('Red lentils', _g, 75, _pantry),
        IngredientNeed('Carrot', _piece, 1, _produce),
        IngredientNeed('Baby spinach', _g, 45, _produce),
        IngredientNeed('Vegetable stock', _ml, 350, _pantry),
      ],
    ),
  ],
  MealSlot.dinner: [
    MealSuggestion(
      id: 'white-bean-rice',
      name: 'White beans and spinach rice',
      prepMinutes: 12,
      portion: _one,
      instructions:
          'Heat cooked rice as directed. Warm the drained beans and spinach in a pan and serve together.',
      ingredients: [
        IngredientNeed('Cooked rice', _g, 160, _pantry),
        IngredientNeed('White beans, drained', _g, 150, _pantry),
        IngredientNeed('Baby spinach', _g, 60, _produce),
      ],
    ),
    MealSuggestion(
      id: 'tofu-cabbage',
      name: 'Tofu and cabbage noodles',
      prepMinutes: 22,
      portion: _one,
      instructions:
          'Cook the noodles according to the package. Pan-sear tofu and thinly sliced cabbage and toss with the noodles.',
      ingredients: [
        IngredientNeed('Firm tofu', _g, 150, _chilled),
        IngredientNeed('Cabbage', _g, 130, _produce),
        IngredientNeed('Rice noodles', _g, 75, _pantry),
      ],
    ),
    MealSuggestion(
      id: 'potato-chickpea-tray',
      name: 'Potato and chickpea tray',
      prepMinutes: 35,
      portion: _one,
      instructions:
          'Roast chopped potatoes until tender. Add drained chickpeas near the end and finish with lemon.',
      ingredients: [
        IngredientNeed('Potatoes', _g, 260, _produce),
        IngredientNeed('Chickpeas, drained', _g, 140, _pantry),
        IngredientNeed('Lemon', _piece, .5, _produce),
      ],
    ),
  ],
};
