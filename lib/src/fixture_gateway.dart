import 'ai_contracts.dart';
import 'ai_gateway.dart';
import 'food.dart';

class FixtureGateway implements AiGateway {
  const FixtureGateway();
  @override
  Future<AiConnection?> connection() async =>
      const AiConnection('Local development fixture', 'fixture');

  @override
  Future<AiConnection> enroll(String address, String code) async =>
      throw const AiFailure('invalid_enrollment');
  @override
  Future<void> disconnect() async {}

  @override
  Future<AiJson> coach(AiJson request) async {
    final scope = request['scope']! as AiJson;
    final evidence = _references(scope['evidence']);
    final actions = (scope['allowed_actions']! as List)
        .whereType<String>()
        .toSet();
    final movement = scope['movement'] as AiJson?;
    final meals = (scope['meals']! as List).whereType<AiJson>();
    final meal = meals.where((item) => item['is_swap'] == false).firstOrNull;
    if (evidence.isNotEmpty &&
        request['intent'] == 'meals' &&
        meal != null &&
        actions.contains('suggest_meal')) {
      return CoachReply(
        'Review ${meal['name']} for ${meal['slot']}.',
        [meal['id']! as String],
        proposal: CoachProposal(
          AiAction.suggestMeal,
          meal['id']! as String,
          scope['meal_revision']! as int,
          'Use a meal from the current options.',
          slot: MealSlot.values.byName(meal['slot']! as String),
        ),
      ).json;
    }
    if (evidence.isNotEmpty &&
        movement != null &&
        actions.contains('shorten_workout')) {
      final limit = (movement['minutes'] as int?) ?? 35;
      final minutes = (limit - 1).clamp(1, 20);
      return CoachReply(
        'There is a $minutes-minute option for your session.',
        [movement['id']! as String],
        proposal: CoachProposal(
          AiAction.shorten,
          movement['id']! as String,
          movement['revision']! as int,
          'Use the available time.',
          duration: minutes,
        ),
      ).json;
    }
    return CoachReply(
      'Choose one action that fits your day. You can review your saved plan.',
      evidence,
    ).json;
  }

  @override
  Future<AiJson> food(AiJson request) async {
    final estimate =
        request['mode'] == 'meal_photo' || request['mode'] == 'text';
    final source = estimate ? 'estimate' : 'label';
    return {
      'schema_version': 1,
      'name': estimate ? 'Sample grain bowl' : 'Sample oat packet',
      'basis': estimate ? 'per_serving' : 'per_100_g',
      'source': source,
      'precision': estimate ? 'uncertain' : 'clear',
      'raw_label': null,
      'clarification': estimate ? 'How much of the serving did you eat?' : null,
      'declared_size': null,
      'nutrients': [
        {
          'key': 'energy',
          'amount': estimate ? 380 : 340,
          'unit': 'kcal',
          'source': source,
          'precision': estimate ? 'uncertain' : 'clear',
          'raw': null,
        },
        {
          'key': 'protein',
          'amount': null,
          'unit': 'g',
          'source': source,
          'precision': 'unknown',
          'raw': null,
        },
      ],
    };
  }

  @override
  Future<AiJson> weekly(AiJson request) async => CoachReply(
    'Review the days with entries and pick one routine to repeat next week.',
    _references(request['evidence']),
  ).json;

  List<String> _references(Object? evidence) => (evidence! as List)
      .whereType<AiJson>()
      .map((value) => value['id']! as String)
      .take(2)
      .toList();
}
