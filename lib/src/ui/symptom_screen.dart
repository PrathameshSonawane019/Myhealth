part of 'app.dart';

class _IssuesScreen extends StatelessWidget {
  const _IssuesScreen();
  @override
  Widget build(BuildContext context) => _Data<List<Issue>>(
    query: 'issues',
    load: (store) => store.issues(),
    builder: (context, issues) {
      final active = issues.where((issue) => issue.active);
      final resolved = issues.where((issue) => !issue.active);
      return _Page(
        children: [
          const _Heading('Pain and strain', back: true),
          FilledButton(
            onPressed: () => _push(
              context,
              const _IssueForm(origin: 'today'),
              '/symptoms/new',
            ),
            child: const Text('Report pain or strain'),
          ),
          const _Section('Active reports'),
          if (active.isEmpty) const _Note('No active reports.'),
          for (final issue in active) _issueTile(context, issue),
          if (resolved.isNotEmpty) ...[
            const _Section('Resolved reports'),
            for (final issue in resolved) _issueTile(context, issue),
          ],
        ],
      );
    },
  );
}

Widget _issueTile(BuildContext context, Issue issue) => _Tile(
  title: issue.areaLabel,
  subtitle:
      '${issue.input.trigger.label} · ${issue.active ? 'Active' : 'Resolved'}',
  icon: Icons.healing_outlined,
  attention: issue.active,
  onTap: () => _openIssue(context, issue),
);

class _IssueForm extends StatefulWidget {
  const _IssueForm({
    required this.origin,
    this.previous,
    this.workoutId,
    this.exercise,
  });
  final String origin;
  final Issue? previous;
  final String? workoutId;
  final Exercise? exercise;
  @override
  State<_IssueForm> createState() => _IssueFormState();
}

class _IssueFormState extends State<_IssueForm> {
  late BodyArea? _area = widget.previous?.input.area;
  late BodySide _side = widget.previous?.input.side ?? BodySide.unsure;
  Trigger? _trigger;
  Impact? _impact;
  String? _onset;
  final _note = TextEditingController();
  final _severity = TextEditingController();
  bool _details = false, _saving = false;
  String? _operation;

  @override
  void dispose() {
    _note.dispose();
    _severity.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final area = _area;
    final trigger = _trigger;
    if (_saving || area == null || trigger == null) return;
    final severity = int.tryParse(_severity.text.trim());
    if (_severity.text.trim().isNotEmpty && severity == null) {
      _notice(context, 'Choose a severity from 1 to 10.');
      return;
    }
    final store = _AppScope.read(context);
    setState(() => _saving = true);
    final id = await _attempt(
      context,
      () => store.reportIssue(
        _operation ??= store.newId(),
        IssueInput(
          area: area,
          side: _side,
          trigger: trigger,
          impact: _impact,
          onsetDay: _onset,
          severity: severity,
          note: _note.text,
          origin: widget.origin,
          previousIssueId: widget.previous?.id,
          workoutId: widget.workoutId,
          exerciseKey: widget.exercise?.name,
        ),
      ),
    );
    if (!mounted) return;
    if (id == null) {
      setState(() => _saving = false);
    } else {
      _notice(context, 'Pain report saved');
      Navigator.pop(context, id);
    }
  }

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      _Heading(
        'Report pain or strain',
        kicker: widget.origin == 'check_in'
            ? 'Today · Check-in'
            : widget.exercise?.label ?? 'Pain and strain',
        back: true,
      ),
      _Tile(
        title: 'Where is it?',
        subtitle: _area?.label ?? 'Choose area',
        icon: Icons.accessibility_new,
        attention: true,
        onTap: () async {
          final area = await _sheetChoice(
            context,
            'Body area',
            BodyArea.values,
            (value) => value.label,
          );
          if (area != null && mounted) {
            setState(() {
              _area = area;
              if (area == BodyArea.unsure) _side = BodySide.unsure;
            });
          }
        },
      ),
      if (_area != null && _area != BodyArea.unsure)
        _Tile(
          title: 'Side',
          subtitle: _side.label,
          icon: Icons.swap_horiz,
          onTap: () async {
            final value = await _sheetChoice(
              context,
              'Which side?',
              BodySide.values,
              (value) => value.label,
            );
            if (value != null && mounted) setState(() => _side = value);
          },
        ),
      _Tile(
        title: 'What brings it on?',
        subtitle: _trigger?.label ?? 'Choose trigger',
        icon: Icons.directions_walk,
        onTap: () async {
          final value = await _sheetChoice(
            context,
            'Trigger',
            Trigger.values,
            (value) => value.label,
          );
          if (value != null && mounted) setState(() => _trigger = value);
        },
      ),
      _Tile(
        title: _details ? 'Hide details' : 'Add details',
        subtitle: 'Onset, severity, movement impact or a note',
        icon: Icons.notes,
        onTap: () => setState(() => _details = !_details),
      ),
      if (_details) ...[
        _Tile(
          title: 'Onset date',
          subtitle: _onset == null
              ? 'Optional'
              : _date(_onset!, format: 'd MMM y'),
          icon: Icons.event_outlined,
          onTap: () async {
            final date = await _chooseDate(
              context,
              _onset ?? _AppScope.read(context).clock.today,
            );
            if (date != null && mounted) setState(() => _onset = date);
          },
        ),
        TextField(
          controller: _severity,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Severity (optional)',
            helperText: '1 to 10',
          ),
        ),
        _Tile(
          title: 'Movement impact',
          subtitle: _impact?.label ?? 'Optional',
          icon: Icons.directions_walk,
          onTap: () async {
            final impact = await _sheetChoice(
              context,
              'Movement impact',
              Impact.values,
              (value) => value.label,
            );
            if (impact != null && mounted) setState(() => _impact = impact);
          },
        ),
        TextField(
          controller: _note,
          minLines: 2,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Note (optional)'),
        ),
      ],
      FilledButton(
        onPressed: _area == null || _trigger == null || _saving ? null : _save,
        child: const Text('Save report'),
      ),
    ],
  );
}

class _IssueScreen extends StatefulWidget {
  const _IssueScreen({required this.id});
  final String id;
  @override
  State<_IssueScreen> createState() => _IssueScreenState();
}

class _IssueScreenState extends State<_IssueScreen> {
  bool _saving = false;

  Future<void> _update(IssueUpdate value) async {
    if (_saving) return;
    final store = _AppScope.read(context);
    setState(() => _saving = true);
    await _attempt(
      context,
      () => store.updateIssue(store.newId(), widget.id, value),
    );
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) => _Data(
    query: ('issue', widget.id),
    load: (store) async => (
      issue: await store.issue(widget.id),
      events: await store.issueHistory(widget.id),
      plan: await store.activePlan(store.clock.today),
    ),
    builder: (context, data) {
      final issue = data.issue;
      final clock = _AppScope.read(context).clock;
      final movement = data.plan?.movement;
      final affectsPlan =
          movement?.awaitsReview == true &&
          relevantIssue(movement, [issue]) != null;
      return _Page(
        children: [
          _Heading(issue.areaLabel, kicker: 'Pain and strain', back: true),
          _Tile(
            title: issue.active ? 'Active · ${issue.latest.label}' : 'Resolved',
            subtitle: issue.input.trigger.label,
            icon: Icons.healing_outlined,
            attention: issue.active,
          ),
          if (issue.input.workoutId case final id?)
            _Tile(
              title: 'Linked workout',
              subtitle:
                  Exercise.values
                      .where(
                        (exercise) => exercise.name == issue.input.exerciseKey,
                      )
                      .firstOrNull
                      ?.label ??
                  'Pain or strain during training',
              icon: Icons.fitness_center,
              onTap: () => _openWorkout(context, id),
            ),
          if (issue.active && issue.latest == IssueUpdate.worse)
            const _Note(
              'Pause the affected activity. Consider getting advice from a health professional about worsening symptoms.',
              attention: true,
            ),
          if (affectsPlan)
            _Note(
              'Review this report before ${movement!.title.toLowerCase()}.',
              attention: true,
            ),
          if (issue.active) ...[
            const _Section('How does it feel now?'),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final update in IssueUpdate.quick)
                  _Choice(
                    value: update,
                    label: update.label,
                    selected: issue.latest == update,
                    onTap: _saving ? null : _update,
                  ),
              ],
            ),
            _Tile(
              title: affectsPlan && issue.impact == null
                  ? 'Does this affect today’s movement?'
                  : 'Movement impact',
              subtitle: issue.impact?.label ?? 'Add a detail',
              icon: Icons.directions_walk,
              onTap: () async {
                final value = await _sheetChoice(
                  context,
                  'Movement impact',
                  Impact.values,
                  (value) => value.label,
                );
                if (value == null || !context.mounted) return;
                final store = _AppScope.read(context);
                await _attempt(
                  context,
                  () => store.recordImpact(store.newId(), issue.id, value),
                );
              },
            ),
          ] else
            OutlinedButton(
              onPressed: () => _push(
                context,
                _IssueForm(origin: 'recurrence', previous: issue),
                '/symptoms/new',
              ),
              child: const Text('Report again'),
            ),
          if (issue.input.previousIssueId case final previous?)
            _Tile(
              title: 'Previous report',
              icon: Icons.history,
              onTap: () => _push(
                context,
                _IssueScreen(id: previous),
                '/symptoms/$previous',
              ),
            ),
          if (issue.input.onsetDay case final day?)
            _Tile(
              title: 'Onset',
              subtitle: _date(day, format: 'd MMM y'),
            ),
          if (issue.input.severity case final severity?)
            _Tile(title: 'Reported severity', subtitle: '$severity / 10'),
          if (issue.input.note.isNotEmpty)
            _Tile(title: 'Report note', subtitle: issue.input.note),
          const _Section('History'),
          for (final event in data.events.reversed)
            _Tile(
              title: event.kind.label,
              subtitle: [
                _date(clock.dayOf(event.at), format: 'd MMM y'),
                _time(clock.minuteAt(event.at)),
                if (event.detail != null) event.detail!,
              ].join(' · '),
              icon: Icons.history,
            ),
        ],
      );
    },
  );
}
