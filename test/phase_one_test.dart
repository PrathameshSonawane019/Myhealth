import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transformation/src/domain.dart';
import 'package:transformation/src/food.dart';
import 'package:transformation/src/store.dart';

const _monday = '2026-11-30';
final _morning = DateTime.utc(2026, 11, 30, 4, 10);

const _label = FoodInput(
  name: 'Test yoghurt bowl',
  source: FoodSource.estimate,
  basis: FoodBasis.per100g,
  nutrients: {Nutrient.energy: 150, Nutrient.protein: 10},
);

Future<LocalStore> _store({DateTime Function()? now}) => LocalStore.connect(
  NativeDatabase.memory(),
  StoreMode.personal,
  clock: BerlinClock(now: now ?? () => _morning),
);

void main() {
  test(
    'Berlin uses the DST-length of each day and rejects a skipped wall time',
    () {
      final beforeSpring = BerlinClock(
        now: () => DateTime.utc(2027, 3, 27, 23, 30),
      );
      expect(beforeSpring.today, '2027-03-28');
      expect(beforeSpring.nextMidnight, DateTime.utc(2027, 3, 28, 22));
      expect(
        () => beforeSpring.instantOn('2027-03-28', 150),
        throwsA(isA<RuleViolation>()),
      );
      final beforeWinter = BerlinClock(
        now: () => DateTime.utc(2026, 10, 24, 22, 30),
      );
      expect(beforeWinter.today, '2026-10-25');
      expect(beforeWinter.nextMidnight, DateTime.utc(2026, 10, 25, 23));
    },
  );

  test(
    'morning lead, partial answers, skip, edited answers, and next day',
    () async {
      var now = _morning;
      final store = await _store(now: () => now);
      addTearDown(store.close);
      final clock = store.clock;
      bool leads(CheckIn check) => check.leadsToday(clock.minuteOfDay, 720);
      expect(leads(await store.checkIn(clock.today)), isTrue);

      final bodyTap = store.newId();
      await store.answerCheckIn(bodyTap, clock.today, CheckChoice.tired);
      await store.answerCheckIn(bodyTap, clock.today, CheckChoice.tired);
      var check = await store.checkIn(clock.today);
      expect(check.answers, {CheckField.body: CheckChoice.tired});
      expect(leads(check), isFalse);

      await store.answerCheckIn(
        store.newId(),
        clock.today,
        CheckChoice.stressed,
      );
      await store.answerCheckIn(store.newId(), clock.today, CheckChoice.hungry);
      await store.answerCheckIn(store.newId(), clock.today, CheckChoice.sore);
      check = await store.checkIn(clock.today);
      expect(check.answers, {
        CheckField.body: CheckChoice.sore,
        CheckField.mood: CheckChoice.stressed,
        CheckField.hunger: CheckChoice.hungry,
      });

      now = DateTime.utc(2026, 11, 30, 23, 5);
      expect(clock.today, '2026-12-01');
      expect(leads(await store.checkIn(clock.today)), isTrue);
      await store.dismissCheckIn(store.newId(), clock.today, skipped: true);
      expect((await store.checkIn(clock.today)).answers, isEmpty);
      expect(leads(await store.checkIn(clock.today)), isFalse);
      expect((await store.checkIn(_monday)).answers.length, 3);
      expect(const CheckIn({}, false).leadsToday(720, 720), isFalse);
    },
  );

  test(
    'an active knee blocks a relevant session through Better and clears on Resolved',
    () async {
      final store = await _store();
      addTearDown(store.close);
      await store.confirmRoutine(
        const Routine(
          gym: 'Example gym',
          days: {DateTime.monday},
          minutes: 35,
          start: 320,
          focus: TrainingFocus.lower,
        ),
      );
      final ready = await store.dailyState(_monday);
      expect(ready.decision.review, MovementReview.ready);
      final id = await store.reportIssue(
        store.newId(),
        const IssueInput(
          area: BodyArea.knee,
          side: BodySide.right,
          trigger: Trigger.unsure,
        ),
      );
      final blocked = await store.dailyState(_monday);
      expect(blocked.decision.issue?.id, id);
      expect(blocked.decision.canRecommend, isFalse);
      expect(
        relevantIssue(
          const Movement(
            id: 'upper',
            gym: 'Example',
            focus: TrainingFocus.upper,
            status: ActionStatus.planned,
          ),
          blocked.issues,
        ),
        isNull,
      );
      await expectLater(
        store.revisePlan(
          operation: store.newId(),
          expected: ready.plan!,
          change: PlanChange.shorten,
          shorterMinutes: 20,
          reason: 'Available time',
        ),
        throwsA(isA<RuleViolation>()),
      );
      await store.updateIssue(store.newId(), id, IssueUpdate.better);
      expect((await store.dailyState(_monday)).decision.issue?.id, id);
      await store.updateIssue(store.newId(), id, IssueUpdate.resolved);
      expect((await store.dailyState(_monday)).decision.canRecommend, isTrue);
      expect((await store.issues()).single.active, isFalse);
      expect((await store.issueHistory(id)).map((event) => event.kind), [
        IssueUpdate.reported,
        IssueUpdate.better,
        IssueUpdate.resolved,
      ]);
    },
  );

  test(
    'Plan B needs a current revision and preserves past completion status',
    () async {
      final store = await _store();
      addTearDown(store.close);
      await store.confirmRoutine(
        const Routine(gym: 'Example', days: {1}, minutes: 35),
      );
      final original = (await store.ensurePlan(_monday))!;
      await store.recordMovement(store.newId(), original, ActionStatus.missed);
      await expectLater(
        store.revisePlan(
          operation: store.newId(),
          expected: original,
          change: PlanChange.rest,
          reason: 'Time',
        ),
        throwsA(isA<RuleViolation>()),
      );
      final recorded = (await store.activePlan(_monday))!;
      final op = store.newId();
      final revision = await store.revisePlan(
        operation: op,
        expected: recorded,
        change: PlanChange.move,
        newStart: 420,
        reason: 'Work changed',
      );
      expect(
        await store.revisePlan(
          operation: op,
          expected: recorded,
          change: PlanChange.move,
          newStart: 420,
          reason: 'Work changed',
        ),
        revision,
      );
      final history = await store.planHistory(_monday);
      expect(history.length, 2);
      expect(history[0].movement?.start, 420);
      expect(history[0].reason, 'Work changed');
      expect(history[1].movement?.status, ActionStatus.missed);
    },
  );

  test(
    'portion math preserves basis, decimal commas and unknown nutrients',
    () {
      expect(parseDecimal('180,5'), 180.5);
      expect(parseDecimal('180,5,2'), isNull);
      expect(_label.calculate(const Portion(180, PortionUnit.grams)), {
        Nutrient.energy: 270,
        Nutrient.protein: 18,
      });
      const box = FoodInput(
        name: 'Test box',
        source: FoodSource.packageLabel,
        basis: FoodBasis.perPackage,
        nutrients: {Nutrient.energy: 608, Nutrient.protein: 23.6},
      );
      expect(
        box.calculate(const Portion(.5, PortionUnit.package))[Nutrient.energy],
        304,
      );
      expect(
        () => box.calculate(const Portion(180, PortionUnit.grams)),
        throwsA(isA<RuleViolation>()),
      );
      const definedPack = FoodInput(
        name: 'Test box',
        source: FoodSource.packageLabel,
        basis: FoodBasis.per100g,
        referenceSize: 400,
        referenceUnit: PortionUnit.package,
        nutrients: {Nutrient.energy: 152, Nutrient.protein: 5.9},
      );
      expect(
        definedPack.calculate(
          const Portion(.5, PortionUnit.package),
        )[Nutrient.energy],
        304,
      );
      expect(
        definedPack.calculate(
          const Portion(.5, PortionUnit.package),
        )[Nutrient.fibre],
        isNull,
      );
    },
  );

  test(
    'repeat, duplicate save, source corrections, coverage and stable snapshots',
    () async {
      final store = await _store();
      addTearDown(store.close);
      const earlier = '2026-11-29';
      await store.recordMeal(
        MealDraft(id: store.newId(), day: earlier, slot: MealSlot.breakfast),
        _label,
        const Portion(240, PortionUnit.grams),
      );
      final saved = (await store.recentMeals()).single;
      expect(saved.portion.label, '240 g');
      final repeat = MealDraft.fromEntry(
        id: store.newId(),
        entry: saved,
        day: _monday,
        slot: MealSlot.lunch,
        editing: false,
      );
      expect(repeat.fields['portion'], '240.0');
      final ids = await Future.wait([
        for (var i = 0; i < 2; i++)
          store.recordMeal(
            repeat,
            _label,
            const Portion(180, PortionUnit.grams),
          ),
      ]);
      expect(ids.toSet().length, 1);
      var meals = await store.mealsOn(_monday);
      expect(meals.single.foodVersionId, saved.foodVersionId);
      expect(meals.single.snapshot[Nutrient.energy], 270);
      expect(meals.single.food.source, FoodSource.estimate);
      expect((await store.recentMeals()).single.portion.label, '180 g');

      final edit = MealDraft.fromEntry(
        id: store.newId(),
        entry: meals.single,
        day: _monday,
        slot: MealSlot.dinner,
        editing: true,
      );
      await store.recordMeal(
        edit,
        const FoodInput(
          name: 'Test yoghurt bowl',
          source: FoodSource.packageLabel,
          basis: FoodBasis.per100g,
          nutrients: {Nutrient.energy: 170},
        ),
        const Portion(180, PortionUnit.grams),
      );
      meals = await store.mealsOn(_monday);
      expect(meals.single.slot, MealSlot.dinner);
      expect(meals.single.foodVersionId, isNot(saved.foodVersionId));
      expect(
        (await store.mealsOn(earlier)).single.snapshot[Nutrient.energy],
        360,
      );
      final totals = DiaryTotals(meals);
      expect(totals.value(Nutrient.energy), 306);
      expect(totals.covered(Nutrient.energy), 1);
      expect(totals.value(Nutrient.protein), isNull);
      expect(totals.covered(Nutrient.protein), 0);
    },
  );

  test(
    'water saves once per action, supports time corrections and reversible removal',
    () async {
      final store = await _store();
      addTearDown(store.close);
      final op = store.newId();
      final id = await store.logWater(
        operation: op,
        amount: 375,
        at: _morning,
        usual: true,
      );
      expect(
        await store.logWater(
          operation: op,
          amount: 375,
          at: _morning,
          usual: true,
        ),
        id,
      );
      expect((await store.waterOn(_monday)).single.amount, 375);
      expect((await store.profile()).waterPreset, 375);
      expect((await store.profile()).targets.water, isNull);
      final row = (await store.waterOn(_monday)).single;
      final previousDay = store.clock.instantOn('2026-11-29', 1200);
      await store.editWater(store.newId(), row, 500, previousDay);
      expect(await store.waterOn(_monday), isEmpty);
      expect(
        (await store.waterOn(
          '2026-11-29',
        )).single.at.isAtSameMomentAs(previousDay),
        isTrue,
      );
      final removal = store.newId();
      await store.setWaterRemoved(id: id, operation: removal, removed: true);
      expect(await store.waterOn('2026-11-29'), isEmpty);
      await store.setWaterRemoved(
        id: id,
        operation: store.newId(),
        removed: false,
        expectedOperation: removal,
      );
      expect((await store.waterOn('2026-11-29')).single.amount, 500);
    },
  );

  test(
    'private files survive reopening and fixture data stays isolated',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'transformation-test-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final clock = BerlinClock(now: () => _morning);
      Future<LocalStore> open(StoreMode mode) =>
          LocalStore.open(temp, mode, clock: clock);

      final personal = await open(StoreMode.personal);
      try {
        expect((await personal.profile()).goal.approvedAt, isNull);
        expect((await personal.profile()).targets.isEmpty, isTrue);
        expect(await personal.measurements(), isEmpty);
        await personal.confirmProfile(
          name: 'Test person',
          goal: const Goal(primary: 24, stretch: 21, checkpoint: '2027-04-20'),
          measurementDay: _monday,
          newMeasurements: const {Metric.weight: 75},
        );
        await personal.deferSetup();
        await personal.answerCheckIn(
          personal.newId(),
          _monday,
          CheckChoice.okay,
        );
        await personal.reportIssue(
          personal.newId(),
          const IssueInput(
            area: BodyArea.knee,
            side: BodySide.right,
            trigger: Trigger.stairs,
          ),
        );
        await personal.saveDraft(
          MealDraft(
            id: personal.newId(),
            day: _monday,
            slot: MealSlot.dinner,
            fields: const {'name': 'Unconfirmed dinner', 'portion': '180,'},
          ),
        );
        await personal.logWater(
          operation: personal.newId(),
          amount: 250,
          at: _morning,
        );
      } finally {
        await personal.close();
      }

      final fixture = await open(StoreMode.fixtures);
      try {
        expect((await fixture.profile()).setupComplete, isTrue);
        expect(
          (await fixture.recentMeals()).single.food.name,
          'Demo yoghurt bowl',
        );
        expect((await fixture.checkIn(_monday)).answers, isEmpty);
        expect(await fixture.issues(), isEmpty);
        expect(await fixture.waterOn(_monday), isEmpty);
      } finally {
        await fixture.close();
      }

      final reopened = await open(StoreMode.personal);
      try {
        expect((await reopened.profile()).step, 1);
        expect((await reopened.profile()).deferred, isTrue);
        expect((await reopened.checkIn(_monday)).answers, {
          CheckField.mood: CheckChoice.okay,
        });
        expect(
          (await reopened.draftsOn(_monday)).single.fields['portion'],
          '180,',
        );
        expect((await reopened.issues()).single.areaLabel, 'Right knee');
        expect((await reopened.waterOn(_monday)).single.amount, 250);
        expect(await reopened.recentMeals(), isEmpty);
      } finally {
        await reopened.close();
      }
      await expectLater(
        LocalStore.connect(
          NativeDatabase(LocalStore.fileFor(temp, StoreMode.personal)),
          StoreMode.fixtures,
          clock: clock,
        ),
        throwsA(isA<RuleViolation>()),
      );
    },
  );
}
