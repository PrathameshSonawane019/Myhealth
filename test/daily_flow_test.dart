import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transformation/src/audio.dart';
import 'package:transformation/src/coach_models.dart';
import 'package:transformation/src/capture.dart';
import 'package:transformation/src/domain.dart';
import 'package:transformation/src/food.dart';
import 'package:transformation/src/food_device.dart';
import 'package:transformation/src/store.dart';
import 'package:transformation/src/steps.dart';
import 'package:transformation/src/training.dart';
import 'package:transformation/src/ui/app.dart';
import 'package:transformation/src/voice_device.dart';

const _day = '2026-11-30';
final _clock = BerlinClock(now: () => DateTime.utc(2026, 11, 30, 4, 10));

class _DeniedCameraDevice implements FoodDevice {
  const _DeniedCameraDevice();
  @override
  Future<FoodCamera> openCamera() async =>
      throw const FoodCameraException(permissionDenied: true);
  @override
  Future<File?> gallery() async => null;
  @override
  Future<File?> recoverGallery() async => null;
  @override
  Future<List<String>> barcodes(File photo) async => const [];
  @override
  Future<void> settings() async {}
}

class _FixtureVoice implements VoiceDevice {
  _FixtureVoice(this.transcript);
  final String transcript;
  final spoken = <String>[];

  @override
  Future<String> listen(String locale) async => transcript;
  @override
  Future<void> speak(String text, String locale) async => spoken.add(text);
  @override
  Future<void> stopListening({bool cancel = false}) async {}
  @override
  Future<void> stopSpeaking() async {}
}

class _FixtureAudio implements AudioDevice {
  AudioPlayback state = idleAudio;
  @override
  Future<List<AudioDocument>> pick({required bool multiple}) async => const [
    AudioDocument('content://test/talk01', 'Test talk 01'),
  ];
  @override
  Future<AudioPlayback> playback() async => state;
  @override
  Future<void> play(AudioTrack track) async {
    state = (
      trackId: track.id,
      positionMs: 20000,
      durationMs: 90000,
      playing: true,
      loading: false,
      completed: false,
      seekable: true,
      error: null,
    );
  }

  @override
  Future<void> pause() async => state = (
    trackId: state.trackId,
    positionMs: state.positionMs,
    durationMs: state.durationMs,
    playing: false,
    loading: false,
    completed: false,
    seekable: true,
    error: null,
  );
  @override
  Future<void> seek(int positionMs) async => state = (
    trackId: state.trackId,
    positionMs: positionMs,
    durationMs: state.durationMs,
    playing: state.playing,
    loading: false,
    completed: false,
    seekable: true,
    error: null,
  );
  @override
  Future<void> openPlaylist(Uri playlist) async {}
}

class _FixtureSteps implements StepsDevice {
  bool allowed = false;
  @override
  Future<void> allow() async {
    allowed = true;
  }

  @override
  Future<void> manage() async {}
  @override
  Future<StepsRead> read(StepsWindow window) async => allowed
      ? (status: StepsStatus.ready, count: 4178)
      : (status: StepsStatus.permission, count: null);
}

Future<LocalStore> _launch(
  WidgetTester tester,
  StoreMode mode, {
  double textScale = 1,
  VoiceDevice voice = const AndroidVoice(),
  AudioDevice audio = const AndroidAudio(),
  StepsDevice? steps,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(412, 915);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  final store = (await tester.runAsync(
    () => LocalStore.connect(NativeDatabase.memory(), mode, clock: _clock),
  ))!;
  addTearDown(store.close);
  await tester.pumpWidget(
    TransformationApp(
      openStore: () async => store,
      foodDevice: const _DeniedCameraDevice(),
      voiceDevice: voice,
      audioDevice: audio,
      stepsDevice: steps,
    ),
  );
  await tester.pumpAndSettle();
  return store;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      200,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Today connects Health Connect and Walk shows the same step total',
    (tester) async {
      final steps = _FixtureSteps();
      await _launch(tester, StoreMode.fixtures, steps: steps);
      await _tap(tester, find.text('Steps'));
      expect(find.text('Health Connect steps'), findsOneWidget);
      expect(steps.allowed, isFalse);
      await _tap(tester, find.text('Allow steps'));
      expect(find.text('4,178'), findsOneWidget);
      await _tap(tester, find.byTooltip('Back'));
      expect(find.text('4,178'), findsOneWidget);
      await _tap(tester, find.text('Walk and listen'));
      expect(find.text('Today’s steps'), findsOneWidget);
      expect(find.text('4,178'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  testWidgets(
    'training week starts a workout and logs and wraps up a partial session',
    (tester) async {
      final store = await _launch(tester, StoreMode.fixtures);
      await _tap(tester, find.text('Train'));
      expect(find.text('Training week'), findsOneWidget);
      await _tap(tester, find.text('Review session'));
      await _tap(tester, find.text('Start workout'));
      expect(find.text('Live workout'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Load'), '25,5');
      await _tap(tester, find.text('Complete set'));
      expect((await store.activeWorkout())!.sets.single.loadKg, 25.5);
      await _tap(tester, find.text('End rest'));
      await _tap(tester, find.text('Pause workout'));
      expect((await store.activeWorkout())!.status, ActivityStatus.paused);
      await _tap(tester, find.text('Finish workout'));
      await _tap(tester, find.text('Finish partial'));
      expect(await store.activeWorkout(), isNull);
      expect(find.text('Workout summary'), findsOneWidget);
      expect(
        (await store.activePlan(_day))!.movement!.status,
        ActionStatus.partial,
      );
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  testWidgets(
    'playing an imported episode leaves a timed walk running and pausing a walk keeps audio playing',
    (tester) async {
      final audio = _FixtureAudio();
      final store = await _launch(tester, StoreMode.fixtures, audio: audio);
      await _tap(tester, find.text('Train'));
      await _tap(tester, find.text('Walk and listen'));
      await _tap(tester, find.text('Start walk'));
      expect((await store.activeWalk())!.status, ActivityStatus.running);
      await _tap(tester, find.text('Audio library'));
      await _tap(tester, find.text('Add audio files'));
      await _tap(tester, find.text('Play audio'));
      expect(audio.state.playing, isTrue);
      expect((await store.activeWalk())!.status, ActivityStatus.running);
      await _tap(tester, find.byTooltip('Back'));
      await _tap(tester, find.text('Pause walk'));
      expect((await store.activeWalk())!.status, ActivityStatus.paused);
      expect(audio.state.playing, isTrue);
      await _tap(tester, find.text('Finish walk'));
      await _tap(tester, find.text('Save without rating'));
      expect(
        (await store.walksBetween(_day, _day)).single.status,
        ActivityStatus.partial,
      );
      expect(audio.state.playing, isTrue);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  testWidgets(
    'progress log shows dated source and withholds a sparse weight trend',
    (tester) async {
      final store = await _launch(tester, StoreMode.fixtures);
      await _tap(tester, find.text('Progress'));
      await _tap(tester, find.text('Add measurements'));
      await tester.enterText(find.widgetWithText(TextField, 'Weight'), '72,4');
      await _tap(tester, find.text('Save measurements'));
      expect(
        (await store.measurements())
            .where(
              (record) => record.metric == Metric.weight && record.day == _day,
            )
            .single
            .value,
        72.4,
      );
      expect(
        find.textContaining('A 7-day trend needs at least three'),
        findsOneWidget,
      );
      expect(find.textContaining('72.4 kg · Manual entry'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  testWidgets('Coach offers editable dictation and previews a plan change', (
    tester,
  ) async {
    final voice = _FixtureVoice('I have 15 minutes');
    final store = await _launch(tester, StoreMode.fixtures, voice: voice);
    final initial = (await store.ensurePlan(_day))!;
    await _tap(tester, find.text('Coach'));
    await _tap(tester, find.byTooltip('Dictate'));
    expect(find.text('I have 15 minutes'), findsOneWidget);
    expect(await store.coachTurns(), isEmpty);
    await tester.enterText(
      find.widgetWithText(TextField, 'Message or speak'),
      'I have 20 minutes',
    );
    await _tap(tester, find.text('Send message'));
    expect(await store.coachTurns(), isEmpty);
    await _tap(tester, find.text('Send to coach'));
    expect((await store.coachTurns()).single.text, 'I have 20 minutes');
    expect((await store.activePlan(_day))!.id, initial.id);
    await _tap(tester, find.byTooltip('Read aloud'));
    expect(voice.spoken.single, contains('20-minute'));
    await _tap(tester, find.text('20-minute session'));
    expect(find.text('Review proposed change'), findsOneWidget);
    expect((await store.activePlan(_day))!.id, initial.id);
    await _tap(tester, find.text('Apply change'));
    expect((await store.activePlan(_day))!.movement!.minutes, 20);
    expect(
      (await store.coachTurns()).single.proposalStatus,
      ProposalStatus.applied,
    );
    expect(tester.takeException(), isNull);
    await _unmount(tester);
  });

  testWidgets(
    'Food dictation is reviewed before a confirmed portion reaches the diary',
    (tester) async {
      final store = await _launch(
        tester,
        StoreMode.fixtures,
        voice: _FixtureVoice('A grain bowl'),
      );
      await _tap(tester, find.text('Food'));
      await _tap(tester, find.text('Dinner'));
      await _tap(tester, find.text('Describe or dictate food'));
      await _tap(tester, find.byTooltip('Dictate'));
      expect(find.text('A grain bowl'), findsOneWidget);
      await _tap(tester, find.text('Analyze description'));
      expect(await store.mealsOn(_day), isEmpty);
      await _tap(tester, find.text('Use in food review'));
      expect(find.text('Review food'), findsOneWidget);
      expect(await store.mealsOn(_day), isEmpty);
      final amount = find.widgetWithText(TextField, 'Amount');
      await tester.ensureVisible(amount);
      await tester.enterText(amount, '1,5');
      await _tap(tester, find.text('Review portion'));
      expect(await store.mealsOn(_day), isEmpty);
      await _tap(tester, find.text('Save to dinner'));
      final entry = (await store.mealsOn(_day)).single;
      expect(entry.food.name, 'Sample grain bowl');
      expect(entry.snapshot, {Nutrient.energy: 570});
      expect(entry.capture?.fixture, isTrue);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  testWidgets(
    'fresh setup can resume, skip the morning card, check in later and log water',
    (tester) async {
      final store = await _launch(tester, StoreMode.personal);
      expect(find.text('Your starting point'), findsOneWidget);
      await _tap(tester, find.text('Continue'));
      expect(find.text('Routine and food'), findsOneWidget);
      await _tap(tester, find.text('Finish later'));
      expect(find.text('MORNING CHECK-IN'), findsOneWidget);
      await _tap(tester, find.text('Skip for now'));
      expect(find.text('YOUR NEXT ACTION'), findsOneWidget);
      expect((await store.checkIn(_day)).answers, isEmpty);
      expect((await store.profile()).step, 1);

      await _tap(tester, find.text('Quick check-in'));
      expect(find.text('Body'), findsOneWidget);
      expect(find.text('Mood'), findsOneWidget);
      expect(find.text('Hunger'), findsOneWidget);
      await _tap(tester, find.text('Sore'));
      expect((await store.checkIn(_day)).answers, {
        CheckField.body: CheckChoice.sore,
      });
      await _tap(tester, find.text('See my plan'));
      expect(find.text('Your day plan'), findsOneWidget);
      await _tap(tester, find.byTooltip('Back'));
      await _tap(tester, find.text('Water'));
      expect(find.text('Hydration'), findsOneWidget);
      await _tap(tester, find.text('+250 ml'));
      expect((await store.waterOn(_day)).single.amount, 250);
      await _tap(tester, find.text('Undo'));
      expect(await store.waterOn(_day), isEmpty);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  testWidgets(
    'a fixture meal opens at its previous portion and confirms the changed portion',
    (tester) async {
      final store = await _launch(tester, StoreMode.fixtures);
      await _tap(tester, find.text('Food'));
      expect(find.text('Food diary'), findsOneWidget);
      await _tap(tester, find.text('Repeat Demo yoghurt bowl'));
      expect(find.text('Review food'), findsOneWidget);
      expect(find.text('240 g'), findsOneWidget);
      await _tap(tester, find.text('240 g'));
      await tester.enterText(find.byType(TextField), '180,0');
      await _tap(tester, find.text('Use this portion'));
      await _tap(tester, find.text('Log 180 g'));
      expect(find.text('Food diary'), findsOneWidget);
      final entry = (await store.mealsOn(_day)).single;
      expect(entry.portion.amount, 180);
      expect(entry.snapshot[Nutrient.energy], 270);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  testWidgets(
    'completes setup and resumes a manual dinner draft with the original meal slot',
    (tester) async {
      final store = await _launch(tester, StoreMode.personal);
      await _tap(tester, find.text('Continue'));
      await _tap(tester, find.text('Mon'));
      await _tap(tester, find.text('Continue'));
      await _tap(tester, find.text('No current pain'));
      await _tap(tester, find.text('Continue'));
      await _tap(tester, find.text('Open Today'));
      expect((await store.profile()).setupComplete, isTrue);
      expect((await store.profile()).targets.isEmpty, isTrue);
      expect(find.text('MORNING CHECK-IN'), findsOneWidget);
      await _tap(tester, find.text('Skip for now'));
      expect(find.text('Gym session'), findsOneWidget);

      await _tap(tester, find.text('Food'));
      await _tap(tester, find.text('Dinner'));
      expect(find.text('Capture food'), findsOneWidget);
      await _tap(tester, find.text('Manual entry'));
      expect(find.text('Manual food entry'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Food or meal name'),
        'Tofu und Reis',
      );
      await tester.enterText(find.widgetWithText(TextField, 'Amount'), '180,5');
      await tester.enterText(find.widgetWithText(TextField, 'Energy'), '150');
      await tester.pumpAndSettle();
      await _tap(tester, find.byTooltip('Back'));
      await _tap(tester, find.byTooltip('Back'));
      await _tap(tester, find.text('Draft · Tofu und Reis'));
      await _tap(tester, find.text('Review portion'));
      expect(find.text('Review food'), findsOneWidget);
      await _tap(tester, find.text('Save to dinner'));
      expect((await store.mealsOn(_day)).single.slot, MealSlot.dinner);
      expect((await store.mealsOn(_day)).single.portion.amount, 180.5);
      expect(await store.draftsOn(_day), isEmpty);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  testWidgets(
    'camera denial keeps the selected slot and permits a gallery cancel and manual review',
    (tester) async {
      final store = await _launch(tester, StoreMode.fixtures);
      await _tap(tester, find.text('Food'));
      await _tap(tester, find.text('Dinner'));
      expect(find.text('Camera access is off'), findsOneWidget);
      await _tap(tester, find.text('Barcode'));
      await _tap(tester, find.text('Gallery'));
      expect(await store.pendingGallery(), isNull);
      await _tap(tester, find.text('Manual entry'));
      expect(find.text('Food · Dinner'), findsOneWidget);
      final draft = (await store.draftsOn(_day)).single;
      expect(draft.slot, MealSlot.dinner);
      expect(draft.capture?.mode, CaptureMode.barcode);
      expect(await store.captureMode(), CaptureMode.barcode);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  testWidgets(
    'the fixture meal-photo result opens review and saves as estimated',
    (tester) async {
      final store = await _launch(tester, StoreMode.fixtures);
      await _tap(tester, find.text('Food'));
      await _tap(tester, find.text('Dinner'));
      await _tap(tester, find.text('Meal photo'));
      await _tap(tester, find.text('Use demo result'));
      expect(find.text('Review food'), findsOneWidget);
      expect(find.text('Demo lentil bowl'), findsOneWidget);
      await _tap(tester, find.text('Save to dinner'));
      expect(find.text('Food diary'), findsOneWidget);
      final meal = (await store.mealsOn(_day)).single;
      expect(meal.slot, MealSlot.dinner);
      expect(meal.food.source, FoodSource.estimate);
      expect(meal.capture?.fixture, isTrue);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  testWidgets(
    'saved recipes are created with ingredients and logged through portion review',
    (tester) async {
      final store = await _launch(tester, StoreMode.fixtures);
      await _tap(tester, find.text('Food'));
      await _tap(tester, find.text('Saved meals'));
      await _tap(tester, find.text('Create recipe'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Recipe name'),
        'Tray oats',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Cooked weight'),
        '600',
      );
      await tester.enterText(find.widgetWithText(TextField, 'Servings'), '3');
      await _tap(tester, find.text('Add ingredient'));
      await _tap(tester, find.text('Manual ingredient'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Ingredient name'),
        'Oats',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Ingredient amount'),
        '150',
      );
      await _tap(tester, find.text('Use ingredient'));
      await _tap(tester, find.text('Save recipe'));
      await _tap(tester, find.text('Tray oats'));
      await _tap(tester, find.text('Log portion'));
      expect(find.text('Recipe portion'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Amount'), '200');
      await _tap(tester, find.text('Review portion'));
      expect(find.text('Review food'), findsOneWidget);
      await _tap(tester, find.text('Log 200 g'));
      final logged = (await store.mealsOn(_day)).single;
      expect(logged.food.name, 'Tray oats');
      expect(logged.recipeVersionId, isNotNull);
      expect(logged.snapshot[Nutrient.energy], isNull);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  testWidgets(
    'Today opens meal suggestions, confirms a swap and updates the grocery list',
    (tester) async {
      final store = await _launch(tester, StoreMode.fixtures);
      await _tap(tester, find.text('Plan my meals'));
      expect(find.text('What to eat today'), findsOneWidget);
      expect(find.text('Banana and peanut toast'), findsOneWidget);
      await _tap(tester, find.text('Use plan'));
      expect((await store.mealPlan(_day)).revision, 1);
      await _tap(tester, find.text('Swap').first);
      await _tap(tester, find.text('Apple and oat bowl · 6 min'));
      expect(
        (await store.mealPlan(_day)).meals[MealSlot.breakfast]?.name,
        'Banana and peanut toast',
      );
      await _tap(tester, find.text('Confirm swap'));
      expect(
        (await store.mealPlan(_day)).meals[MealSlot.breakfast]?.name,
        'Apple and oat bowl',
      );
      await _tap(tester, find.text('Grocery list'));
      expect(find.text('Check pantry'), findsOneWidget);
      await _tap(tester, find.text('Need it').first);
      await _tap(tester, find.text('Bought'));
      expect((await store.groceryList(_day)).checked, hasLength(1));
      await _tap(tester, find.text('Undo'));
      expect((await store.groceryList(_day)).checked, isEmpty);
      expect(tester.takeException(), isNull);
      await _unmount(tester);
    },
  );

  testWidgets(
    'the morning controls and check-in remain usable at a large text size',
    (tester) async {
      final store = await _launch(tester, StoreMode.fixtures, textScale: 1.8);
      final semantics = tester.ensureSemantics();
      expect(find.text('How do you feel?'), findsOneWidget);
      await _tap(tester, find.text('Check in'));
      await _tap(tester, find.text('Very hungry'));
      expect(
        tester.getSemantics(find.text('Very hungry')).label,
        contains('Very hungry'),
      );
      expect((await store.checkIn(_day)).answers, {
        CheckField.hunger: CheckChoice.veryHungry,
      });
      await _tap(tester, find.text('See my plan'));
      expect(find.text('Your day plan'), findsOneWidget);
      expect(tester.takeException(), isNull);
      semantics.dispose();
      await _unmount(tester);
    },
  );
}
