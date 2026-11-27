import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transformation/src/ai_contracts.dart';
import 'package:transformation/src/ai_gateway.dart';
import 'package:transformation/src/ai_service.dart';
import 'package:transformation/src/capture.dart';
import 'package:transformation/src/coach_models.dart';
import 'package:transformation/src/database.dart';
import 'package:transformation/src/domain.dart';
import 'package:transformation/src/fixture_gateway.dart';
import 'package:transformation/src/food.dart';
import 'package:transformation/src/meal_catalog.dart';
import 'package:transformation/src/shopping.dart';
import 'package:transformation/src/store.dart';

const _day = '2026-11-30';
final _clock = BerlinClock(now: () => DateTime.utc(2026, 11, 30, 4, 10));
const _routine = Routine(
  gym: 'Test gym',
  diet: 'Vegetarian plus eggs',
  days: {1},
  minutes: 35,
  start: 330,
  focus: TrainingFocus.lower,
);
const _food = FoodInput(
  name: 'Tofu',
  source: FoodSource.manual,
  basis: FoodBasis.perServing,
  nutrients: {Nutrient.energy: 100},
);
const _portion = Portion(1, PortionUnit.serving);

Future<LocalStore> _open() async {
  final store = await LocalStore.connect(
    NativeDatabase.memory(),
    StoreMode.personal,
    clock: _clock,
  );
  addTearDown(store.close);
  await store.confirmRoutine(_routine);
  return store;
}

Future<void> _coach(
  AiService service,
  String id, {
  CoachIntent intent = CoachIntent.chat,
  bool share = true,
}) => service.sendCoach(
  id: id,
  text: 'I have 20 minutes.',
  intent: intent,
  shareDaily: share,
  shareLastTurn: false,
);

AiJson _parsed({
  String basis = 'per_serving',
  String energyUnit = 'kJ',
  double? energy = 418.4,
}) => {
  'schema_version': 1,
  'name': 'Tofu',
  'basis': basis,
  'source': 'manual',
  'precision': 'uncertain',
  'raw_label': '418,4 kJ; protein unreadable',
  'clarification': null,
  'declared_size': null,
  'nutrients': [
    {
      'key': 'energy',
      'amount': energy,
      'unit': energyUnit,
      'source': 'manual',
      'precision': energy == null ? 'unknown' : 'clear',
      'raw': null,
    },
    {
      'key': 'protein',
      'amount': null,
      'unit': 'g',
      'source': 'manual',
      'precision': 'unknown',
      'raw': null,
    },
  ],
};

class _Gateway extends FixtureGateway {
  final calls = <AiJson>[];
  AiFailure? issue;
  AiJson? output;
  AiJson extraction = _parsed();

  @override
  Future<AiJson> coach(AiJson request) async {
    calls.add(request);
    if (issue case final error?) throw error;
    if (output case final value?) return value;
    return super.coach(request);
  }

  @override
  Future<AiJson> food(AiJson request) async {
    calls.add(request);
    if (issue case final error?) throw error;
    return extraction;
  }

  @override
  Future<AiJson> weekly(AiJson request) async {
    calls.add(request);
    return super.weekly(request);
  }
}

void main() {
  test(
    'Phase 2 upgrade retains planned meals, grocery state and capture preferences',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'transformation-phase3-migration-',
      );
      addTearDown(() => folder.delete(recursive: true));
      final file = LocalStore.fileFor(folder, StoreMode.personal);
      final prior = TransformationDatabase.phaseTwo(NativeDatabase(file));
      final meal = mealCatalog[MealSlot.dinner]!.first;
      try {
        for (final statement in [
          "INSERT INTO profiles (id, singleton, mode, display_name, onboarding_step, updated_at) VALUES ('pilot',1,'personal','Pilot',4,1)",
          "INSERT INTO goals (id, profile_id, primary_pct, checkpoint) VALUES ('goal','pilot',20,'2027-05-15')",
          "INSERT INTO routine_preferences (profile_id, gym, diet) VALUES ('pilot','Gym','Vegetarian')",
          "INSERT INTO capture_drafts (id, profile_id, local_date, meal_slot, editable_fields, updated_at, capture_meta) VALUES ('draft','pilot','$_day','dinner','{}',1,'{\"mode\":\"mealPhoto\",\"status\":\"captured\"}')",
          "INSERT INTO capture_preferences (profile_id, last_mode) VALUES ('pilot','mealPhoto')",
          "INSERT INTO meal_plan_days (profile_id, local_date, revision, updated_at, last_operation) VALUES ('pilot','$_day',1,1,'plan')",
          "INSERT INTO planned_meals VALUES ('pilot','$_day','dinner','${meal.toStorage()}')",
          "INSERT INTO grocery_items (id, profile_id, local_date, item_key, label, amount, unit, category, origin, state, last_operation, updated_at) VALUES ('oats','pilot','$_day','oats','Oats',250,'grams','pantry','manual','bought','buy',1)",
        ]) {
          await prior.customStatement(statement);
        }
      } finally {
        await prior.close();
      }
      final store = await LocalStore.open(
        folder,
        StoreMode.personal,
        clock: _clock,
      );
      addTearDown(store.close);
      expect((await store.profile()).name, 'Pilot');
      expect(
        (await store.draft('draft'))!.capture!.mode,
        CaptureMode.mealPhoto,
      );
      expect(await store.captureMode(), CaptureMode.mealPhoto);
      expect((await store.mealPlan(_day)).meals[MealSlot.dinner]!.id, meal.id);
      expect(
        (await store.groceryList(_day)).checked.single.state,
        GroceryState.bought,
      );
      expect((await store.coachComposer()).text, isEmpty);
      await store.saveVoiceLocale('de-DE');
      await store.saveCoachComposer('Entwurf');
      expect(await store.coachComposer(), (text: 'Entwurf', locale: 'de-DE'));
    },
  );

  test(
    'movement change waits for approval, preserves the original plan and applies once',
    () async {
      final store = await _open();
      final original = (await store.ensurePlan(_day))!;
      await _coach(AiService(store, const FixtureGateway()), store.newId());
      final turn = (await store.coachTurns()).single;
      final proposal = turn.proposalId!;
      expect(turn.reply!.evidence, [original.movement!.id]);
      expect((await store.activePlan(_day))!.id, original.id);
      expect(
        (await store.previewCoachProposal(proposal))!.replacement,
        contains('20 min'),
      );
      expect((await store.activePlan(_day))!.revision, original.revision);
      final saves = await Future.wait([
        store.applyCoachProposal(proposal),
        store.applyCoachProposal(proposal),
      ]);
      expect(
        saves.map((save) => save.status),
        everyElement(ProposalStatus.applied),
      );
      final updated = (await store.activePlan(_day))!;
      expect(updated.revision, original.revision + 1);
      expect(updated.movement!.minutes, 20);
      expect(
        (await store.coachTurns()).single.proposalStatus,
        ProposalStatus.applied,
      );
    },
  );

  test(
    'a new symptom invalidates a preview and subsequent advice uses the local rule',
    () async {
      final store = await _open();
      final original = (await store.ensurePlan(_day))!;
      final gateway = _Gateway();
      final service = AiService(store, gateway);
      await _coach(service, store.newId());
      final id = (await store.coachTurns()).single.proposalId!;
      expect(await store.previewCoachProposal(id), isNotNull);
      await store.reportIssue(
        store.newId(),
        const IssueInput(
          area: BodyArea.knee,
          side: BodySide.right,
          trigger: Trigger.unsure,
        ),
      );
      expect((await store.applyCoachProposal(id)).status, ProposalStatus.stale);
      expect((await store.activePlan(_day))!.id, original.id);
      await _coach(service, store.newId(), share: false);
      expect(gateway.calls, hasLength(1));
      final guard = (await store.coachTurns()).last;
      expect(guard.reply!.text, contains('review the movement limit'));
      expect(guard.proposalId, isNull);
    },
  );

  test(
    'meal advice cites prep and listed availability and goes stale when a meal is logged',
    () async {
      final store = await _open();
      final gateway = _Gateway();
      await _coach(
        AiService(store, gateway),
        store.newId(),
        intent: CoachIntent.meals,
      );
      final turn = (await store.coachTurns()).single;
      final reference = turn.reply!.evidence.single;
      final id = turn.proposalId!;
      final preview = (await store.previewCoachProposal(id))!;
      expect(preview.meal!.slot, MealSlot.breakfast);
      expect(turn.evidence[reference], contains('min prep'));
      expect(turn.evidence[reference], contains('ingredients confirmed'));
      expect((gateway.calls.single['scope'] as AiJson)['movement'], isNull);
      expect((await store.mealPlan(_day)).meals, isEmpty);
      await store.recordMeal(
        MealDraft(id: store.newId(), day: _day, slot: MealSlot.breakfast),
        _food,
        _portion,
      );
      expect((await store.applyCoachProposal(id)).status, ProposalStatus.stale);
      expect((await store.mealPlan(_day)).meals, isEmpty);
    },
  );

  test(
    'timed out and invalid turns can retry with new request IDs and only selected context',
    () async {
      final store = await _open();
      final gateway = _Gateway()..issue = const AiFailure('provider_timeout');
      final service = AiService(store, gateway);
      final id = store.newId();
      await store.saveVoiceLocale('de-DE');
      await _coach(service, id, share: false);
      expect((await store.coachTurns()).single.error, 'provider_timeout');
      expect(gateway.calls.single['locale'], 'de-DE');
      final scope = gateway.calls.single['scope']! as AiJson;
      for (final key in ['allowed_actions', 'evidence', 'history', 'meals']) {
        expect(scope[key], isEmpty);
      }
      gateway.issue = null;
      gateway.output = const CoachReply('Made up.', ['invented']).json;
      await _coach(service, id);
      expect((await store.coachTurns()).single.error, 'invalid_output');
      gateway.output = null;
      await _coach(service, id);
      expect((await store.coachTurns()).single.status, CoachStatus.complete);
      expect(
        gateway.calls.map((call) => call['request_id']).toSet(),
        hasLength(3),
      );
    },
  );

  test(
    'extraction retains unknowns, converts declared units, and saves only the confirmed portion',
    () async {
      final store = await _open();
      final gateway = _Gateway();
      final service = AiService(store, gateway);
      final draft = await store.newCapture(_day, MealSlot.lunch);
      await service.extract(draft, text: '418,4 kJ, protein unreadable');
      expect(await store.mealsOn(_day), isEmpty);
      expect(gateway.calls.single['image'], isNull);
      final result = (await store.foodExtraction(draft.id))!;
      final ready = await store.acceptFoodExtraction(draft.id, result.id);
      expect(ready.fields['energy'], '100.000000');
      expect(ready.fields['protein'], isNull);
      expect(ready.fields['portion'], isNull);
      expect(await store.mealsOn(_day), isEmpty);
      final id = await store.recordMeal(
        ready,
        _food,
        const Portion(1.5, PortionUnit.serving),
      );
      final entry = (await store.meal(id))!;
      expect(entry.snapshot, {Nutrient.energy: 150});
      expect(
        jsonDecode(entry.extractionEvidence!)['raw_label'],
        contains('418,4 kJ'),
      );
      expect(await store.foodExtraction(draft.id), isNull);
    },
  );

  test(
    'unsupported units fail cleanly and an unknown basis requires review',
    () async {
      final store = await _open();
      final gateway = _Gateway()..extraction = _parsed(energyUnit: 'g');
      final service = AiService(store, gateway);
      final draft = await store.newCapture(_day, MealSlot.lunch);
      await service.extract(draft, text: 'Nutrition from the label');
      expect((await store.foodExtraction(draft.id))!.error, 'invalid_output');
      expect(await store.acceptedExtraction(draft.id), isNull);
      gateway.extraction = _parsed(basis: 'unknown', energy: null);
      await service.extract(draft, text: 'Nutrition from the label');
      final result = (await store.foodExtraction(draft.id))!;
      final retained = await store.acceptFoodExtraction(draft.id, result.id);
      expect(retained.fields['needsBasis'], 'true');
      expect(retained.fields['energy'], isNull);
      await expectLater(
        store.recordMeal(retained, _food, _portion),
        throwsA(isA<RuleViolation>()),
      );
      expect(await store.mealsOn(_day), isEmpty);
    },
  );

  test(
    'weekly review shares only the displayed facts and leaves plans untouched',
    () async {
      final store = await _open();
      final gateway = _Gateway();
      await store.answerCheckIn(store.newId(), _day, CheckChoice.hungry);
      final week = await store.currentWeekEvidence();
      expect(week.facts.values, contains(contains('1 of 1 days')));
      final plan = (await store.ensurePlan(_day))!;
      await AiService(store, gateway).draftWeek(store.newId(), week);
      final turn = (await store.coachTurns(weekStart: week.start)).single;
      expect(turn.status, CoachStatus.complete);
      expect(turn.proposalId, isNull);
      expect(gateway.calls.single['evidence'], evidenceJson(week.facts));
      expect((await store.activePlan(_day))!.revision, plan.revision);
    },
  );

  test('gateway accepts only a valid HTTPS origin', () {
    expect(
      gatewayOrigin(' https://coach.example:8443/ ').toString(),
      'https://coach.example:8443',
    );
    for (final value in [
      'http://coach.example',
      'https://key@coach.example',
      'https://coach.example/path',
      'https://coach.example?token=123',
    ]) {
      expect(() => gatewayOrigin(value), throwsA(isA<AiFailure>()));
    }
  });
}
