part of 'app.dart';

void _openWalk(BuildContext context) =>
    _push(context, const _WalkScreen(), '/train/walk');

class _WalkScreen extends StatefulWidget {
  const _WalkScreen();
  @override
  State<_WalkScreen> createState() => _WalkScreenState();
}

class _WalkScreenState extends State<_WalkScreen> {
  int _minutes = 20;
  bool _working = false;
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

  Future<void> _changeDuration() async {
    final selected = await showDialog<int>(
      context: context,
      builder: (context) => _WalkDurationDialog(_minutes),
    );
    if (mounted && selected != null) setState(() => _minutes = selected);
  }

  Future<void> _finish(WalkSession walk) async {
    final selection = await showDialog<({WalkEffort? effort})>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('How did the walk feel?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final effort in WalkEffort.values)
              ListTile(
                title: Text(effort.label),
                onTap: () => Navigator.pop(context, (effort: effort)),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Keep walking'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, (effort: null)),
            child: const Text('Save without rating'),
          ),
        ],
      ),
    );
    if (!mounted || selection == null) return;
    final id = await _change(
      () => _store.finishWalk(_store.newId(), walk, effort: selection.effort),
    );
    if (mounted && id != null) _notice(context, 'Walk saved');
  }

  @override
  Widget build(BuildContext context) {
    final day = _AppScope.watch(context).clock.today;
    return _Data(
      query: ('walk timer', day),
      load: (store) async => (
        active: await store.activeWalk(),
        walks: await store.walksBetween(day, day),
      ),
      builder: (context, data) {
        final walk = data.active;
        return _ActivityClock(
          ticking: walk?.status == ActivityStatus.running,
          builder: (context, now) {
            final elapsed = walk?.timer.at(now) ?? Duration.zero;
            return _Page(
              pageKey: 'walk-timer',
              children: [
                const _Heading(
                  'Walk and listen',
                  kicker: 'Movement',
                  back: true,
                ),
                _Hero(
                  label: walk?.status.label.toUpperCase() ?? 'TIMED WALK',
                  title: walk == null ? 'Start a walk' : _elapsed(elapsed),
                  detail: '${walk?.targetMinutes ?? _minutes} min planned',
                  actions: walk == null
                      ? [
                          FilledButton(
                            style: _onHero(),
                            onPressed: _working
                                ? null
                                : () => _change(
                                    () => _store.startWalk(
                                      _store.newId(),
                                      _minutes,
                                    ),
                                  ),
                            child: const Text('Start walk'),
                          ),
                          OutlinedButton(
                            style: _heroOutline(),
                            onPressed: _working ? null : _changeDuration,
                            child: const Text('Change time'),
                          ),
                        ]
                      : [
                          FilledButton(
                            style: _onHero(),
                            onPressed: _working
                                ? null
                                : () => _change(
                                    () => _store.toggleWalkPause(
                                      _store.newId(),
                                      walk,
                                    ),
                                  ),
                            child: Text(
                              walk.status == ActivityStatus.running
                                  ? 'Pause walk'
                                  : 'Resume walk',
                            ),
                          ),
                          OutlinedButton(
                            style: _heroOutline(),
                            onPressed: _working ? null : () => _finish(walk),
                            child: const Text('Finish walk'),
                          ),
                        ],
                ),
                _AudioShortcut(),
                _Stats([
                  _Stat('Elapsed', _elapsed(elapsed)),
                  const _StepsStat('Today’s steps'),
                ]),
                if (data.walks.any((item) => !item.status.active)) ...[
                  const _Section('Today’s walks'),
                  for (final item in data.walks.where(
                    (item) => !item.status.active,
                  ))
                    _Tile(
                      title: '${_elapsed(item.timer.at(now))} walked',
                      subtitle: [
                        item.status.label,
                        if (item.effort case final effort?) effort.label,
                      ].join(' · '),
                      icon: Icons.directions_walk,
                    ),
                ],
              ],
            );
          },
        );
      },
    );
  }
}

class _WalkDurationDialog extends StatefulWidget {
  const _WalkDurationDialog(this.initial);
  final int initial;
  @override
  State<_WalkDurationDialog> createState() => _WalkDurationDialogState();
}

class _WalkDurationDialogState extends State<_WalkDurationDialog> {
  late final _minutes = TextEditingController(text: '${widget.initial}');
  String? _error;

  @override
  void dispose() {
    _minutes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Walk duration'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          spacing: 5,
          children: [
            for (final minute in [10, 20, 30])
              TextButton(
                onPressed: () => setState(() {
                  _minutes.text = '$minute';
                  _error = null;
                }),
                child: Text('$minute min'),
              ),
          ],
        ),
        TextField(
          controller: _minutes,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: 'Minutes', errorText: _error),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () {
          final minutes = int.tryParse(_minutes.text.trim());
          if (minutes == null || minutes < 1 || minutes > 240) {
            setState(() => _error = 'Choose 1 to 240 minutes.');
          } else {
            Navigator.pop(context, minutes);
          }
        },
        child: const Text('Set duration'),
      ),
    ],
  );
}
