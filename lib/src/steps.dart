import 'package:flutter/services.dart';

import 'domain.dart';

enum StepsStatus { checking, permission, ready, empty, unavailable, failed }

typedef StepsRead = ({StepsStatus status, int? count});
typedef StepsWindow = ({String day, DateTime start, DateTime end});

StepsWindow stepsWindow(BerlinClock clock) {
  final day = clock.today;
  return (
    day: day,
    start: clock.instantOn(day, 0),
    end: clock.instantOn(BerlinClock.shiftDay(day, 1), 0),
  );
}

class StepTotal {
  const StepTotal(this.day, this.count, this.checkedAt);
  final String day;
  final int? count;
  final DateTime checkedAt;
}

abstract interface class StepsDevice {
  Future<StepsRead> read(StepsWindow window);
  Future<void> allow();
  Future<void> manage();
}

class AndroidSteps implements StepsDevice {
  const AndroidSteps();
  static const _bridge = MethodChannel('transformation/steps');

  @override
  Future<StepsRead> read(StepsWindow window) async {
    try {
      final data = await _bridge.invokeMapMethod<String, Object?>('read', {
        'start': window.start.millisecondsSinceEpoch,
        'end': window.end.millisecondsSinceEpoch,
      });
      final status = switch (data?['state']) {
        'permission' => StepsStatus.permission,
        'ready' => StepsStatus.ready,
        'empty' => StepsStatus.empty,
        'unavailable' => StepsStatus.unavailable,
        _ => StepsStatus.failed,
      };
      final count = data?['count'];
      if (status == StepsStatus.ready && count is int && count >= 0) {
        return (status: status, count: count);
      }
      return (
        status: status == StepsStatus.ready ? StepsStatus.failed : status,
        count: null,
      );
    } on MissingPluginException {
      return (status: StepsStatus.unavailable, count: null);
    } on PlatformException catch (error) {
      return (
        status: error.code == 'unavailable'
            ? StepsStatus.unavailable
            : StepsStatus.failed,
        count: null,
      );
    }
  }

  @override
  Future<void> allow() => _open('allow');

  @override
  Future<void> manage() => _open('manage');

  Future<void> _open(String method) async {
    try {
      await _bridge.invokeMethod<void>(method);
    } on PlatformException {
      throw const RuleViolation(
        'Open Health Connect in Android Settings to manage steps access.',
      );
    } on MissingPluginException {
      throw const RuleViolation(
        'Health Connect is unavailable on this device.',
      );
    }
  }
}
