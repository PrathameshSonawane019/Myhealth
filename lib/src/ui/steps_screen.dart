part of 'app.dart';

void _openSteps(BuildContext context) =>
    _push(context, const _StepsScreen(), '/settings/steps');

String _stepValue(StepsSync steps) => switch (steps.status) {
  StepsStatus.ready => NumberFormat.decimalPattern('en-GB').format(steps.count),
  StepsStatus.checking => 'Checking',
  StepsStatus.permission => 'Connect',
  StepsStatus.empty => 'No entries',
  StepsStatus.unavailable => 'Unavailable',
  StepsStatus.failed => 'Refresh',
};

class _StepsStat extends StatelessWidget {
  const _StepsStat(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    final steps = _AppScope.steps(context);
    return ListenableBuilder(
      listenable: steps,
      builder: (context, _) =>
          _Stat(label, _stepValue(steps), onTap: () => _openSteps(context)),
    );
  }
}

class _StepsScreen extends StatefulWidget {
  const _StepsScreen();
  @override
  State<_StepsScreen> createState() => _StepsScreenState();
}

class _StepsScreenState extends State<_StepsScreen> {
  bool _working = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await _attempt(context, action);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = _AppScope.watch(context);
    final steps = _AppScope.steps(context);
    return ListenableBuilder(
      listenable: steps,
      builder: (context, _) {
        final status = steps.status;
        return _Page(
          children: [
            _Heading(
              'Health Connect steps',
              kicker: _date(store.clock.today),
              back: true,
            ),
            _Stat(
              'Today’s steps',
              _stepValue(steps),
              accent: status == StepsStatus.ready,
            ),
            _Note(switch (status) {
              StepsStatus.ready =>
                'Daily total from Health Connect · Europe/Berlin',
              StepsStatus.checking =>
                'Reading today’s steps from Health Connect.',
              StepsStatus.permission =>
                'Allow Transformation to read your step total from Health Connect.',
              StepsStatus.empty =>
                'Health Connect returned no step entries for today’s Berlin date.',
              StepsStatus.unavailable =>
                store.mode == StoreMode.fixtures
                    ? 'Device sync is available in the personal app.'
                    : 'Health Connect steps are available on Android 14 or newer when the system service is available.',
              StepsStatus.failed =>
                'The step total could not be read. Try refreshing.',
            }, attention: status == StepsStatus.failed),
            if (steps.checkedAt case final stamp?)
              Text(
                'Last successful check · ${_date(store.clock.dayOf(stamp), format: 'd MMM y')} at ${_time(store.clock.minuteAt(stamp))}',
              ),
            if (status == StepsStatus.permission)
              FilledButton(
                onPressed: _working ? null : () => _run(steps.allow),
                child: const Text('Allow steps'),
              ),
            if (status != StepsStatus.permission)
              FilledButton(
                onPressed: _working || status == StepsStatus.checking
                    ? null
                    : () => _run(steps.refresh),
                child: const Text('Refresh steps'),
              ),
            if (status != StepsStatus.unavailable)
              OutlinedButton(
                onPressed: _working ? null : () => _run(steps.manage),
                child: const Text('Manage Health Connect access'),
              ),
          ],
        );
      },
    );
  }
}
