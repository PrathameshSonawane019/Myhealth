import 'dart:async';

import 'package:flutter/foundation.dart';

import 'steps.dart';
import 'store.dart';

class StepsSync extends ChangeNotifier {
  StepsSync(this._store, this._device);
  final LocalStore _store;
  final StepsDevice? _device;
  StepsStatus _status = StepsStatus.checking;
  String? _day;
  DateTime? _attemptedAt;
  Future<void>? _pending;
  bool _closed = false;
  StepTotal? _lastCheck;

  StepsStatus get status => _device == null
      ? StepsStatus.unavailable
      : _day == _store.clock.today
      ? _status
      : StepsStatus.checking;

  int? get count => status == StepsStatus.ready ? _lastCheck?.count : null;
  DateTime? get checkedAt => _lastCheck?.checkedAt;

  Future<void> refresh() {
    final device = _device;
    if (_closed || device == null) return Future.value();
    return _pending ??= _read(device).whenComplete(() => _pending = null);
  }

  void refreshIfDue() {
    final attempt = _attemptedAt;
    final now = _store.clock.now;
    if (_day != _store.clock.dayOf(now) ||
        attempt == null ||
        now.isBefore(attempt) ||
        (!{StepsStatus.permission, StepsStatus.unavailable}.contains(_status) &&
            now.difference(attempt) >= const Duration(minutes: 5))) {
      unawaited(refresh());
    }
  }

  Future<void> allow() async {
    await _device?.allow();
    await _pending;
    await refresh();
  }

  Future<void> manage() async => _device?.manage();

  Future<void> _read(StepsDevice device) async {
    final window = stepsWindow(_store.clock);
    _day = window.day;
    _attemptedAt = _store.clock.now;
    _status = StepsStatus.checking;
    notifyListeners();
    try {
      final reading = await device
          .read(window)
          .timeout(const Duration(seconds: 8));
      if (_closed) return;
      if (reading.status == StepsStatus.ready && reading.count == null) {
        _status = StepsStatus.failed;
        notifyListeners();
        return;
      }
      if (reading.status == StepsStatus.ready ||
          reading.status == StepsStatus.empty) {
        final total = StepTotal(window.day, reading.count, _store.clock.now);
        await _store.saveStepTotal(total);
        _lastCheck = total;
      } else {
        _lastCheck ??= await _store.latestStepTotal();
      }
      _status = reading.status;
    } catch (_) {
      _status = StepsStatus.failed;
    }
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    super.dispose();
  }
}
