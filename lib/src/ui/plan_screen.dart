part of 'app.dart';

String _movementSummary(Movement movement) => [
  if (movement.status != ActionStatus.rested) movement.focus.label,
  if (movement.minutes case final minutes?) '$minutes min',
  if (movement.start case final start?) _time(start),
  movement.status.label,
].join(' · ');

class _PlanScreen extends StatelessWidget {
  const _PlanScreen({required this.day});
  final String day;
  @override
  Widget build(BuildContext context) => _Data<DailyState>(
    query: ('plan', day),
    load: (store) => store.dailyState(day),
    builder: (context, data) {
      final movement = data.plan?.movement;
      final targets = data.profile.targets;
      final morningMovement = (movement?.start ?? 0) < 660;
      return _Page(
        children: [
          _Heading('Your day plan', kicker: _date(day), back: true),
          if (data.decision.issue case final issue?)
            _Tile(
              title: 'Review ${issue.areaLabel.toLowerCase()}',
              subtitle: 'The active report affects the planned movement.',
              icon: Icons.healing_outlined,
              attention: true,
              onTap: () => _openIssue(context, issue),
            )
          else if (data.decision.review == MovementReview.restrictions)
            _Note(
              'Movement limits · ${data.profile.restrictions}',
              attention: true,
            ),
          const _Section('Morning'),
          if (movement != null && morningMovement)
            _movementTile(context, data, movement),
          _mealTile(context, data, MealSlot.breakfast),
          const _Section('Midday and evening'),
          if (movement != null && !morningMovement)
            _movementTile(context, data, movement),
          _mealTile(context, data, MealSlot.lunch),
          _mealTile(context, data, MealSlot.dinner),
          if (targets.bedtime case final bedtime?)
            _Tile(
              title: 'Bedtime',
              subtitle: _time(bedtime),
              icon: Icons.bedtime_outlined,
            ),
          _Tile(
            title: 'Hydration',
            subtitle: '${data.waterMl} ml logged',
            icon: Icons.water_drop_outlined,
            onTap: () => _openWater(context),
          ),
          if (movement != null &&
              movement.status != ActionStatus.rested &&
              movement.status != ActionStatus.done)
            FilledButton(
              onPressed: () => _openPlanB(context, data),
              child: const Text('Review Plan B'),
            ),
          if (data.plan == null)
            _Tile(
              title: 'Set a training routine',
              subtitle: 'Choose days and session length',
              icon: Icons.fitness_center,
              onTap: () => _push(
                context,
                _RoutineEditor(profile: data.profile),
                '/settings/routine',
              ),
            ),
          const _Section('Daily targets'),
          _Tile(
            title: targets.isEmpty
                ? 'Set personal targets'
                : 'Confirmed targets',
            subtitle: targets.isEmpty ? 'Optional' : _targetSummary(targets),
            icon: Icons.flag_outlined,
            onTap: () => _push(
              context,
              _TargetsEditor(profile: data.profile),
              '/settings/targets',
            ),
          ),
          if ((data.plan?.revision ?? 0) > 1)
            _Tile(
              title: 'Plan history',
              subtitle: data.plan!.reason,
              icon: Icons.history,
              onTap: () =>
                  _push(context, _PlanHistory(day: day), '/today/plan/history'),
            ),
        ],
      );
    },
  );

  Widget _movementTile(
    BuildContext context,
    DailyState data,
    Movement movement,
  ) => _Tile(
    title: movement.title,
    subtitle: _movementSummary(movement),
    icon: Icons.fitness_center,
    attention: data.decision.issue != null,
    onTap: () =>
        _push(context, _MovementScreen(day: day), '/today/plan/movement'),
  );

  Widget _mealTile(BuildContext context, DailyState data, MealSlot slot) {
    final count = data.meals.where((meal) => meal.slot == slot).length;
    final suggestion = data.mealPlan.meals[slot];
    return _Tile(
      title: slot.label,
      subtitle: count == 0
          ? (suggestion == null
                ? 'Flexible · Log a meal'
                : '${suggestion.name} · Planned')
          : '$count logged · Open diary',
      icon: Icons.restaurant_outlined,
      onTap: () => count == 0
          ? (suggestion == null
                ? _startFood(context, day, slot)
                : _openSuggestion(context, day, slot, suggestion))
          : _Tabs.of(
              context,
            ).open(1, _DiaryScreen(initialDay: day), '/food/date'),
    );
  }
}

String _targetSummary(Targets targets) => [
  if (targets.energy case final value?) '$value kcal',
  if (targets.protein case final value?) '$value g protein',
  if (targets.water case final value?) '$value ml water',
  if (targets.activity case final value?) '$value min activity',
  if (targets.bedtime case final value?) '${_time(value)} bedtime',
].join(' · ');

class _MovementScreen extends StatelessWidget {
  const _MovementScreen({required this.day});
  final String day;
  @override
  Widget build(BuildContext context) => _Data<DailyState>(
    query: ('movement', day),
    load: (store) => store.dailyState(day),
    builder: (context, data) {
      final plan = data.plan;
      final movement = plan?.movement;
      final store = _AppScope.read(context);
      if (plan == null || movement == null) {
        return const _Page(
          children: [
            _Heading('Movement', back: true),
            _Note('No session is scheduled for this day.'),
          ],
        );
      }
      return _Page(
        children: [
          _Heading(movement.title, kicker: _date(day), back: true),
          _Tile(
            title: movement.status.label,
            subtitle: _movementSummary(movement),
            icon: Icons.fitness_center,
          ),
          if (data.decision.issue case final issue?)
            _Tile(
              title: 'Update pain report',
              subtitle: '${issue.areaLabel} · Review before moving',
              icon: Icons.healing_outlined,
              attention: true,
              onTap: () => _openIssue(context, issue),
            )
          else if (data.decision.review == MovementReview.newReport)
            _Note(
              'Add the details of the pain or strain you reported in your check-in.',
              attention: true,
            )
          else if (data.decision.review == MovementReview.restrictions)
            _Note(data.profile.restrictions, attention: true),
          if (movement.status != ActionStatus.rested)
            _Data(
              query: ('movement workout', movement.id),
              load: (store) async =>
                  (workout: await store.workoutForAction(movement.id)),
              builder: (context, data) {
                final workout = data.workout;
                if (workout == null && movement.status == ActionStatus.done) {
                  return const SizedBox.shrink();
                }
                return _Tile(
                  title: workout == null
                      ? 'Preview workout'
                      : workout.status.active
                      ? 'Resume workout'
                      : 'View workout log',
                  icon: Icons.fitness_center,
                  onTap: () => workout == null
                      ? _previewWorkout(context, day)
                      : _openWorkout(context, workout.id),
                );
              },
            ),
          if (movement.status != ActionStatus.rested) ...[
            _Tile(
              title: 'Report pain or strain',
              icon: Icons.healing_outlined,
              onTap: () => _push(
                context,
                const _IssueForm(origin: 'plan'),
                '/symptoms/new',
              ),
            ),
            _Tile(
              title: 'Record session status',
              subtitle: 'Done, partial or missed',
              icon: Icons.task_alt,
              onTap: () async {
                final status =
                    await _sheetChoice(context, 'Session status', const [
                      ActionStatus.done,
                      ActionStatus.partial,
                      ActionStatus.missed,
                      ActionStatus.planned,
                    ], (status) => status.label);
                if (status == null || !context.mounted) return;
                await _attempt(
                  context,
                  () => store.recordMovement(store.newId(), plan, status),
                );
              },
            ),
            if (movement.status != ActionStatus.done)
              FilledButton(
                onPressed: () => _openPlanB(context, data),
                child: const Text('Review Plan B'),
              ),
          ],
        ],
      );
    },
  );
}

Future<void> _openPlanB(BuildContext context, DailyState data) async {
  final plan = data.plan;
  final movement = plan?.movement;
  if (plan == null || movement == null) return;
  final blocked =
      movementDecision(
        movement,
        data.issues,
        data.checkIn,
        data.profile.restrictions,
        reportedToday: data.reportedToday,
        revising: true,
      ).canRecommend ==
      false;
  final change = await _sheetChoice(context, 'Plan B', [
    if (!blocked && (movement.minutes ?? 60) > 1) PlanChange.shorten,
    if (!blocked) PlanChange.move,
    PlanChange.rest,
  ], (option) => option.label);
  if (change == null || !context.mounted) return;
  await _push(
    context,
    _PlanChangeScreen(plan: plan, change: change),
    '/today/plan/review',
  );
}

class _PlanChangeScreen extends StatefulWidget {
  const _PlanChangeScreen({required this.plan, required this.change});
  final DayPlan plan;
  final PlanChange change;
  @override
  State<_PlanChangeScreen> createState() => _PlanChangeScreenState();
}

class _PlanChangeScreenState extends State<_PlanChangeScreen> {
  late final _reason = TextEditingController(
    text: switch (widget.change) {
      PlanChange.shorten => 'Short on time',
      PlanChange.move => 'Schedule changed',
      PlanChange.rest => 'Rest chosen',
    },
  );
  late final _minutes = TextEditingController(
    text:
        ((widget.plan.movement!.minutes ?? 30) > 20
                ? 20
                : widget.plan.movement!.minutes! - 1)
            .toString(),
  );
  int? _start;
  bool _saving = false;
  String? _operation;

  @override
  void dispose() {
    _reason.dispose();
    _minutes.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final store = _AppScope.read(context);
    final saved = await _attempt(
      context,
      () => store.revisePlan(
        operation: _operation ??= store.newId(),
        expected: widget.plan,
        change: widget.change,
        reason: _reason.text,
        shorterMinutes: int.tryParse(_minutes.text.trim()),
        newStart: _start,
      ),
    );
    if (!mounted) return;
    if (saved != null) {
      Navigator.pop(context);
      _notice(context, 'Plan updated');
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      _Heading('Review Plan B', kicker: _date(widget.plan.day), back: true),
      _Section('Current session'),
      _Tile(
        title: widget.plan.movement!.title,
        subtitle: _movementSummary(widget.plan.movement!),
        icon: Icons.fitness_center,
      ),
      _Section(widget.change.label),
      if (widget.change == PlanChange.shorten)
        TextField(
          controller: _minutes,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'New duration',
            suffixText: 'min',
          ),
        ),
      if (widget.change == PlanChange.move)
        _Tile(
          title: _start == null ? 'Choose a time later today' : _time(_start!),
          icon: Icons.schedule,
          onTap: () async {
            final now = _AppScope.read(context).clock.minuteOfDay;
            final time = await _chooseTime(
              context,
              _start ?? (now + 60).clamp(0, 1439),
            );
            if (time != null && mounted) setState(() => _start = time);
          },
        ),
      if (widget.change == PlanChange.rest)
        const _Note(
          'Set this session to rest. See the previous plan and its status in Plan history.',
        ),
      TextField(
        controller: _reason,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(labelText: 'Reason for the change'),
      ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: const Text('Apply change'),
      ),
    ],
  );
}

class _PlanHistory extends StatelessWidget {
  const _PlanHistory({required this.day});
  final String day;
  @override
  Widget build(BuildContext context) => _Data<List<DayPlan>>(
    query: ('plan history', day),
    load: (store) => store.planHistory(day),
    builder: (context, plans) => _Page(
      children: [
        _Heading('Plan history', kicker: _date(day), back: true),
        for (final (index, plan) in plans.indexed)
          _Tile(
            title: index == 0 ? 'Current · ${plan.reason}' : plan.reason,
            subtitle: plan.movement == null
                ? 'No session planned'
                : _movementSummary(plan.movement!),
            icon: Icons.event_note_outlined,
          ),
      ],
    ),
  );
}
