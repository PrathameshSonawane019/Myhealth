part of 'app.dart';

class _WeeklyScreen extends StatefulWidget {
  const _WeeklyScreen();
  @override
  State<_WeeklyScreen> createState() => _WeeklyScreenState();
}

class _WeeklyScreenState extends State<_WeeklyScreen> {
  bool _generating = false;
  int _weeksBack = 0;

  Future<void> _generate(WeekEvidence week, CoachTurn? last) async {
    if (_generating) return;
    final service = _AppScope.ai(context);
    setState(() => _generating = true);
    try {
      final id = last != null && last.status != CoachStatus.complete
          ? last.id
          : service.store.newId();
      await _attempt(context, () => service.draftWeek(id, week));
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final today = _AppScope.watch(context).clock.today;
    final selected = BerlinClock.shiftDay(today, -7 * _weeksBack);
    return _Data(
      query: ('week coaching', selected, today),
      load: (store) async {
        final week = await store.currentWeekEvidence(weekOf: selected);
        final turns = await store.coachTurns(weekStart: week.start, limit: 1);
        return (
          week: week,
          turn: turns.firstOrNull,
          movement: await store.movementBetween(week.start, week.end),
        );
      },
      builder: (context, data) {
        final (week: week, turn: turn, movement: movement) = data;
        final fixture = _AppScope.read(context).mode == StoreMode.fixtures;
        final retry = turn != null && turn.status != CoachStatus.complete;
        return _Page(
          children: [
            _Heading(
              'Weekly review',
              kicker:
                  '${_date(week.start, format: 'd MMM')} – ${_date(week.end, format: 'd MMM')}',
              back: true,
            ),
            _ButtonRow([
              OutlinedButton(
                onPressed: _generating
                    ? null
                    : () => setState(() => _weeksBack++),
                child: const Text('Previous week'),
              ),
              OutlinedButton(
                onPressed: _generating || _weeksBack == 0
                    ? null
                    : () => setState(() => _weeksBack--),
                child: const Text('Next week'),
              ),
            ]),
            _Stats([
              _Stat(
                'Sessions done',
                movement.planned == 0
                    ? 'No plan'
                    : '${movement.done} / ${movement.planned}',
              ),
              _Stat('Sets logged', '${movement.sets}'),
              _Stat('Walking time', _elapsed(movement.walkTime)),
            ]),
            const _Section('Your recorded week'),
            for (final fact in week.facts.values) _Note(fact),
            if (turn?.reply case final reply?) ...[
              const _Section('Coach draft'),
              _CoachBubble(text: reply.text),
              if (reply.question case final question?) _Note(question.text),
              _CoachTools(key: ValueKey(turn!.id), turn: turn),
            ] else if (retry && !_generating)
              _Note(
                turn.error == null
                    ? 'This draft was interrupted.'
                    : AiFailure(turn.error!).message,
                attention: true,
              ),
            if (_generating) const LinearProgressIndicator(),
            _Note(
              fixture
                  ? 'Uses a local development reply.'
                  : 'Generating a draft sends the displayed summary to your private gateway and OpenAI.',
            ),
            FilledButton(
              onPressed: _generating ? null : () => _generate(week, turn),
              child: Text(
                retry
                    ? 'Retry weekly draft'
                    : turn == null
                    ? 'Generate weekly draft'
                    : 'Refresh weekly draft',
              ),
            ),
            if (turn?.error == 'not_enrolled' || turn?.error == 'unauthorized')
              TextButton(
                onPressed: () =>
                    _push(context, const _GatewayScreen(), '/settings/coach'),
                child: const Text('Coach settings'),
              ),
          ],
        );
      },
    );
  }
}
