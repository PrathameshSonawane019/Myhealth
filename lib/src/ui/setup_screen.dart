part of 'app.dart';

class _SetupScreen extends StatelessWidget {
  const _SetupScreen({
    required this.step,
    required this.profile,
    required this.initial,
  });
  final int step;
  final Profile profile;
  final bool initial;
  @override
  Widget build(BuildContext context) => switch (step) {
    0 => _ProfileEditor(profile: profile, setup: true, initial: initial),
    1 => _RoutineEditor(profile: profile, setup: true, initial: initial),
    2 => _SymptomsSetup(profile: profile, initial: initial),
    _ => _TargetsEditor(profile: profile, setup: true, initial: initial),
  };
}

class _SetupResume extends StatelessWidget {
  const _SetupResume();
  @override
  Widget build(BuildContext context) => _Data<Profile>(
    query: 'setup resume',
    load: (store) => store.profile(),
    builder: (context, profile) => profile.setupComplete
        ? const _Page(children: [_Heading('Setup complete', back: true)])
        : _SetupScreen(step: profile.step, profile: profile, initial: false),
  );
}

class _SettingsScreen extends StatelessWidget {
  const _SettingsScreen();
  @override
  Widget build(BuildContext context) => _Data<Profile>(
    query: 'settings',
    load: (store) => store.profile(),
    builder: (context, profile) => _Page(
      children: [
        const _Heading('Settings', back: true),
        if (!profile.setupComplete)
          _Tile(
            title: 'Finish setup',
            subtitle: 'Step ${profile.step + 1} of 4',
            icon: Icons.tune,
            onTap: () => _push(context, const _SetupResume(), '/setup'),
          ),
        _Tile(
          title: 'Starting point and goal',
          subtitle: profile.name,
          icon: Icons.flag_outlined,
          onTap: () => _push(
            context,
            _ProfileEditor(profile: profile),
            '/settings/profile',
          ),
        ),
        _Tile(
          title: 'Routine and food',
          subtitle: profile.routine.diet,
          icon: Icons.calendar_today_outlined,
          onTap: () => _push(
            context,
            _RoutineEditor(profile: profile),
            '/settings/routine',
          ),
        ),
        _Tile(
          title: 'Personal targets',
          subtitle: _targetSummary(profile.targets),
          icon: Icons.adjust,
          onTap: () => _push(
            context,
            _TargetsEditor(profile: profile),
            '/settings/targets',
          ),
        ),
        _Tile(
          title: 'Movement limits',
          subtitle: 'Update symptom status and restrictions',
          icon: Icons.healing_outlined,
          onTap: () => _push(
            context,
            _SymptomsSetup(profile: profile, editing: true),
            '/settings/limits',
          ),
        ),
        _Tile(
          title: 'Hydration',
          subtitle: 'Usual amount and reminders',
          icon: Icons.water_drop_outlined,
          onTap: () => _openWater(context),
        ),
        _Tile(
          title: 'Health Connect steps',
          icon: Icons.directions_walk,
          onTap: () => _openSteps(context),
        ),
        _Tile(
          title: 'Coach settings',
          subtitle: 'AI connection, sharing and dictation',
          icon: Icons.lock_outline,
          onTap: () =>
              _push(context, const _GatewayScreen(), '/settings/coach'),
        ),
        _Tile(
          title: 'Audio library',
          subtitle: 'Local episodes and YouTube playlist',
          icon: Icons.headphones,
          onTap: () => _openAudio(context),
        ),
        const _Note('English · Metric · Europe/Berlin'),
      ],
    ),
  );
}

class _SetupHeader extends StatelessWidget {
  const _SetupHeader(this.title, this.step);
  final String title;
  final int step;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: _spaced([
      _Heading(title, kicker: 'Set up your coach'),
      const SizedBox(height: 3),
      Text(
        'Step $step of 4',
        style: const TextStyle(fontWeight: FontWeight.w700, color: _muted),
      ),
      Row(
        children: [
          for (var index = 1; index <= 4; index++) ...[
            if (index > 1) const SizedBox(width: 6),
            Expanded(
              child: Container(
                height: 5,
                decoration: BoxDecoration(
                  color: index <= step ? _green : _border,
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
            ),
          ],
        ],
      ),
    ], 7),
  );
}

class _SetupButtons extends StatelessWidget {
  const _SetupButtons({
    required this.save,
    required this.setup,
    required this.initial,
    this.label,
  });
  final VoidCallback? save;
  final bool setup, initial;
  final String? label;
  @override
  Widget build(BuildContext context) {
    final main = FilledButton(
      onPressed: save,
      child: Text(label ?? (setup ? 'Continue' : 'Save changes')),
    );
    return setup
        ? _ButtonRow([
            main,
            OutlinedButton(
              onPressed: () async {
                final store = _AppScope.read(context);
                final result = await _attempt(context, () async {
                  await store.deferSetup();
                  return true;
                });
                if (result == true && context.mounted && !initial) {
                  Navigator.pop(context);
                }
              },
              child: const Text('Finish later'),
            ),
          ])
        : main;
  }
}

class _ProfileEditor extends StatefulWidget {
  const _ProfileEditor({
    required this.profile,
    this.setup = false,
    this.initial = false,
  });
  final Profile profile;
  final bool setup, initial;
  @override
  State<_ProfileEditor> createState() => _ProfileEditorState();
}

class _ProfileEditorState extends State<_ProfileEditor> {
  late final _name = TextEditingController(text: widget.profile.name);
  late final _primary = TextEditingController(
    text: amountText(widget.profile.goal.primary),
  );
  late final _stretch = TextEditingController(
    text: widget.profile.goal.stretch == null
        ? ''
        : amountText(widget.profile.goal.stretch!),
  );
  late String _checkpoint = widget.profile.goal.checkpoint;
  bool _editingGoal = false, _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _primary.dispose();
    _stretch.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final primary = parseDecimal(_primary.text);
    final stretch = parseDecimal(_stretch.text);
    if (primary == null ||
        (_stretch.text.trim().isNotEmpty && stretch == null)) {
      _notice(context, 'Enter valid goal percentages.');
      return;
    }
    final store = _AppScope.read(context);
    final old = widget.profile.goal;
    setState(() => _saving = true);
    if (!widget.setup &&
        (old.primary != primary ||
            old.stretch != stretch ||
            old.checkpoint != _checkpoint)) {
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Confirm goal change'),
          content: Text(
            '${amountText(primary)}% at the ${_date(_checkpoint, format: 'd MMM y')} checkpoint.'
            '${stretch == null ? '' : ' Stretch goal ${amountText(stretch)}%.'}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Confirm goal'),
            ),
          ],
        ),
      );
      if (!mounted) return;
      if (approved != true) {
        setState(() => _saving = false);
        return;
      }
    }
    final saved = await _attempt(context, () async {
      await store.confirmProfile(
        name: _name.text,
        goal: Goal(primary: primary, stretch: stretch, checkpoint: _checkpoint),
        measurementDay: store.clock.today,
        duringSetup: widget.setup,
      );
      return true;
    });
    if (!mounted) return;
    if (saved == true && !widget.setup) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => _Data<List<Measurement>>(
    query: 'setup baseline',
    load: (store) => store.measurements(),
    builder: (context, readings) {
      final latest = <Metric, Measurement>{};
      for (final record in readings) {
        latest.putIfAbsent(record.metric, () => record);
      }
      return _Page(
        children: [
          widget.setup
              ? const _SetupHeader('Your starting point', 1)
              : const _Heading('Starting point and goal', back: true),
          for (final metric in [Metric.weight, Metric.waist, Metric.fat])
            if (latest[metric] case final reading?)
              _Tile(
                title: '${metric.label} · ${reading.display}',
                subtitle:
                    '${_date(reading.day, format: 'd MMM y')} · ${reading.source}',
              ),
          _Tile(
            title: 'Working goal',
            subtitle:
                '${_primary.text}% milestone${_stretch.text.isEmpty ? '' : ' · ${_stretch.text}% stretch'}',
            icon: Icons.flag_outlined,
            onTap: () => setState(() => _editingGoal = !_editingGoal),
          ),
          if (_editingGoal)
            _ButtonRow([
              _decimalField(
                _primary,
                'Milestone',
                unit: '%',
                onChanged: (_) => setState(() {}),
              ),
              _decimalField(
                _stretch,
                'Stretch goal',
                unit: '%',
                onChanged: (_) => setState(() {}),
              ),
            ]),
          _Tile(
            title: 'Checkpoint',
            subtitle: _date(_checkpoint, format: 'd MMM y'),
            icon: Icons.event_outlined,
            onTap: () async {
              final day = await _chooseDate(
                context,
                _checkpoint,
                last: '2100-12-31',
              );
              if (day != null && mounted) setState(() => _checkpoint = day);
            },
          ),
          TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          _Tile(
            title: 'Add fresh measurements',
            subtitle: 'Weight, waist, height and scale estimates',
            icon: Icons.straighten,
            onTap: () => _push(
              context,
              const _MeasurementEditor(),
              '/progress/measurements',
            ),
          ),
          _SetupButtons(
            save: _saving ? null : _save,
            setup: widget.setup,
            initial: widget.initial,
          ),
        ],
      );
    },
  );
}

class _MeasurementEditor extends StatefulWidget {
  const _MeasurementEditor();
  @override
  State<_MeasurementEditor> createState() => _MeasurementEditorState();
}

class _MeasurementEditorState extends State<_MeasurementEditor> {
  final _fields = {
    for (final metric in Metric.values) metric: TextEditingController(),
  };
  String? _day;
  bool _saving = false;
  @override
  void dispose() {
    for (final field in _fields.values) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final store = _AppScope.read(context);
    final values = <Metric, double>{};
    for (final entry in _fields.entries) {
      if (entry.value.text.trim().isEmpty) continue;
      final value = parseDecimal(entry.value.text);
      if (value == null) {
        _notice(
          context,
          'Enter a valid value for ${entry.key.label.toLowerCase()}.',
        );
        return;
      }
      values[entry.key] = value;
    }
    if (values.isEmpty) {
      _notice(context, 'Enter at least one measurement.');
      return;
    }
    setState(() => _saving = true);
    final saved = await _attempt(context, () async {
      await store.logMeasurements(_day ?? store.clock.today, values);
      return true;
    });
    if (!mounted) return;
    if (saved == true) {
      _notice(context, 'Measurements saved');
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final day = _day ?? _AppScope.read(context).clock.today;
    return _Page(
      children: [
        const _Heading('Add measurements', back: true),
        _Tile(
          title: 'Measurement date',
          subtitle: _date(day, format: 'd MMM y'),
          icon: Icons.event_outlined,
          onTap: () async {
            final selected = await _chooseDate(context, day);
            if (selected != null && mounted) setState(() => _day = selected);
          },
        ),
        for (final metric in [Metric.weight, Metric.waist, Metric.fat])
          _decimalField(_fields[metric]!, metric.label, unit: metric.unit),
        ExpansionTile(
          title: const Text('Other measurements'),
          children: _spaced([
            for (final metric in [
              Metric.muscle,
              Metric.chest,
              Metric.hip,
              Metric.arm,
              Metric.thigh,
              Metric.height,
              Metric.age,
            ])
              _decimalField(_fields[metric]!, metric.label, unit: metric.unit),
          ]),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Save measurements'),
        ),
      ],
    );
  }
}

const _week = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
Iterable<String> _weekdayLabels(Set<int> days) => [
  for (var day = 1; day <= 7; day++)
    if (days.contains(day)) _week[day - 1],
];

class _RoutineEditor extends StatefulWidget {
  const _RoutineEditor({
    required this.profile,
    this.setup = false,
    this.initial = false,
  });
  final Profile profile;
  final bool setup, initial;
  @override
  State<_RoutineEditor> createState() => _RoutineEditorState();
}

class _RoutineEditorState extends State<_RoutineEditor> {
  Routine get _routine => widget.profile.routine;
  late final _gym = TextEditingController(text: _routine.gym);
  late final _minutes = TextEditingController(
    text: _routine.minutes?.toString() ?? '',
  );
  late final _experience = TextEditingController(text: _routine.experience);
  late final _equipment = TextEditingController(text: _routine.equipment);
  late final _diet = TextEditingController(text: _routine.diet);
  late final _cooking = TextEditingController(text: _routine.cooking);
  late final _shopping = TextEditingController(text: _routine.shopping);
  late final _days = {..._routine.days};
  late int? _start = _routine.start;
  late int _morningEnd = _routine.morningEnd;
  late TrainingFocus _focus = _routine.focus;
  bool _saving = false;

  @override
  void dispose() {
    for (final field in [
      _gym,
      _minutes,
      _experience,
      _equipment,
      _diet,
      _cooking,
      _shopping,
    ]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final minutes = int.tryParse(_minutes.text.trim());
    if (minutes == null && _minutes.text.trim().isNotEmpty) {
      _notice(context, 'Enter the session length in whole minutes.');
      return;
    }
    final store = _AppScope.read(context);
    setState(() => _saving = true);
    final saved = await _attempt(context, () async {
      await store.confirmRoutine(
        Routine(
          gym: _gym.text,
          days: _days,
          minutes: minutes,
          start: _start,
          focus: _focus,
          experience: _experience.text,
          equipment: _equipment.text,
          diet: _diet.text,
          cooking: _cooking.text,
          shopping: _shopping.text,
          morningEnd: _morningEnd,
        ),
        duringSetup: widget.setup,
      );
      return true;
    });
    if (!mounted) return;
    if (saved == true && !widget.setup) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      widget.setup
          ? const _SetupHeader('Routine and food', 2)
          : const _Heading('Routine and food', back: true),
      _plainField(_gym, 'Gym or training location'),
      const _Section('Training days'),
      if (!widget.profile.confirmedRoutine)
        const _Note(
          'Your starting preference is four early-morning sessions. Choose the days that fit.',
        ),
      Wrap(
        spacing: 6,
        runSpacing: 5,
        children: [
          for (var day = 1; day <= 7; day++)
            _Choice(
              value: day,
              label: _week[day - 1],
              selected: _days.contains(day),
              onTap: (day) => setState(
                () => _days.contains(day) ? _days.remove(day) : _days.add(day),
              ),
            ),
        ],
      ),
      _Tile(
        title: 'Usual start time',
        subtitle: _start == null ? 'Flexible' : _time(_start!),
        icon: Icons.schedule,
        onTap: () async {
          final selected = await _chooseTime(context, _start ?? 360);
          if (selected != null && mounted) setState(() => _start = selected);
        },
      ),
      if (_start != null)
        TextButton(
          onPressed: () => setState(() => _start = null),
          child: const Text('Use a flexible start time'),
        ),
      _integerField(_minutes, 'Available session time', unit: 'min'),
      _Tile(
        title: 'Usual session focus',
        subtitle: _focus.label,
        icon: Icons.fitness_center,
        onTap: () async {
          final focus = await _sheetChoice(
            context,
            'Session focus',
            TrainingFocus.values,
            (focus) => focus.label,
          );
          if (focus != null && mounted) setState(() => _focus = focus);
        },
      ),
      _plainField(_experience, 'Training experience'),
      _plainField(_equipment, 'Available equipment'),
      _Tile(
        title: 'Morning check-in until',
        subtitle: _time(_morningEnd),
        icon: Icons.wb_twilight,
        onTap: () async {
          final selected = await _chooseTime(context, _morningEnd);
          if (selected != null && mounted) {
            setState(() => _morningEnd = selected);
          }
        },
      ),
      const _Section('Food preferences'),
      _plainField(_diet, 'Diet'),
      _plainField(_cooking, 'Usual cooking time'),
      _plainField(_shopping, 'Where you shop'),
      _SetupButtons(
        save: _saving ? null : _save,
        setup: widget.setup,
        initial: widget.initial,
      ),
    ],
  );
}

class _SymptomsSetup extends StatefulWidget {
  const _SymptomsSetup({
    required this.profile,
    this.initial = false,
    this.editing = false,
  });
  final Profile profile;
  final bool initial, editing;
  @override
  State<_SymptomsSetup> createState() => _SymptomsSetupState();
}

class _SymptomsSetupState extends State<_SymptomsSetup> {
  late final _limits = TextEditingController(text: widget.profile.restrictions);
  StartingSymptoms? _answer;
  bool _saving = false;
  @override
  void dispose() {
    _limits.dispose();
    super.dispose();
  }

  Future<void> _save(StartingSymptoms answer) async {
    final store = _AppScope.read(context);
    setState(() => _saving = true);
    final saved = await _attempt(context, () async {
      await store.confirmSymptoms(
        answer,
        _limits.text,
        duringSetup: !widget.editing,
      );
      return true;
    });
    if (!mounted) return;
    if (saved == true && widget.editing) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => _Data<List<Issue>>(
    query: 'setup symptoms',
    load: (store) => store.issues(activeOnly: true),
    builder: (context, issues) {
      final answer =
          _answer ?? (issues.isEmpty ? null : StartingSymptoms.reported);
      return _Page(
        children: [
          widget.editing
              ? const _Heading('Movement limits', back: true)
              : const _SetupHeader('Current limitations', 3),
          const _Section('Any pain or strain right now?'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _Choice<StartingSymptoms>(
                value: StartingSymptoms.noPain,
                label: 'No current pain',
                selected: answer == StartingSymptoms.noPain,
                onTap: issues.isEmpty
                    ? (value) => setState(() => _answer = value)
                    : null,
              ),
              _Choice<StartingSymptoms>(
                value: StartingSymptoms.unknown,
                label: 'Confirm later',
                selected: answer == StartingSymptoms.unknown,
                onTap: (value) => setState(() => _answer = value),
              ),
            ],
          ),
          for (final issue in issues) _issueTile(context, issue),
          _Tile(
            title: 'Report pain or strain',
            icon: Icons.healing_outlined,
            onTap: () async {
              final id = await _push<String>(
                context,
                const _IssueForm(origin: 'setup'),
                '/symptoms/new',
              );
              if (id != null && mounted) {
                setState(() => _answer = StartingSymptoms.reported);
              }
            },
          ),
          TextField(
            controller: _limits,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Personal or clinician-provided limits',
            ),
          ),
          _SetupButtons(
            save: _saving || (answer == null && !widget.editing)
                ? null
                : () => _save(answer ?? StartingSymptoms.unknown),
            setup: !widget.editing,
            initial: widget.initial,
          ),
        ],
      );
    },
  );
}

class _TargetsEditor extends StatefulWidget {
  const _TargetsEditor({
    required this.profile,
    this.setup = false,
    this.initial = false,
  });
  final Profile profile;
  final bool setup, initial;
  @override
  State<_TargetsEditor> createState() => _TargetsEditorState();
}

class _TargetsEditorState extends State<_TargetsEditor> {
  Targets get _targets => widget.profile.targets;
  late final _energy = TextEditingController(
    text: _targets.energy?.toString() ?? '',
  );
  late final _protein = TextEditingController(
    text: _targets.protein?.toString() ?? '',
  );
  late final _water = TextEditingController(
    text: _targets.water?.toString() ?? '',
  );
  late final _activity = TextEditingController(
    text: _targets.activity?.toString() ?? '',
  );
  late int? _bedtime = _targets.bedtime;
  bool _saving = false;

  @override
  void dispose() {
    for (final field in [_energy, _protein, _water, _activity]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final values = [
      _energy,
      _protein,
      _water,
      _activity,
    ].map((field) => field.text.trim()).toList();
    if (values.any(
      (value) => value.isNotEmpty && int.tryParse(value) == null,
    )) {
      _notice(context, 'Enter whole numbers or leave a target blank.');
      return;
    }
    final store = _AppScope.read(context);
    setState(() => _saving = true);
    final saved = await _attempt(context, () async {
      await store.confirmTargets(
        Targets(
          energy: int.tryParse(values[0]),
          protein: int.tryParse(values[1]),
          water: int.tryParse(values[2]),
          activity: int.tryParse(values[3]),
          bedtime: _bedtime,
        ),
        duringSetup: widget.setup,
      );
      return true;
    });
    if (!mounted) return;
    if (saved == true && !widget.initial) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      widget.setup
          ? const _SetupHeader('Personal targets', 4)
          : const _Heading('Personal targets', back: true),
      const _Note(
        'Enter targets you’ve already chosen. You can leave any field blank.',
      ),
      _integerField(_energy, 'Daily energy', unit: 'kcal'),
      _integerField(_protein, 'Daily protein', unit: 'g'),
      _integerField(_water, 'Daily water', unit: 'ml'),
      _integerField(_activity, 'Daily activity', unit: 'min'),
      _Tile(
        title: 'Bedtime',
        subtitle: _bedtime == null ? 'Optional' : _time(_bedtime!),
        icon: Icons.bedtime_outlined,
        onTap: () async {
          final time = await _chooseTime(context, _bedtime ?? 1320);
          if (time != null && mounted) setState(() => _bedtime = time);
        },
      ),
      if (_bedtime != null)
        TextButton(
          onPressed: () => setState(() => _bedtime = null),
          child: const Text('Clear bedtime'),
        ),
      _SetupButtons(
        save: _saving ? null : _save,
        setup: widget.setup,
        initial: widget.initial,
        label: widget.setup ? 'Open Today' : 'Confirm targets',
      ),
    ],
  );
}

Widget _plainField(
  TextEditingController controller,
  String label, {
  ValueChanged<String>? onChanged,
}) => TextField(
  controller: controller,
  textCapitalization: TextCapitalization.sentences,
  decoration: InputDecoration(labelText: label),
  onChanged: onChanged,
);

Widget _decimalField(
  TextEditingController controller,
  String label, {
  String? unit,
  ValueChanged<String>? onChanged,
}) => TextField(
  controller: controller,
  keyboardType: const TextInputType.numberWithOptions(decimal: true),
  decoration: InputDecoration(labelText: label, suffixText: unit),
  onChanged: onChanged,
);

Widget _integerField(
  TextEditingController controller,
  String label, {
  String? unit,
}) => TextField(
  controller: controller,
  keyboardType: TextInputType.number,
  decoration: InputDecoration(labelText: label, suffixText: unit),
);
