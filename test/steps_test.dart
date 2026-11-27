import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:transformation/src/database.dart';
import 'package:transformation/src/domain.dart';
import 'package:transformation/src/steps.dart';
import 'package:transformation/src/steps_sync.dart';
import 'package:transformation/src/store.dart';

const _day = '2026-11-27';
final _now = DateTime.utc(2026, 11, 27, 12);

class _Steps implements StepsDevice {
  StepsRead reading = (status: StepsStatus.permission, count: null);
  int requests = 0;
  final windows = <StepsWindow>[];

  @override
  Future<StepsRead> read(StepsWindow window) async {
    windows.add(window);
    return reading;
  }

  @override
  Future<void> allow() async {
    requests++;
    reading = (status: StepsStatus.ready, count: 4178);
  }

  @override
  Future<void> manage() async {}
}

void main() {
  test(
    'the Health Connect query uses a whole Berlin civil day across DST changes',
    () {
      final spring = stepsWindow(
        BerlinClock(now: () => DateTime.utc(2027, 3, 28, 12)),
      );
      final autumn = stepsWindow(
        BerlinClock(now: () => DateTime.utc(2026, 10, 25, 12)),
      );
      expect(spring.day, '2027-03-28');
      expect(spring.end.difference(spring.start), const Duration(hours: 23));
      expect(autumn.end.difference(autumn.start), const Duration(hours: 25));
    },
  );

  test(
    'permission is requested on tap and a fresh daily total is shown after allowing',
    () async {
      final clock = BerlinClock(now: () => _now);
      final store = await LocalStore.connect(
        NativeDatabase.memory(),
        StoreMode.personal,
        clock: clock,
      );
      addTearDown(store.close);
      final device = _Steps();
      final sync = StepsSync(store, device);
      addTearDown(sync.dispose);

      await sync.refresh();
      expect(device.requests, 0);
      expect(sync.status, StepsStatus.permission);
      expect(sync.count, isNull);
      await sync.allow();
      expect(device.requests, 1);
      expect(sync.count, 4178);
      expect(device.windows.last.day, _day);
      expect((await store.latestStepTotal())!.count, 4178);

      device.reading = (status: StepsStatus.permission, count: null);
      await sync.refresh();
      expect(sync.count, isNull);
      expect(sync.checkedAt, _now);
    },
  );

  test('zero, empty, failed, and expired daily totals stay distinct', () async {
    var now = _now;
    final store = await LocalStore.connect(
      NativeDatabase.memory(),
      StoreMode.personal,
      clock: BerlinClock(now: () => now),
    );
    addTearDown(store.close);
    final device = _Steps()..reading = (status: StepsStatus.ready, count: 0);
    final sync = StepsSync(store, device);
    addTearDown(sync.dispose);
    await sync.refresh();
    expect(sync.count, 0);

    device.reading = (status: StepsStatus.failed, count: null);
    await sync.refresh();
    expect(sync.status, StepsStatus.failed);
    expect(sync.count, isNull);
    expect((await store.latestStepTotal())!.count, 0);

    device.reading = (status: StepsStatus.ready, count: 1200);
    await sync.refresh();
    expect(sync.count, 1200);
    now = now.add(const Duration(days: 1));
    expect(sync.count, isNull);
    device.reading = (status: StepsStatus.empty, count: null);
    await sync.refresh();
    expect(sync.status, StepsStatus.empty);
    expect(sync.count, isNull);
    expect((await store.latestStepTotal())!.day, '2026-11-28');
  });

  test(
    'the Phase 4 upgrade preserves a walk and can store the new step snapshot',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'transformation-steps-test-',
      );
      addTearDown(() => folder.delete(recursive: true));
      final legacy = TransformationDatabase.phaseFour(
        NativeDatabase(LocalStore.fileFor(folder, StoreMode.personal)),
      );
      try {
        for (final statement in [
          "INSERT INTO profiles (id, singleton, mode, display_name, onboarding_step, updated_at) VALUES ('p',1,'personal','Test',4,1)",
          "INSERT INTO walk_sessions (id, profile_id, local_date, status, target_minutes, started_at, ended_at, elapsed_ms) VALUES ('walk','p','$_day','done',10,1,600001,600000)",
        ]) {
          await legacy.customStatement(statement);
        }
      } finally {
        await legacy.close();
      }
      final store = await LocalStore.open(
        folder,
        StoreMode.personal,
        clock: BerlinClock(now: () => _now),
      );
      addTearDown(store.close);
      expect(
        (await store.walksBetween(_day, _day)).single.timer.accumulatedMs,
        600000,
      );
      expect(await store.latestStepTotal(), isNull);
      await store.saveStepTotal(StepTotal(_day, 430, _now));
      expect((await store.latestStepTotal())!.count, 430);
    },
  );
}
