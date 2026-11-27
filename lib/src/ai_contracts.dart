import 'dart:convert';

import 'capture.dart';
import 'food.dart';
import 'shopping.dart';

typedef AiJson = Map<String, Object?>;

enum AiAction {
  shorten('shorten_workout'),
  move('propose_reschedule'),
  suggestMeal('suggest_meal'),
  swapMeal('swap_meal');

  const AiAction(this.wire);
  final String wire;
  bool get meal => this == suggestMeal || this == swapMeal;
}

enum CoachIntent { chat, meals, weekly }

enum AiQuality { clear, uncertain, unknown }

enum AiFoodSource { label, manual, estimate }

class AiFailure implements Exception {
  const AiFailure(this.code);
  final String code;
  String get message => switch (code) {
    'not_enrolled' => 'Connect your private AI gateway to use this feature.',
    'unauthorized' || 'invalid_enrollment' =>
      'The gateway did not accept this credential. Check your enrollment.',
    'provider_configuration' =>
      'The gateway needs a valid OpenAI project key with access to the configured model.',
    'gateway_budget' ||
    'provider_limit' => 'The AI request limit was reached. Try again later.',
    'provider_timeout' ||
    'request_timeout' ||
    'timeout' => 'The request timed out. You can try again.',
    'provider_refusal' => 'The coach could not help with that request.',
    'invalid_output' || 'provider_incomplete' =>
      'The AI result could not be verified. Try again or continue locally.',
    'offline' || 'gateway_busy' || 'provider_unavailable' =>
      'The AI service is unavailable. Your local diary is ready.',
    'invalid_url' => 'Enter the HTTPS address of your private gateway.',
    'secure_storage' =>
      'Android could not read or save the gateway credential.',
    'photo' =>
      'This photo could not be cropped. Choose a different area or use manual entry.',
    _ => 'The AI request could not be completed.',
  };
}

AiJson wireMap(Object? value, Set<String> keys) {
  if (value is! Map<String, Object?> ||
      value.length != keys.length ||
      !value.keys.every(keys.contains)) {
    throw const AiFailure('invalid_output');
  }
  return value;
}

String wireText(Object? value, int limit) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.length > limit ||
      value.contains('\u0000')) {
    throw const AiFailure('invalid_output');
  }
  return value;
}

String? _optionalText(Object? value, int limit) =>
    value == null ? null : wireText(value, limit);

int _integer(Object? value, int min, int max) {
  if (value is! int || value < min || value > max) {
    throw const AiFailure('invalid_output');
  }
  return value;
}

double _number(Object? value, double min, double max) {
  if (value is! num || !value.isFinite || value < min || value > max) {
    throw const AiFailure('invalid_output');
  }
  return value.toDouble();
}

List<Object?> _items(Object? value, int limit) {
  if (value is! List<Object?> || value.length > limit) {
    throw const AiFailure('invalid_output');
  }
  return value;
}

T _option<T extends Enum>(List<T> options, Object? value) =>
    options.where((option) => option.name == value).firstOrNull ??
    (throw const AiFailure('invalid_output'));

class CoachMovement {
  const CoachMovement(
    this.id,
    this.revision,
    this.title,
    this.minutes,
    this.start,
  );
  final String id, title;
  final int revision;
  final int? minutes, start;
  AiJson get json => {
    'id': id,
    'revision': revision,
    'title': title,
    'minutes': minutes,
    'start_minute': start,
  };
}

class CoachMeal {
  const CoachMeal(
    this.slot,
    this.suggestion, {
    required this.isSwap,
    required this.groceries,
  });
  final MealSlot slot;
  final MealSuggestion suggestion;
  final bool isSwap;
  final GroceryList groceries;
  String get id => '${slot.name}/${suggestion.id}';
  String get preparation => suggestion.prepMinutes == null
      ? 'Preparation time unknown'
      : '${suggestion.prepMinutes} min prep';
  String get availability {
    final status = suggestion.ingredients.map(groceries.availability).toList();
    final ready = status.where((state) => state == GroceryState.have).length;
    final needed = status.where((state) => state == GroceryState.needed).length;
    return '$ready of ${status.length} ingredients confirmed · $needed marked to buy';
  }

  AiJson get json => {
    'id': id,
    'slot': slot.name,
    'name': suggestion.name,
    'prep_minutes': suggestion.prepMinutes,
    'is_swap': isSwap,
  };
}

class CoachScope {
  const CoachScope({
    required this.day,
    required this.minute,
    required this.evidence,
    required this.actions,
    required this.mealRevision,
    required this.meals,
    this.diet,
    this.movement,
    this.history = const [],
  });
  final String day;
  final int minute, mealRevision;
  final String? diet;
  final CoachMovement? movement;
  final Map<String, String> evidence;
  final Set<AiAction> actions;
  final List<CoachMeal> meals;
  final List<AiJson> history;
  AiJson get json => {
    'day': day,
    'now_minute': minute,
    'diet': diet,
    'meal_revision': mealRevision,
    'allowed_actions': [for (final action in actions) action.wire],
    'movement': movement?.json,
    'meals': [for (final meal in meals) meal.json],
    'evidence': evidenceJson(evidence),
    'history': history,
  };
}

List<AiJson> evidenceJson(Map<String, String> evidence) => [
  for (final item in evidence.entries) {'id': item.key, 'summary': item.value},
];

class CoachProposal {
  const CoachProposal(
    this.action,
    this.target,
    this.revision,
    this.reason, {
    this.duration,
    this.start,
    this.slot,
  });
  final AiAction action;
  final String target, reason;
  final int revision;
  final int? duration, start;
  final MealSlot? slot;

  AiJson get json => {
    'type': action.wire,
    'target_id': target,
    'reason': reason,
    'plan_revision': revision,
    'parameters': {
      'duration_minutes': duration,
      'start_minute': start,
      'meal_slot': slot?.name,
    },
  };

  factory CoachProposal.fromJson(Object? value) {
    final data = wireMap(value, {
      'type',
      'target_id',
      'reason',
      'plan_revision',
      'parameters',
    });
    final params = wireMap(data['parameters'], {
      'duration_minutes',
      'start_minute',
      'meal_slot',
    });
    final type = AiAction.values
        .where((action) => action.wire == data['type'])
        .firstOrNull;
    if (type == null) throw const AiFailure('invalid_output');
    final duration = params['duration_minutes'];
    final start = params['start_minute'];
    final slot = params['meal_slot'];
    final valid = switch (type) {
      AiAction.shorten => duration != null && start == null && slot == null,
      AiAction.move => duration == null && start != null && slot == null,
      AiAction.suggestMeal ||
      AiAction.swapMeal => duration == null && start == null && slot != null,
    };
    if (!valid) throw const AiFailure('invalid_output');
    return CoachProposal(
      type,
      wireText(data['target_id'], 100),
      _integer(data['plan_revision'], 0, 1000000),
      wireText(data['reason'], 200),
      duration: duration == null ? null : _integer(duration, 1, 1439),
      start: start == null ? null : _integer(start, 0, 1439),
      slot: slot == null ? null : _option(mainMealSlots, slot),
    );
  }

  bool validFor(CoachScope scope) {
    if (!scope.actions.contains(action)) return false;
    if (action.meal) {
      return revision == scope.mealRevision &&
          scope.meals.any(
            (item) =>
                item.id == target &&
                item.slot == slot &&
                item.isSwap == (action == AiAction.swapMeal),
          );
    }
    final movement = scope.movement;
    if (movement == null ||
        movement.id != target ||
        movement.revision != revision) {
      return false;
    }
    return switch (action) {
      AiAction.shorten => duration! < (movement.minutes ?? 1440),
      AiAction.move =>
        start! > scope.minute &&
            start != movement.start &&
            start! + (movement.minutes ?? 1) <= 1440,
      _ => false,
    };
  }
}

class CoachQuestion {
  const CoachQuestion(this.text, this.choices);
  final String text;
  final List<String> choices;
  AiJson get json => {'text': text, 'choices': choices};
}

class CoachReply {
  const CoachReply(this.text, this.evidence, {this.question, this.proposal});
  final String text;
  final List<String> evidence;
  final CoachQuestion? question;
  final CoachProposal? proposal;

  AiJson get json => {
    'schema_version': 1,
    'display_text': text,
    'evidence_ids': evidence,
    'question': question?.json,
    'proposal': proposal?.json,
  };

  factory CoachReply.fromJson(
    Object? value, {
    CoachScope? scope,
    Set<String>? evidenceIds,
    bool stored = false,
  }) {
    final data = wireMap(value, {
      'schema_version',
      'display_text',
      'evidence_ids',
      'question',
      'proposal',
    });
    _integer(data['schema_version'], 1, 1);
    final references = [
      for (final id in _items(data['evidence_ids'], 8)) wireText(id, 100),
    ];
    final allowed = scope?.evidence.keys.toSet() ?? evidenceIds;
    if (references.toSet().length != references.length ||
        (!stored &&
            !references.every((id) => allowed?.contains(id) ?? false))) {
      throw const AiFailure('invalid_output');
    }
    final proposal = data['proposal'] == null
        ? null
        : CoachProposal.fromJson(data['proposal']);
    if (!stored &&
        proposal != null &&
        (scope == null ||
            !references.contains(proposal.target) ||
            !proposal.validFor(scope))) {
      throw const AiFailure('invalid_output');
    }
    final question = data['question'] == null
        ? null
        : wireMap(data['question'], {'text', 'choices'});
    return CoachReply(
      wireText(data['display_text'], 1200),
      references,
      proposal: proposal,
      question: question == null
          ? null
          : CoachQuestion(wireText(question['text'], 240), [
              for (final choice in _items(question['choices'], 3))
                wireText(choice, 65),
            ]),
    );
  }
}

const _foodBases = {
  'per_100_g': FoodBasis.per100g,
  'per_100_ml': FoodBasis.per100ml,
  'per_serving': FoodBasis.perServing,
  'per_package': FoodBasis.perPackage,
  'per_piece': FoodBasis.perPiece,
  'unknown': null,
};

class ExtractedNutrient {
  const ExtractedNutrient(
    this.key,
    this.amount,
    this.unit,
    this.quality,
    this.raw,
  );
  final Nutrient key;
  final double? amount;
  final String unit;
  final AiQuality quality;
  final String? raw;
  double? get appValue {
    final value = amount;
    if (value == null) return null;
    if (key.unit == unit) return value;
    return switch (unit) {
      'kJ' => value / 4.184,
      'mg' => value / 1000,
      'g' => value * 1000,
      _ => null,
    };
  }
}

class FoodExtraction {
  const FoodExtraction._({
    required this.original,
    required this.name,
    required this.basis,
    required this.source,
    required this.quality,
    required this.nutrients,
    this.rawText,
    this.question,
    this.referenceSize,
    this.referenceUnit,
  });
  final AiJson original;
  final String? name, rawText, question;
  final FoodBasis? basis;
  final AiFoodSource source;
  final AiQuality quality;
  final List<ExtractedNutrient> nutrients;
  final double? referenceSize;
  final PortionUnit? referenceUnit;
  String toStorage() => jsonEncode(original);

  factory FoodExtraction.fromJson(Object? json, {CaptureMode? mode}) {
    final data = wireMap(json, {
      'schema_version',
      'name',
      'basis',
      'source',
      'precision',
      'raw_label',
      'clarification',
      'declared_size',
      'nutrients',
    });
    _integer(data['schema_version'], 1, 1);
    if (!_foodBases.containsKey(data['basis'])) {
      throw const AiFailure('invalid_output');
    }
    final basis = _foodBases[data['basis']];
    final source = _option(AiFoodSource.values, data['source']);
    if (mode == CaptureMode.mealPhoto && source != AiFoodSource.estimate) {
      throw const AiFailure('invalid_output');
    }
    final fields = <ExtractedNutrient>[];
    for (final item in _items(data['nutrients'], Nutrient.values.length)) {
      final value = wireMap(item, {
        'key',
        'amount',
        'unit',
        'source',
        'precision',
        'raw',
      });
      final key = _option(Nutrient.values, value['key']);
      final unit = wireText(value['unit'], 4);
      final allowedUnits = key == Nutrient.energy
          ? const {'kcal', 'kJ'}
          : const {'g', 'mg'};
      final quality = _option(AiQuality.values, value['precision']);
      final amount = value['amount'] == null
          ? null
          : _number(value['amount'], 0, 1000000);
      if (value['source'] != source.name ||
          !allowedUnits.contains(unit) ||
          fields.any((field) => field.key == key) ||
          (amount != null && (quality == AiQuality.unknown || basis == null))) {
        throw const AiFailure('invalid_output');
      }
      fields.add(
        ExtractedNutrient(
          key,
          amount,
          unit,
          quality,
          _optionalText(value['raw'], 160),
        ),
      );
    }
    double? size;
    PortionUnit? bridge;
    if (data['declared_size'] != null) {
      final declared = wireMap(data['declared_size'], {
        'amount',
        'unit',
        'for_unit',
      });
      size = _number(declared['amount'], 0.000001, 100000);
      final unit = switch (declared['unit']) {
        'g' => PortionUnit.grams,
        'ml' => PortionUnit.millilitres,
        _ => throw const AiFailure('invalid_output'),
      };
      final counted = switch (declared['for_unit']) {
        'serving' => PortionUnit.serving,
        'package' => PortionUnit.package,
        'piece' => PortionUnit.pieces,
        _ => throw const AiFailure('invalid_output'),
      };
      if (basis == null ||
          (basis.unit.measured ? basis.unit != unit : basis.unit != counted)) {
        throw const AiFailure('invalid_output');
      }
      bridge = basis.unit.measured ? counted : unit;
    }
    return FoodExtraction._(
      original: data,
      name: _optionalText(data['name'], 120),
      basis: basis,
      source: source,
      quality: _option(AiQuality.values, data['precision']),
      nutrients: fields,
      rawText: _optionalText(data['raw_label'], 1500),
      question: _optionalText(data['clarification'], 240),
      referenceSize: size,
      referenceUnit: bridge,
    );
  }

  Map<String, String> reviewFields(Map<String, String> previous) {
    final sourceType = switch (source) {
      AiFoodSource.label => FoodSource.packageLabel,
      AiFoodSource.manual => FoodSource.manual,
      AiFoodSource.estimate => FoodSource.estimate,
    };
    final previousBasis = previous['needsBasis'] == 'true'
        ? null
        : previous['basis'];
    final preserveNutrients =
        previousBasis != null && previousBasis != basis?.name;
    return {
      'name': ?name,
      'basis': ?(previousBasis ?? basis?.name),
      'source': sourceType.name,
      if (!preserveNutrients) ...{
        if (referenceSize != null)
          'referenceSize': referenceSize!.toStringAsFixed(6),
        'referenceUnit': ?referenceUnit?.name,
        for (final field in nutrients)
          if (field.appValue case final amount?)
            field.key.name: amount.toStringAsFixed(6),
      },
      for (final field in previous.entries)
        if (!{'basis', 'needsBasis', 'source'}.contains(field.key) &&
            field.value.trim().isNotEmpty)
          field.key: field.value,
      'needsBasis': (basis == null && previousBasis == null).toString(),
      'aiReviewed': 'true',
      'stage': 'edit',
    };
  }
}
