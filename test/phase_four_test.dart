import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transformation/src/audio.dart';
import 'package:transformation/src/database.dart';
import 'package:transformation/src/domain.dart';
import 'package:transformation/src/progress.dart';
import 'package:transformation/src/store.dart';
import 'package:transformation/src/training.dart';

const _day = '2026-11-30';
final _morning = DateTime.utc(2026, 11, 30, 4, 10);
final _clock = BerlinClock(now: () => _morning);

Future<LocalStore> _training({BerlinClock? clock, LocalStore? store}) async {
  final diary =
      store ??
      await LocalStore.connect(
        NativeDatabase.memory(),
        StoreMode.personal,
        clock: clock ?? _clock,
      );
  if (store == null) addTearDown(diary.close);
  await diary.confirmRoutine(
    const Routine(
      gym: 'Test gym',
      days: {DateTime.monday},
      focus: TrainingFocus.lower,
      minutes: 35,
      start: 400,
    ),
  );
  return diary;
}

Future<Directory> _temp() async {
  final folder = await Directory.systemTemp.createTemp(
    'transformation-training-test-',
  );
  addTearDown(() => folder.delete(recursive: true));
  return folder;
}

void main() {
  test(
    'upgrades Phase 3 without losing private preferences or seeded readings',
    () async {
      final folder = await _temp();
      final legacy = TransformationDatabase.phaseThree(
        NativeDatabase(LocalStore.fileFor(folder, StoreMode.personal)),
      );
      try {
        for (final statement in [
          "INSERT INTO profiles (id, singleton, mode, display_name, onboarding_step, updated_at) VALUES ('test',1,'personal','Test',4,1)",
          "INSERT INTO goals (id, profile_id, primary_pct, checkpoint) VALUES ('goal','test',24,'2027-04-20')",
          "INSERT INTO routine_preferences (profile_id, gym, diet) VALUES ('test','Gym','Vegetarian')",
          "INSERT INTO coach_preferences VALUES ('test','Local draft','de-DE')",
          "INSERT INTO measurements (id, profile_id, metric, value, unit, measured_on, source) VALUES ('reading','test','weight',74,'kg','2026-11-23','Manual entry')",
        ]) {
          await legacy.customStatement(statement);
        }
      } finally {
        await legacy.close();
      }
      final store = await LocalStore.open(
        folder,
        StoreMode.personal,
        clock: _clock,
      );
      addTearDown(store.close);
      expect(await store.coachComposer(), (
        text: 'Local draft',
        locale: 'de-DE',
      ));
      expect((await store.measurements()).single.value, 74);
      expect(await store.activeWorkout(), isNull);
      expect(await store.activeWalk(), isNull);
      expect((await store.audioLibrary()).tracks, isEmpty);
    },
  );

  test(
    'a set and its rest deadline survive restart and repeated submits log once',
    () async {
      final folder = await _temp();
      var now = _morning;
      final clock = BerlinClock(now: () => now);
      final first = await LocalStore.open(
        folder,
        StoreMode.personal,
        clock: clock,
      );
      late final String id;
      late final String setId;
      try {
        await _training(store: first);
        final plan = (await first.ensurePlan(_day))!;
        id = await first.startWorkout(first.newId(), plan);
        final open = (await first.workout(id))!;
        setId = first.newId();
        expect(
          await first.completeSet(setId, open, reps: 9, loadKg: 35.5),
          setId,
        );
        expect(
          await first.completeSet(setId, open, reps: 9, loadKg: 35.5),
          setId,
        );
        await expectLater(
          first.completeSet(first.newId(), open, reps: 9),
          throwsA(isA<RuleViolation>()),
        );
        expect(
          (await first.workout(id))!.restAt(now),
          const Duration(seconds: 75),
        );
      } finally {
        await first.close();
      }
      now = now.add(const Duration(minutes: 3));
      final resumed = await LocalStore.open(
        folder,
        StoreMode.personal,
        clock: clock,
      );
      addTearDown(resumed.close);
      final session = (await resumed.activeWorkout())!;
      expect(session.id, id);
      expect(session.sets.single.id, setId);
      expect(session.sets.single.loadKg, 35.5);
      expect(session.restAt(now), Duration.zero);
      expect(session.timer.at(now), const Duration(minutes: 3));
      expect((await resumed.lastSet(Exercise.legPress))!.reps, 9);
      await resumed.finishWorkout(resumed.newId(), session);
      final completed = (await resumed.workout(id))!;
      expect(completed.status, ActivityStatus.partial);
      expect(
        completed.timer.at(now.add(const Duration(hours: 1))),
        const Duration(minutes: 3),
      );
      expect(
        (await resumed.activePlan(_day))!.movement!.status,
        ActionStatus.partial,
      );
    },
  );

  test(
    'workout pause freezes rest, and undo preserves only confirmed sets',
    () async {
      var now = _morning;
      final store = await _training(clock: BerlinClock(now: () => now));
      final id = await store.startWorkout(
        store.newId(),
        (await store.ensurePlan(_day))!,
      );
      final session = (await store.workout(id))!;
      await store.completeSet(store.newId(), session, reps: 8);
      now = now.add(const Duration(seconds: 15));
      await store.toggleWorkoutPause(store.newId(), (await store.workout(id))!);
      now = now.add(const Duration(minutes: 8));
      final paused = (await store.workout(id))!;
      expect(paused.restAt(now), const Duration(seconds: 60));
      expect(paused.timer.at(now), const Duration(seconds: 15));
      await store.toggleWorkoutPause(store.newId(), paused);
      final resumed = (await store.workout(id))!;
      expect(resumed.restDeadline, now.add(const Duration(seconds: 60)));
      await store.undoSet(
        store.newId(),
        id,
        resumed.sets.single.id,
        resumed.revision,
      );
      expect((await store.workout(id))!.sets, isEmpty);
      expect((await store.workout(id))!.restAt(now), Duration.zero);
      expect(await store.lastSet(Exercise.legPress), isNull);
    },
  );

  test(
    'short preview leaves the plan intact until start and a completed session updates it',
    () async {
      final store = await _training();
      final plan = (await store.ensurePlan(_day))!;
      expect(WorkoutTemplate.shorterMinutes(plan.movement!), 15);
      expect((await store.activePlan(_day))!.movement!.minutes, 35);
      final id = await store.startWorkout(store.newId(), plan, shorter: true);
      final started = (await store.workout(id))!;
      expect(started.exercises, hasLength(2));
      expect((await store.activePlan(_day))!.movement!.minutes, 15);
      await store.changeExercise(
        store.newId(),
        started,
        replacement: Exercise.chairStand,
      );
      final swapped = (await store.workout(id))!;
      expect(swapped.current!.original, Exercise.legPress);
      expect(swapped.current!.exercise, Exercise.chairStand);
      for (var i = 0; i < 4; i++) {
        var current = (await store.workout(id))!;
        if (current.restAt(_morning) > Duration.zero) {
          await store.adjustRest(store.newId(), current, extensionSeconds: 0);
          current = (await store.workout(id))!;
        }
        await store.completeSet(store.newId(), current, reps: 8, loadKg: 10);
      }
      final beforeFinish = (await store.workout(id))!;
      expect(beforeFinish.current, isNull);
      expect(beforeFinish.allSetsLogged, isTrue);
      await store.finishWorkout(store.newId(), beforeFinish);
      expect((await store.workout(id))!.status, ActivityStatus.done);
      final week = await store.movementBetween(_day, _day);
      expect((week.planned, week.done, week.sets), (1, 1, 4));
      expect(
        (await store.strengthBetween(_day, _day)).first.points.single.value,
        10,
      );
    },
  );

  test(
    'in-workout pain pauses and links the affected exercise and blocks resume',
    () async {
      final store = await _training();
      final id = await store.startWorkout(
        store.newId(),
        (await store.ensurePlan(_day))!,
      );
      final session = (await store.workout(id))!;
      final report = await store.reportIssue(
        store.newId(),
        IssueInput(
          area: BodyArea.knee,
          side: BodySide.right,
          trigger: Trigger.stairs,
          origin: 'workout',
          workoutId: id,
          exerciseKey: session.current!.exercise.name,
        ),
      );
      expect((await store.issue(report)).input.workoutId, id);
      expect(
        (await store.issue(report)).input.exerciseKey,
        Exercise.legPress.name,
      );
      final paused = (await store.activeWorkout())!;
      expect(paused.status, ActivityStatus.paused);
      await expectLater(
        store.toggleWorkoutPause(store.newId(), paused),
        throwsA(isA<RuleViolation>()),
      );
      await store.changeExercise(store.newId(), paused);
      expect((await store.workout(id))!.exercises.first.skipped, isTrue);
      await store.updateIssue(store.newId(), report, IssueUpdate.resolved);
      await store.toggleWorkoutPause(
        store.newId(),
        (await store.activeWorkout())!,
      );
      expect((await store.activeWorkout())!.status, ActivityStatus.running);
    },
  );

  test(
    'a day move revalidates its destination and preserves the previous plan',
    () async {
      final store = await _training();
      const tomorrow = '2026-12-01';
      final plan = (await store.ensurePlan(_day))!;
      final rejected = await store.previewTrainingMove(plan, tomorrow, 480);
      expect((await store.activePlan(_day))!.id, plan.id);
      await store.ensurePlan(tomorrow);
      await expectLater(
        store.moveTraining(store.newId(), rejected),
        throwsA(isA<RuleViolation>()),
      );
      final confirmed = await store.previewTrainingMove(plan, tomorrow, 480);
      final operation = store.newId();
      final result = await store.moveTraining(operation, confirmed);
      expect(await store.moveTraining(operation, confirmed), result);
      expect((await store.activePlan(_day))!.source, 'training_move_out');
      expect((await store.planHistory(_day)).last.id, plan.id);
      final destination = (await store.activePlan(tomorrow))!;
      expect(destination.movement!.status, ActionStatus.moved);
      expect(destination.movement!.start, 480);
      expect((await store.trainingWeek(_day))[1].plan!.id, result);
    },
  );

  test(
    'a paused walk restarts with saved time and adds only active minutes to progress',
    () async {
      final folder = await _temp();
      var now = _morning;
      final clock = BerlinClock(now: () => now);
      final initial = await LocalStore.open(
        folder,
        StoreMode.personal,
        clock: clock,
      );
      late final String id;
      try {
        id = await initial.startWalk(initial.newId(), 20);
        now = now.add(const Duration(minutes: 4));
        await initial.toggleWalkPause(
          initial.newId(),
          (await initial.activeWalk())!,
        );
      } finally {
        await initial.close();
      }
      now = now.add(const Duration(hours: 2));
      final resumed = await LocalStore.open(
        folder,
        StoreMode.personal,
        clock: clock,
      );
      addTearDown(resumed.close);
      final walk = (await resumed.activeWalk())!;
      expect(walk.status, ActivityStatus.paused);
      expect(walk.timer.at(now), const Duration(minutes: 4));
      await resumed.toggleWalkPause(resumed.newId(), walk);
      now = now.add(const Duration(minutes: 2));
      await resumed.finishWalk(
        resumed.newId(),
        (await resumed.activeWalk())!,
        effort: WalkEffort.easy,
      );
      final summary = (await resumed.walksBetween(_day, _day)).single;
      expect(summary.id, id);
      expect(summary.status, ActivityStatus.partial);
      expect(summary.effort, WalkEffort.easy);
      expect(
        (await resumed.movementBetween(_day, _day)).walkTime,
        const Duration(minutes: 6),
      );
      expect(
        (await resumed.currentWeekEvidence()).facts.values,
        contains(contains('6 minutes total')),
      );
    },
  );

  test(
    'measurements deduplicate and corrections retain the source without double counting dates',
    () async {
      final store = await _training();
      await store.logMeasurements('2026-11-25', {Metric.weight: 75});
      await store.logMeasurements('2026-11-25', {Metric.weight: 75});
      await store.logMeasurements('2026-11-27', {Metric.weight: 74});
      var records = await store.measurements();
      expect(records, hasLength(2));
      expect(
        MeasurementTrend.fromHistory(
          records,
          Metric.weight,
          '2026-11-24',
          _day,
        ).series,
        isEmpty,
      );
      final original = records.first;
      await store.correctMeasurement(store.newId(), original, 73);
      expect((await store.originalMeasurement(original.id!))!.value, 74);
      await store.logMeasurements(_day, {Metric.weight: 72});
      records = await store.measurements();
      expect(records, hasLength(3));
      final trend = MeasurementTrend.fromHistory(
        records,
        Metric.weight,
        '2026-11-24',
        _day,
      );
      expect(trend.observations.map((item) => item.value), [75, 73, 72]);
      expect(trend.series.single.value, closeTo(220 / 3, 0.001));
      await store.removeMeasurement(store.newId(), records[1]);
      expect((await store.measurements()).map((item) => item.value), [72, 75]);
    },
  );

  test(
    'audio imports ordered tracks, deduplicates and relinks without changing the episode identity',
    () async {
      final store = await _training();
      const second = AudioDocument('content://test/2', 'Talk 02.mp3');
      const tenth = AudioDocument('content://test/10', 'Talk 10.mp3');
      await store.importAudio([tenth, second, tenth]);
      final original = (await store.audioLibrary()).tracks;
      expect(original.map((track) => track.title), [second.title, tenth.title]);
      await store.relinkAudio(
        original.first,
        const AudioDocument('content://test/replaced', 'New title.mp3'),
      );
      expect((await store.audioLibrary()).tracks.first.id, original.first.id);
      await store.moveAudio(original.first.id, 1);
      expect((await store.audioLibrary()).tracks.first.id, original.last.id);
      await store.savePlaylist(
        'https://m.youtube.com/watch?v=example&list=PL12345678',
      );
      expect(
        (await store.audioLibrary()).playlist.toString(),
        'https://www.youtube.com/playlist?list=PL12345678',
      );
      for (final link in [
        'http://www.youtube.com/playlist?list=PL12345678',
        'https://notyoutube.example/?list=PL12345678',
        'https://www.youtube.com/playlist?list=PL12345678&list=PL99999999',
      ]) {
        expect(() => youtubePlaylist(link), throwsA(isA<RuleViolation>()));
      }
    },
  );

  test(
    'a dated progress photo is copied privately and the original file is retained',
    () async {
      final folder = await _temp();
      final original = File.fromUri(folder.uri.resolve('sample.jpg'));
      await original.writeAsBytes([1, 2, 3, 4]);
      final store = await LocalStore.open(
        folder,
        StoreMode.personal,
        clock: _clock,
      );
      addTearDown(store.close);
      final id = store.newId();
      await store.addProgressPhoto(id, _day, original);
      await store.addProgressPhoto(id, _day, original);
      final photo = (await store.progressPhotos()).single;
      final privateCopy = store.mediaFile(photo.mediaKey)!;
      expect(await privateCopy.readAsBytes(), [1, 2, 3, 4]);
      await store.removeProgressPhoto(photo);
      expect(await privateCopy.exists(), isFalse);
      expect(await original.exists(), isTrue);
    },
  );
}
