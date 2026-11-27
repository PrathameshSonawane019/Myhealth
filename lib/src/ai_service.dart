import 'dart:convert';
import 'dart:typed_data';

import 'ai_contracts.dart';
import 'ai_gateway.dart';
import 'capture.dart';
import 'coach_models.dart';
import 'food.dart';
import 'store.dart';

class AiService {
  const AiService(this.store, this.gateway);
  final LocalStore store;
  final AiGateway gateway;

  Future<void> sendCoach({
    required String id,
    required String text,
    required CoachIntent intent,
    required bool shareDaily,
    required bool shareLastTurn,
    bool clearComposer = false,
    void Function()? onQueued,
  }) async {
    final local = await store.coachContext(
      shareDaily: true,
      mealOnly: intent == CoachIntent.meals,
      shareLastTurn: shareDaily && shareLastTurn,
      excluding: id,
    );
    final restrictionId = 'movement-limit:${local.scope.day}';
    final restriction = local.scope.evidence[restrictionId];
    final context = shareDaily || restriction != null
        ? local
        : await store.coachContext(
            shareDaily: false,
            shareLastTurn: shareLastTurn,
            excluding: id,
          );
    final scope = context.scope;
    final request = store.newId();
    await store.startCoachTurn(
      id: id,
      attempt: request,
      day: scope.day,
      intent: intent,
      text: text,
      evidence: restriction == null
          ? scope.evidence
          : {restrictionId: restriction},
      clearComposer: clearComposer,
    );
    onQueued?.call();
    try {
      if (restriction != null) {
        await store.finishCoachTurn(
          id,
          request,
          CoachReply(
            'Open your day plan to review the movement limit before changing this session.',
            [restrictionId],
          ),
        );
        return;
      }
      final response = await gateway.coach({
        'schema_version': 1,
        'request_id': request,
        'intent': intent.name,
        'locale': (await store.coachComposer()).locale,
        'text': text,
        'scope': scope.json,
      });
      final reply = CoachReply.fromJson(response, scope: scope);
      await store.finishCoachTurn(id, request, reply, context: context);
    } on AiFailure catch (error) {
      await store.failCoachTurn(id, request, error.code);
    }
  }

  Future<void> draftWeek(String id, WeekEvidence evidence) async {
    final attempt = store.newId();
    await store.startCoachTurn(
      id: id,
      attempt: attempt,
      day: evidence.start,
      intent: CoachIntent.weekly,
      text: '',
      evidence: evidence.facts,
    );
    try {
      final response = await gateway.weekly({
        'schema_version': 1,
        'request_id': attempt,
        'start': evidence.start,
        'end': evidence.end,
        'locale': (await store.coachComposer()).locale,
        'evidence': evidenceJson(evidence.facts),
      });
      final reply = CoachReply.fromJson(
        response,
        evidenceIds: evidence.facts.keys.toSet(),
      );
      await store.finishCoachTurn(id, attempt, reply);
    } on AiFailure catch (error) {
      await store.failCoachTurn(id, attempt, error.code);
    }
  }

  Future<void> extract(
    MealDraft draft, {
    String? text,
    Future<Uint8List> Function()? crop,
    String locale = 'en-GB',
  }) async {
    final attempt = store.newId();
    await store.beginFoodExtraction(draft, attempt, text: text);
    try {
      final image = crop == null ? null : await crop();
      final mode = draft.capture?.mode;
      final response = await gateway.food({
        'schema_version': 1,
        'request_id': attempt,
        'locale': locale,
        'text': text,
        'mode': text != null
            ? 'text'
            : mode == CaptureMode.mealPhoto
            ? 'meal_photo'
            : mode?.name,
        'image': image == null ? null : base64Encode(image),
      });
      await store.finishFoodExtraction(
        draft.id,
        attempt,
        FoodExtraction.fromJson(response, mode: text == null ? mode : null),
      );
    } on AiFailure catch (error) {
      await store.failFoodExtraction(draft.id, attempt, error.code);
    }
  }
}
