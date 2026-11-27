part of 'app.dart';

class _TodayScreen extends StatelessWidget {
  const _TodayScreen();

  @override
  Widget build(BuildContext context) {
    final store = _AppScope.watch(context);
    final day = store.clock.today;
    return _Data<DailyState>(
      query: ('today', day),
      load: (store) => store.dailyState(day),
      builder: (context, data) {
        final minute = store.clock.minuteOfDay;
        final morning = data.checkIn.leadsToday(
          minute,
          data.profile.routine.morningEnd,
        );
        final totals = DiaryTotals(data.meals);
        final greeting = switch (minute) {
          < 720 => 'Good morning',
          < 1080 => 'Good afternoon',
          _ => 'Good evening',
        };
        return _Page(
          pageKey: 'today',
          children: [
            _Heading(
              '$greeting, ${data.profile.name}',
              kicker: _date(day),
              action: _SquareButton(
                icon: Icons.tune,
                label: 'Settings',
                onPressed: () =>
                    _push(context, const _SettingsScreen(), '/settings'),
              ),
            ),
            if (morning) ...[
              _Hero(
                label: 'MORNING CHECK-IN',
                title: 'How do you feel?',
                detail: 'Body · Mood · Hunger',
                actions: [
                  FilledButton(
                    style: _onHero(),
                    onPressed: () => _openCheckIn(context, day),
                    child: const Text('Check in'),
                  ),
                  OutlinedButton(
                    style: _heroOutline(),
                    onPressed: () => _attempt(
                      context,
                      () => store.dismissCheckIn(
                        store.newId(),
                        day,
                        skipped: true,
                      ),
                    ),
                    child: const Text('Skip for now'),
                  ),
                ],
              ),
              _PlanPreview(day: day, data: data),
            ] else ...[
              _NextAction(day: day, data: data),
              _Tile(
                icon: Icons.favorite_border,
                title: 'Quick check-in',
                subtitle: data.checkIn.answers.isEmpty
                    ? 'How do you feel?'
                    : _answerSummary(data.checkIn),
                onTap: () => _openCheckIn(context, day),
              ),
            ],
            _Stats([
              _Stat(
                'Food logged',
                _loggedValue(totals, Nutrient.energy),
                onTap: () => _Tabs.of(context).select(1),
              ),
              _Stat('Protein', _loggedValue(totals, Nutrient.protein)),
              const _Stat('Steps', 'Unknown'),
              _Stat(
                'Water',
                '${data.waterMl} ml',
                accent: true,
                onTap: () => _openWater(context),
              ),
            ]),
            _ButtonRow([
              OutlinedButton(
                onPressed: () => _startFood(context, day, MealSlot.at(minute)),
                child: const Text('Log food'),
              ),
              OutlinedButton(
                onPressed: () => _openSuggestions(context),
                child: const Text('Plan my meals'),
              ),
            ]),
            _Tile(
              title: 'View day plan',
              subtitle: 'Meals, movement and hydration',
              icon: Icons.event_note_outlined,
              onTap: () => _openPlan(context, day),
            ),
            _Tile(
              title: 'Pain and strain',
              subtitle: data.issues.isEmpty
                  ? 'Report an issue or see history'
                  : '${data.issues.length} active · ${data.issues.first.areaLabel}',
              icon: Icons.healing_outlined,
              attention: data.issues.isNotEmpty,
              onTap: () => _push(context, const _IssuesScreen(), '/symptoms'),
            ),
            if (!data.profile.setupComplete)
              _Tile(
                title: 'Finish setup',
                subtitle: 'Continue at step ${data.profile.step + 1}',
                icon: Icons.tune,
                onTap: () => _push(context, const _SetupResume(), '/setup'),
              ),
            Text(
              data.plan == null
                  ? 'Local diary · Europe/Berlin'
                  : 'Plan saved ${_date(store.clock.dayOf(data.plan!.createdAt), format: 'd MMM')} at ${_time(store.clock.minuteAt(data.plan!.createdAt))} · Europe/Berlin',
              style: const TextStyle(color: _muted, fontSize: 12),
            ),
          ],
        );
      },
    );
  }
}

String _loggedValue(DiaryTotals totals, Nutrient nutrient) {
  final value = totals.value(nutrient);
  return totals.meals == 0 ? '—' : nutrient.display(value);
}

String _answerSummary(CheckIn checkIn) => CheckField.values
    .map(
      (field) =>
          '${field.label} ${checkIn.answers[field]?.label.toLowerCase() ?? 'unknown'}',
    )
    .join(' · ');

void _openCheckIn(BuildContext context, String day) =>
    _push(context, _CheckInScreen(day: day), '/today/check-in');
void _openPlan(BuildContext context, String day) =>
    _push(context, _PlanScreen(day: day), '/today/plan');
void _openWater(BuildContext context) =>
    _push(context, const _HydrationScreen(), '/today/hydration');
void _openIssue(BuildContext context, Issue issue) =>
    _push(context, _IssueScreen(id: issue.id), '/symptoms/${issue.id}');

class _NextAction extends StatelessWidget {
  const _NextAction({required this.day, required this.data});
  final String day;
  final DailyState data;

  @override
  Widget build(BuildContext context) {
    final movement = data.plan?.movement;
    final decision = data.decision;
    final clock = _AppScope.read(context).clock;
    final meal = MealSlot.at(clock.minuteOfDay);
    final plannedMeal = data.mealPlan.meals[meal];
    final unlogged = !data.meals.any((entry) => entry.slot == meal);
    final issue = decision.issue;
    final (
      :title,
      :detail,
      :action,
      :open,
      :attention,
    ) = switch (decision.review) {
      MovementReview.issue => (
        title:
            issue!.input.area == BodyArea.unsure ||
                issue.input.area == BodyArea.other
            ? 'Review pain or strain'
            : 'How does your ${issue.areaLabel.toLowerCase()} feel?',
        detail:
            'Review the active report before ${movement!.title.toLowerCase()}.',
        action: 'Update pain report',
        open: () => _openIssue(context, issue),
        attention: true,
      ),
      MovementReview.newReport => (
        title: 'Review how you’re moving',
        detail:
            'You marked pain or strain in your check-in. Add the details before the planned session.',
        action: 'Report pain or strain',
        open: () =>
            _push(context, const _IssueForm(origin: 'today'), '/symptoms/new'),
        attention: true,
      ),
      MovementReview.restrictions => (
        title: 'Review your movement limits',
        detail: 'Your saved restrictions apply to today’s session.',
        action: 'Open day plan',
        open: () => _openPlan(context, day),
        attention: true,
      ),
      MovementReview.ready => (
        title: movement!.title,
        detail: _movementSummary(movement),
        action: 'Review session',
        open: () =>
            _push(context, _MovementScreen(day: day), '/today/plan/movement'),
        attention: false,
      ),
      MovementReview.finished when unlogged => (
        title: plannedMeal?.name ?? meal.label,
        detail: plannedMeal == null
            ? 'Log a meal and confirm the portion you ate.'
            : '${meal.label} · Planned',
        action: plannedMeal == null
            ? 'Log ${meal.label.toLowerCase()}'
            : 'Review planned meal',
        open: () => plannedMeal == null
            ? _startFood(context, day, meal)
            : _openSuggestion(context, day, meal, plannedMeal),
        attention: false,
      ),
      MovementReview.finished => (
        title: 'Your day plan is ready',
        detail: 'Review your timeline, food and water.',
        action: 'Open day plan',
        open: () => _openPlan(context, day),
        attention: false,
      ),
    };
    return _Hero(
      label: 'YOUR NEXT ACTION',
      title: title,
      detail: detail,
      attention: attention,
      actions: [
        FilledButton(onPressed: open, style: _onHero(), child: Text(action)),
      ],
    );
  }
}

class _PlanPreview extends StatelessWidget {
  const _PlanPreview({required this.data, required this.day});
  final DailyState data;
  final String day;

  @override
  Widget build(BuildContext context) {
    final movement = data.plan?.movement;
    final attention = [
      MovementReview.issue,
      MovementReview.newReport,
      MovementReview.restrictions,
    ].contains(data.decision.review);
    return _Tile(
      title: attention
          ? 'Movement needs review'
          : switch (movement?.start) {
              final start? when movement!.status == ActionStatus.planned =>
                'Planned for ${_time(start)}',
              _ => 'Your day plan',
            },
      subtitle: movement == null
          ? 'Meals and hydration'
          : '${movement.title} · ${_movementSummary(movement)}',
      icon: movement == null
          ? Icons.calendar_today_outlined
          : Icons.fitness_center,
      attention: attention,
      onTap: () => _openPlan(context, day),
    );
  }
}

class _CheckInScreen extends StatefulWidget {
  const _CheckInScreen({required this.day});
  final String day;
  @override
  State<_CheckInScreen> createState() => _CheckInScreenState();
}

class _CheckInScreenState extends State<_CheckInScreen> {
  final _pending = <CheckField>{};
  bool _leaving = false;

  Future<void> _answer(CheckChoice choice) async {
    if (_leaving || _pending.contains(choice.field)) return;
    final store = _AppScope.read(context);
    setState(() => _pending.add(choice.field));
    final saved = await _attempt(
      context,
      () => store.answerCheckIn(store.newId(), widget.day, choice),
    );
    if (!mounted) return;
    setState(() => _pending.remove(choice.field));
    if (saved != null && choice == CheckChoice.pain) {
      await _push(
        context,
        const _IssueForm(origin: 'check_in'),
        '/symptoms/new',
      );
    }
  }

  Future<void> _continue() async {
    if (_leaving || _pending.isNotEmpty) return;
    setState(() => _leaving = true);
    final store = _AppScope.read(context);
    final saved = await _attempt(
      context,
      () => store.dismissCheckIn(store.newId(), widget.day, skipped: false),
    );
    if (!mounted) return;
    if (saved == null) {
      setState(() => _leaving = false);
      return;
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/today/plan'),
        builder: (_) => _PlanScreen(day: widget.day),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _Data<DailyState>(
    query: ('check-in', widget.day),
    load: (store) => store.dailyState(widget.day),
    builder: (context, data) => _Page(
      children: [
        const _Heading('How do you feel?', kicker: 'Today', back: true),
        for (final field in CheckField.values) ...[
          _Section(field.label),
          Wrap(
            spacing: 6,
            runSpacing: 5,
            children: [
              for (final choice in field.choices)
                _Choice(
                  value: choice,
                  label: choice.label,
                  selected: data.checkIn.answers[field] == choice,
                  attention: choice == CheckChoice.pain,
                  onTap: _leaving || _pending.contains(field) ? null : _answer,
                ),
            ],
          ),
        ],
        _PlanPreview(day: widget.day, data: data),
        if (data.checkIn.answers[CheckField.body] == CheckChoice.tired &&
            data.plan?.movement != null &&
            data.decision.canRecommend)
          _Tile(
            title: 'Would a shorter session fit?',
            subtitle: 'Preview a change in Plan B.',
            icon: Icons.timer_outlined,
            onTap: () => _openPlanB(context, data),
          )
        else
          const _Note(
            'Your answers save as you tap. You can update them later.',
          ),
        FilledButton(
          onPressed: _leaving || _pending.isNotEmpty ? null : _continue,
          child: const Text('See my plan'),
        ),
      ],
    ),
  );
}

class _TrainScreen extends StatelessWidget {
  const _TrainScreen();
  @override
  Widget build(BuildContext context) => _Data<Profile>(
    query: 'train',
    load: (store) => store.profile(),
    builder: (context, profile) {
      final clock = _AppScope.read(context).clock;
      final routine = profile.routine;
      return _Page(
        children: [
          const _Heading('Training routine'),
          _Tile(
            title: 'Today’s movement',
            subtitle: 'Review the session or choose Plan B',
            icon: Icons.fitness_center,
            onTap: () => _openPlan(context, clock.today),
          ),
          _Tile(
            title: routine.gym,
            subtitle: profile.confirmedRoutine
                ? routine.days.isEmpty
                      ? 'Flexible week'
                      : _weekdayLabels(routine.days).join(' · ')
                : 'Choose your training days and available time',
            icon: Icons.calendar_today_outlined,
            onTap: () => _push(
              context,
              _RoutineEditor(profile: profile),
              '/settings/routine',
            ),
          ),
          _Tile(
            title: 'Pain and strain',
            subtitle: 'Reports and movement impact',
            icon: Icons.healing_outlined,
            onTap: () => _push(context, const _IssuesScreen(), '/symptoms'),
          ),
        ],
      );
    },
  );
}

class _ProgressScreen extends StatelessWidget {
  const _ProgressScreen();
  @override
  Widget build(BuildContext context) => _Data<List<Measurement>>(
    query: 'measurements',
    load: (store) => store.measurements(),
    builder: (context, records) => _Page(
      children: [
        const _Heading('Progress'),
        _Tile(
          title: 'Review my week',
          subtitle: 'Coverage and an optional AI draft',
          icon: Icons.calendar_view_week_outlined,
          onTap: () =>
              _push(context, const _WeeklyScreen(), '/progress/weekly'),
        ),
        FilledButton(
          onPressed: () => _push(
            context,
            const _MeasurementEditor(),
            '/progress/measurements',
          ),
          child: const Text('Add measurements'),
        ),
        const _Section('Measurement history'),
        if (records.isEmpty)
          const _Note('Add a measurement to start your history.'),
        for (final record in records)
          _Tile(
            title: '${record.metric.label} · ${record.display}',
            subtitle:
                '${_date(record.day, format: 'd MMM y')} · ${record.source}',
            icon: Icons.straighten,
          ),
      ],
    ),
  );
}
