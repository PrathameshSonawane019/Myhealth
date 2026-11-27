part of 'app.dart';

void _openWorkout(BuildContext context, String id) =>
    _push(context, _WorkoutScreen(id), '/train/session/$id');

void _previewWorkout(
  BuildContext context,
  String day, {
  bool shorter = false,
}) => _push(
  context,
  _WorkoutPreview(day: day, shorter: shorter),
  '/train/preview',
);

class _ActivityShortcuts extends StatelessWidget {
  const _ActivityShortcuts({required this.day});
  final String day;

  @override
  Widget build(BuildContext context) => _Data(
    query: ('today activity', day),
    load: (store) async => (
      workout: await store.activeWorkout(),
      walk: await store.activeWalk(),
      lastWalk: (await store.walksBetween(
        day,
        day,
      )).where((walk) => !walk.status.active).firstOrNull,
    ),
    builder: (context, data) => Column(
      children: _spaced([
        if (data.workout case final workout?)
          _Tile(
            title: 'Resume workout',
            subtitle: '${workout.gym} · ${workout.status.label}',
            icon: Icons.fitness_center,
            onTap: () => _openWorkout(context, workout.id),
          ),
        _Tile(
          title: data.walk == null ? 'Walk and listen' : 'Resume timed walk',
          subtitle:
              data.walk?.status.label ??
              (data.lastWalk == null
                  ? 'Start a timed walk'
                  : 'Today · ${_elapsed(data.lastWalk!.timer.at(_AppScope.read(context).clock.now))} walked'),
          icon: Icons.directions_walk,
          onTap: () => _openWalk(context),
        ),
        _AudioShortcut(),
      ]),
    ),
  );
}

class _TrainScreen extends StatefulWidget {
  const _TrainScreen();
  @override
  State<_TrainScreen> createState() => _TrainScreenState();
}

class _TrainScreenState extends State<_TrainScreen> {
  String? _selected;

  @override
  Widget build(BuildContext context) {
    final today = _AppScope.watch(context).clock.today;
    final day = _selected ?? today;
    final week = BerlinClock.shiftDay(
      day,
      1 - BerlinClock.parseDay(day).weekday,
    );
    return _Data(
      query: ('training week', week, today),
      load: (store) async => (
        days: await store.trainingWeek(week),
        profile: await store.profile(),
        active: await store.activeWorkout(),
      ),
      builder: (context, data) {
        final selected = data.days.singleWhere((item) => item.day == day);
        final plan = selected.plan;
        final routine = data.profile.routine;
        final movement =
            plan?.movement ??
            (plan == null && selected.routineScheduled
                ? Movement(
                    id: '',
                    gym: routine.gym,
                    focus: routine.focus,
                    status: ActionStatus.planned,
                    minutes: routine.minutes,
                    start: routine.start,
                  )
                : null);
        final recorded = selected.workout;
        final template = movement == null
            ? null
            : WorkoutTemplate.forMovement(movement);
        return _Page(
          children: [
            _Heading(
              'Training week',
              kicker: _date(day),
              action: _SquareButton(
                icon: Icons.tune,
                label: 'Training routine',
                onPressed: () => _push(
                  context,
                  _RoutineEditor(profile: data.profile),
                  '/settings/routine',
                ),
              ),
            ),
            _ButtonRow([
              OutlinedButton(
                onPressed: () =>
                    setState(() => _selected = BerlinClock.shiftDay(day, -7)),
                child: const Text('Previous week'),
              ),
              OutlinedButton(
                onPressed: () =>
                    setState(() => _selected = BerlinClock.shiftDay(day, 7)),
                child: const Text('Next week'),
              ),
            ]),
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                for (final item in data.days)
                  _Choice(
                    value: item.day,
                    label: _date(item.day, format: 'EEE d'),
                    selected: item.day == day,
                    onTap: (date) => setState(() => _selected = date),
                  ),
              ],
            ),
            if (data.active case final active? when active.id != recorded?.id)
              _Tile(
                title: 'Resume workout',
                subtitle: '${_date(active.day)} · ${active.status.label}',
                icon: Icons.play_circle_outline,
                onTap: () => _openWorkout(context, active.id),
              ),
            if (recorded != null ||
                movement != null && movement.status != ActionStatus.rested)
              _Hero(
                label:
                    recorded?.status.label.toUpperCase() ??
                    movement!.status.label.toUpperCase(),
                title: recorded?.focus.label ?? movement!.focus.label,
                detail: recorded == null
                    ? '${movement!.gym} · ${_movementSummary(movement)}'
                    : '${recorded.gym} · ${recorded.sets.length} sets logged',
                actions: [
                  FilledButton(
                    style: _onHero(),
                    onPressed: () => recorded == null
                        ? _previewWorkout(context, day)
                        : _openWorkout(context, recorded.id),
                    child: Text(
                      recorded == null
                          ? 'Review session'
                          : recorded.status.active
                          ? 'Resume workout'
                          : 'View workout',
                    ),
                  ),
                  if (recorded == null &&
                      movement!.awaitsReview &&
                      day == today &&
                      WorkoutTemplate.shorterMinutes(movement) != null)
                    OutlinedButton(
                      style: _heroOutline(),
                      onPressed: () =>
                          _previewWorkout(context, day, shorter: true),
                      child: const Text('Short workout'),
                    ),
                ],
              )
            else
              _Tile(
                title: plan?.source == 'training_move_out'
                    ? 'Session moved'
                    : movement?.status.label ??
                          (day.compareTo(today) < 0
                              ? 'No session recorded'
                              : 'No workout scheduled'),
                subtitle: plan?.source == 'training_move_out'
                    ? plan!.reason
                    : data.profile.confirmedRoutine
                    ? null
                    : 'Confirm your weekly routine to plan sessions',
                icon: Icons.event_outlined,
                onTap: data.profile.confirmedRoutine
                    ? null
                    : () => _push(
                        context,
                        _RoutineEditor(profile: data.profile),
                        '/settings/routine',
                      ),
              ),
            if (template != null &&
                recorded == null &&
                movement!.status != ActionStatus.rested) ...[
              const _Section('Exercises'),
              for (final exercise in template.exercises)
                _Tile(
                  title: exercise.label,
                  subtitle: '${template.sets} sets · ${exercise.equipment}',
                  icon: Icons.fitness_center,
                  onTap: () => _previewWorkout(context, day),
                ),
            ],
            _Tile(
              title: 'Walk and listen',
              subtitle: 'Timed walk',
              icon: Icons.directions_walk,
              onTap: () => _openWalk(context),
            ),
            _AudioShortcut(),
            _Tile(
              title: 'Pain and strain',
              icon: Icons.healing_outlined,
              onTap: () => _push(context, const _IssuesScreen(), '/symptoms'),
            ),
          ],
        );
      },
    );
  }
}

class _WorkoutPreview extends StatefulWidget {
  const _WorkoutPreview({required this.day, required this.shorter});
  final String day;
  final bool shorter;
  @override
  State<_WorkoutPreview> createState() => _WorkoutPreviewState();
}

class _WorkoutPreviewState extends State<_WorkoutPreview> {
  bool _starting = false;

  Future<void> _begin(DayPlan plan) async {
    final store = _AppScope.read(context);
    setState(() => _starting = true);
    final id = await _attempt(
      context,
      () => store.startWorkout(store.newId(), plan, shorter: widget.shorter),
    );
    if (!mounted) return;
    setState(() => _starting = false);
    if (id != null) {
      await _pushReplacement(context, _WorkoutScreen(id), '/train/session/$id');
    }
  }

  @override
  Widget build(BuildContext context) => _Data(
    query: ('workout preview', widget.day),
    load: (store) async {
      final plan = await store.ensurePlan(widget.day);
      final move = plan?.movement;
      return (
        plan: plan,
        decision: move == null ? null : await store.trainingSafety(move),
        recorded: move == null ? null : await store.workoutForAction(move.id),
      );
    },
    builder: (context, data) {
      final today = _AppScope.read(context).clock.today;
      final plan = data.plan;
      final move = plan?.movement;
      final recorded = data.recorded;
      final allowed =
          move != null &&
          move.status != ActionStatus.done &&
          move.status != ActionStatus.rested;
      if (plan == null || move == null) {
        return const _Page(
          children: [
            _Heading('Session', back: true),
            _Note('No workout is scheduled for this day.'),
          ],
        );
      }
      final shortMinutes = widget.shorter
          ? WorkoutTemplate.shorterMinutes(move)
          : null;
      final preview = shortMinutes == null
          ? move
          : Movement(
              id: move.id,
              gym: move.gym,
              focus: move.focus,
              status: move.status,
              start: move.start,
              minutes: shortMinutes,
            );
      final template = WorkoutTemplate.forMovement(preview);
      return _Page(
        children: [
          _Heading(
            shortMinutes == null ? 'Session preview' : 'Short workout',
            kicker: '${_date(widget.day)} · ${move.gym}',
            back: true,
          ),
          _Tile(
            title: move.focus.label,
            subtitle: [
              if (preview.minutes case final minutes?) '$minutes min planned',
              '${template.exercises.length} exercises',
              move.status.label,
            ].join(' · '),
            icon: Icons.fitness_center,
          ),
          if (recorded == null && allowed) ...[
            if (data.decision case final decision? when !decision.canRecommend)
              _TrainingLimit(decision),
            for (final exercise in template.exercises)
              _Tile(
                title: exercise.label,
                subtitle:
                    '${template.sets} sets · ${template.reps} planned reps · ${exercise.equipment}',
                icon: Icons.fitness_center,
              ),
            if (widget.day == today && data.decision?.canRecommend == true)
              FilledButton(
                onPressed: _starting ? null : () => _begin(plan),
                child: Text(
                  shortMinutes == null
                      ? 'Start workout'
                      : 'Start short workout',
                ),
              ),
            if (widget.day == today &&
                !widget.shorter &&
                WorkoutTemplate.shorterMinutes(move) != null &&
                data.decision?.canRecommend == true)
              OutlinedButton(
                onPressed: () =>
                    _previewWorkout(context, widget.day, shorter: true),
                child: const Text('Preview short workout'),
              ),
            if (widget.day.compareTo(today) >= 0 &&
                data.decision?.canRecommend == true &&
                !widget.shorter)
              OutlinedButton(
                onPressed: () =>
                    _push(context, _MoveWorkoutScreen(plan), '/train/move'),
                child: const Text('Move session'),
              ),
          ] else if (recorded != null)
            FilledButton(
              onPressed: () => _openWorkout(context, recorded.id),
              child: Text(
                recorded.status.active ? 'Resume workout' : 'View workout',
              ),
            ),
          _Tile(
            title: 'Open day plan',
            icon: Icons.event_note_outlined,
            onTap: () => _openPlan(context, widget.day),
          ),
        ],
      );
    },
  );
}

Future<T?> _pushReplacement<T>(
  BuildContext context,
  Widget widget,
  String route,
) => Navigator.of(context).pushReplacement<T, void>(
  MaterialPageRoute(
    builder: (_) => widget,
    settings: RouteSettings(name: route),
  ),
);

class _TrainingLimit extends StatelessWidget {
  const _TrainingLimit(this.decision);
  final MovementDecision decision;

  @override
  Widget build(BuildContext context) {
    if (decision.issue case final issue?) {
      return _Tile(
        title: 'Review pain or strain',
        subtitle: issue.areaLabel,
        icon: Icons.healing_outlined,
        attention: true,
        onTap: () => _openIssue(context, issue),
      );
    }
    if (decision.review == MovementReview.newReport) {
      return _Tile(
        title: 'Add a pain report',
        subtitle: 'Review your check-in before starting',
        icon: Icons.healing_outlined,
        attention: true,
        onTap: () => _push(
          context,
          const _IssueForm(origin: 'training'),
          '/symptoms/new',
        ),
      );
    }
    return const _Note(
      'Review your saved movement limits before continuing.',
      attention: true,
    );
  }
}

class _MoveWorkoutScreen extends StatefulWidget {
  const _MoveWorkoutScreen(this.plan);
  final DayPlan plan;
  @override
  State<_MoveWorkoutScreen> createState() => _MoveWorkoutScreenState();
}

class _MoveWorkoutScreenState extends State<_MoveWorkoutScreen> {
  late String _day = widget.plan.day;
  late TimeOfDay _timeOfSession = _timeOfDay(
    widget.plan.movement?.start ?? 1020,
  );
  bool _saving = false;

  Future<void> _review() async {
    if (_saving) return;
    final store = _AppScope.read(context);
    setState(() => _saving = true);
    try {
      final preview = await _attempt(
        context,
        () => store.previewTrainingMove(
          widget.plan,
          _day,
          _timeOfSession.hour * 60 + _timeOfSession.minute,
        ),
      );
      if (!mounted || preview == null) return;
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Confirm session move'),
          content: Text(
            '${_date(preview.from.day)} → ${_date(preview.toDay)} at ${_time(preview.minute)}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Confirm move'),
            ),
          ],
        ),
      );
      if (!mounted || approved != true) return;
      final result = await _attempt(
        context,
        () => store.moveTraining(store.newId(), preview),
      );
      if (mounted && result != null) {
        _notice(context, 'Session moved');
        Navigator.pop(context);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      _Heading('Move session', kicker: _date(widget.plan.day), back: true),
      _Tile(
        title: 'Choose day',
        subtitle: _date(_day),
        icon: Icons.event_outlined,
        onTap: _saving
            ? null
            : () async {
                final today = BerlinClock.parseDay(
                  _AppScope.read(context).clock.today,
                );
                final date = await showDatePicker(
                  context: context,
                  initialDate: BerlinClock.parseDay(_day),
                  firstDate: today,
                  lastDate: DateTime(2100),
                );
                if (mounted && date != null) {
                  setState(() => _day = BerlinClock.civilDay(date));
                }
              },
      ),
      _Tile(
        title: 'Choose time',
        subtitle: _time(_timeOfSession.hour * 60 + _timeOfSession.minute),
        icon: Icons.schedule,
        onTap: _saving
            ? null
            : () async {
                final time = await showTimePicker(
                  context: context,
                  initialTime: _timeOfSession,
                );
                if (mounted && time != null) {
                  setState(() => _timeOfSession = time);
                }
              },
      ),
      FilledButton(
        onPressed: _saving ? null : _review,
        child: const Text('Preview move'),
      ),
    ],
  );
}
