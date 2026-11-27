part of 'app.dart';

String _elapsed(Duration duration) {
  final seconds = duration.inSeconds;
  final minutes = seconds ~/ 60;
  final hours = minutes ~/ 60;
  return '${hours == 0 ? '' : '$hours:'}${(minutes % 60).toString().padLeft(2, '0')}:${(seconds % 60).toString().padLeft(2, '0')}';
}

class _ActivityClock extends StatefulWidget {
  const _ActivityClock({required this.ticking, required this.builder});
  final bool ticking;
  final Widget Function(BuildContext context, DateTime now) builder;
  @override
  State<_ActivityClock> createState() => _ActivityClockState();
}

class _ActivityClockState extends State<_ActivityClock> {
  Timer? _ticker;
  int? _ownTab;
  bool _visible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tab = _Tabs.watchIndex(context);
    _ownTab ??= tab;
    final route = ModalRoute.isCurrentOf(context);
    _visible = tab == _ownTab && route != false;
    _sync();
  }

  @override
  void didUpdateWidget(_ActivityClock oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    if (_visible && widget.ticking) {
      _ticker ??= Timer.periodic(
        const Duration(seconds: 1),
        (_) => setState(() {}),
      );
    } else {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _AppScope.watch(context).clock.now);
}

class _WorkoutScreen extends StatelessWidget {
  const _WorkoutScreen(this.id);
  final String id;

  @override
  Widget build(BuildContext context) => _Data(
    query: ('workout', id),
    load: (store) async {
      final session = await store.workout(id);
      final exercise = session?.current?.exercise;
      return (
        session: session,
        last: exercise == null || session?.status.active != true
            ? null
            : await store.lastSet(exercise),
        decision: session?.status.active == true
            ? await store.workoutSafety(session!)
            : null,
      );
    },
    builder: (context, data) => data.session == null
        ? const _Page(
            children: [
              _Heading('Workout', back: true),
              _Note('This workout is unavailable.'),
            ],
          )
        : _WorkoutBody(
            session: data.session!,
            last: data.last,
            decision: data.decision,
          ),
  );
}

class _WorkoutBody extends StatefulWidget {
  const _WorkoutBody({required this.session, this.last, this.decision});
  final WorkoutSession session;
  final LoggedSet? last;
  final MovementDecision? decision;

  @override
  State<_WorkoutBody> createState() => _WorkoutBodyState();
}

class _WorkoutBodyState extends State<_WorkoutBody> {
  bool _working = false;
  WorkoutSession get _session => widget.session;
  LocalStore get _store => _AppScope.read(context);

  Future<String?> _change(Future<String> Function() action) async {
    if (_working) return null;
    setState(() => _working = true);
    try {
      return await _attempt(context, action);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _saveSet(int reps, double? load) async {
    final snapshot = _session;
    final store = _store;
    final id = await _change(
      () =>
          store.completeSet(store.newId(), snapshot, reps: reps, loadKg: load),
    );
    if (mounted && id != null) {
      _notice(
        context,
        'Set logged',
        undo: () => _attempt(
          context,
          () => store.undoSet(
            store.newId(),
            snapshot.id,
            id,
            snapshot.revision + 1,
          ),
        ),
      );
    }
  }

  Future<void> _swap(SessionExercise exercise) async {
    final snapshot = _session;
    final candidates = exercise.exercise.substitutes
        .where(
          (candidate) => snapshot.exercises.every(
            (item) => item.exercise != candidate || item.skipped,
          ),
        )
        .toList();
    if (candidates.isEmpty) {
      _notice(context, 'Skip this exercise if the equipment is unavailable.');
      return;
    }
    final selected = await _sheetChoice(
      context,
      'Swap exercise',
      candidates,
      (item) => '${item.label} · ${item.equipment}',
    );
    if (!mounted || selected == null) return;
    await _change(
      () => _store.changeExercise(
        _store.newId(),
        snapshot,
        replacement: selected,
      ),
    );
  }

  Future<void> _skip(SessionExercise exercise) async {
    final snapshot = _session;
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Skip remaining sets?'),
        content: Text(
          '${exercise.exercise.label} will be marked skipped. Saved sets stay in your log.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Skip exercise'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;
    await _change(() => _store.changeExercise(_store.newId(), snapshot));
  }

  Future<void> _finish() async {
    final snapshot = _session;
    if (!snapshot.allSetsLogged) {
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Finish as partial?'),
          content: Text(
            '${snapshot.sets.length} logged sets will be saved with your elapsed workout time.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Keep workout open'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Finish partial'),
            ),
          ],
        ),
      );
      if (!mounted || approved != true) return;
    }
    final id = await _change(
      () => _store.finishWorkout(_store.newId(), snapshot),
    );
    if (mounted && id != null) _notice(context, 'Workout saved');
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    final current = session.current;
    final blocked = widget.decision?.canRecommend == false;
    final running = session.status == ActivityStatus.running;
    return _ActivityClock(
      ticking: running,
      builder: (context, now) {
        final rest = session.restAt(now);
        final time = _elapsed(session.timer.at(now));
        final restTime = _elapsed(
          Duration(seconds: (rest.inMilliseconds + 999) ~/ 1000),
        );
        return _Page(
          pageKey: 'workout-${session.id}',
          children: [
            _Heading(
              session.status.active ? 'Live workout' : 'Workout summary',
              kicker: '${session.gym} · ${session.focus.label}',
              back: true,
            ),
            _Stats([
              _Stat('Elapsed', time),
              _Stat('Sets logged', session.sets.length.toString()),
              _Stat('Status', session.status.label),
            ]),
            if (session.status.active) ...[
              if (blocked) _TrainingLimit(widget.decision!),
              if (current != null) ...[
                Text(
                  'Exercise ${session.exercises.indexOf(current) + 1} of ${session.exercises.length}',
                ),
                LinearProgressIndicator(
                  value:
                      (session.exercises.indexOf(current) + 1) /
                      session.exercises.length,
                ),
                _Section(current.exercise.label),
                _SetForm(
                  key: ValueKey((
                    current.id,
                    current.exercise,
                    session.loggedFor(current),
                    widget.last?.id,
                  )),
                  target: current,
                  number: session.loggedFor(current) + 1,
                  last: widget.last,
                  enabled:
                      !_working && running && !blocked && rest == Duration.zero,
                  onComplete: _saveSet,
                ),
                if (rest > Duration.zero) ...[
                  _Tile(
                    title: running ? 'Rest timer' : 'Rest paused',
                    subtitle: '$restTime remaining',
                    icon: Icons.timer_outlined,
                  ),
                  if (running)
                    _ButtonRow([
                      OutlinedButton(
                        onPressed: _working
                            ? null
                            : () => _change(
                                () => _store.adjustRest(
                                  _store.newId(),
                                  session,
                                  extensionSeconds: 30,
                                ),
                              ),
                        child: const Text('Add 30 sec'),
                      ),
                      OutlinedButton(
                        onPressed: _working
                            ? null
                            : () => _change(
                                () => _store.adjustRest(
                                  _store.newId(),
                                  session,
                                  extensionSeconds: 0,
                                ),
                              ),
                        child: const Text('End rest'),
                      ),
                    ]),
                ],
                _ButtonRow([
                  OutlinedButton(
                    onPressed: _working || session.loggedFor(current) > 0
                        ? null
                        : () => _swap(current),
                    child: const Text('Swap exercise'),
                  ),
                  OutlinedButton(
                    onPressed: _working ? null : () => _skip(current),
                    child: const Text('Skip exercise'),
                  ),
                ]),
              ] else
                _Note(
                  session.allSetsLogged
                      ? 'All planned sets logged.'
                      : 'No exercises remain. Review your saved sets.',
                ),
              _ButtonRow([
                OutlinedButton(
                  onPressed:
                      _working || (!running && blocked && current != null)
                      ? null
                      : () => _change(
                          () => _store.toggleWorkoutPause(
                            _store.newId(),
                            session,
                          ),
                        ),
                  child: Text(running ? 'Pause workout' : 'Resume workout'),
                ),
                OutlinedButton(
                  onPressed: _working
                      ? null
                      : () => _push(
                          context,
                          _IssueForm(
                            origin: 'workout',
                            workoutId: session.id,
                            exercise: current?.exercise,
                          ),
                          '/symptoms/new',
                        ),
                  child: const Text('Report pain'),
                ),
              ]),
              _AudioShortcut(),
              FilledButton(
                onPressed: _working ? null : _finish,
                child: const Text('Finish workout'),
              ),
            ] else
              _Tile(
                title: _date(session.day, format: 'd MMM y'),
                subtitle: 'Saved workout',
                icon: Icons.event_available_outlined,
              ),
            if (session.sets.isNotEmpty ||
                session.exercises.any((item) => item.skipped)) ...[
              const _Section('Workout log'),
              for (final exercise in session.exercises)
                if (session.loggedFor(exercise) > 0 || exercise.skipped)
                  _Tile(
                    title: exercise.exercise.label,
                    subtitle: [
                      if (exercise.original != exercise.exercise)
                        'Swapped from ${exercise.original.label}',
                      for (final set in session.sets.where(
                        (set) => set.exerciseId == exercise.id,
                      ))
                        '${set.reps} reps${set.loadKg == null ? '' : ' at ${amountText(set.loadKg!)} kg'}',
                      if (exercise.skipped) 'Remaining sets skipped',
                    ].join(' · '),
                    icon: Icons.check_circle_outline,
                  ),
            ],
          ],
        );
      },
    );
  }
}

class _SetForm extends StatefulWidget {
  const _SetForm({
    super.key,
    required this.target,
    required this.number,
    required this.enabled,
    required this.onComplete,
    this.last,
  });
  final SessionExercise target;
  final int number;
  final bool enabled;
  final Future<void> Function(int reps, double? load) onComplete;
  final LoggedSet? last;

  @override
  State<_SetForm> createState() => _SetFormState();
}

class _SetFormState extends State<_SetForm> {
  late final _reps = TextEditingController(
    text: (widget.last?.reps ?? widget.target.targetReps).toString(),
  );
  late final _load = TextEditingController(
    text: widget.last?.loadKg == null ? '' : amountText(widget.last!.loadKg!),
  );

  @override
  void dispose() {
    _reps.dispose();
    _load.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final reps = int.tryParse(_reps.text.trim());
    final loadText = _load.text.trim();
    final load = parseDecimal(loadText);
    if (reps == null || reps < 1 || (loadText.isNotEmpty && load == null)) {
      _notice(context, 'Enter whole reps and a valid load in kg.');
      return;
    }
    FocusScope.of(context).unfocus();
    await widget.onComplete(reps, load);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: _spaced([
      Text('Set ${widget.number} of ${widget.target.targetSets}'),
      _ButtonRow([
        _decimalField(_load, 'Load', unit: 'kg'),
        _decimalField(_reps, 'Reps'),
      ]),
      if (widget.last case final last?)
        Text(
          'Last logged · ${last.reps} reps${last.loadKg == null ? '' : ' at ${amountText(last.loadKg!)} kg'}',
          style: const TextStyle(color: _muted),
        ),
      FilledButton(
        onPressed: widget.enabled ? _save : null,
        child: const Text('Complete set'),
      ),
    ]),
  );
}
