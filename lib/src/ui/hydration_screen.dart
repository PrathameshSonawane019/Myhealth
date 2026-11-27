part of 'app.dart';

const _localBridge = MethodChannel('transformation/local');

Future<void> _updateReminder(LocalStore store) async {
  if (store.mode == StoreMode.fixtures) return;
  try {
    final latest = await store.lastDrink();
    await _localBridge.invokeMethod<void>(
      'lastDrink',
      latest?.millisecondsSinceEpoch,
    );
  } on PlatformException {
    // The diary has already committed. Retry the timestamp on the next resume.
  } on MissingPluginException {
    // Widget tests run without an Android notification service.
  }
}

class _HydrationScreen extends StatefulWidget {
  const _HydrationScreen();
  @override
  State<_HydrationScreen> createState() => _HydrationScreenState();
}

class _HydrationScreenState extends State<_HydrationScreen> {
  String? _selected;
  bool _saving = false;
  final _taps = Stopwatch()..start();
  int _lastTap = -1000;

  Future<void> _quick(int amount) async {
    final elapsed = _taps.elapsedMilliseconds;
    if (_saving || elapsed - _lastTap < 350) return;
    final store = _AppScope.read(context);
    final operation = store.newId();
    _lastTap = elapsed;
    setState(() => _saving = true);
    final id = await _attempt(
      context,
      () => store.logWater(
        operation: operation,
        amount: amount,
        at: store.clock.now,
      ),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (id == null) return;
    _waterSaved(
      context,
      store,
      id,
      operation,
      '$amount ml logged',
      undoRemoves: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = _AppScope.watch(context);
    final day = _selected ?? store.clock.today;
    final today = day == store.clock.today;
    return _Data(
      query: ('water', day),
      load: (store) async =>
          (entries: await store.waterOn(day), profile: await store.profile()),
      builder: (context, data) {
        final total = data.entries.fold(0, (sum, entry) => sum + entry.amount);
        final usual = data.profile.waterPreset;
        final primary = usual ?? 250;
        final secondary = primary == 500 ? 250 : 500;
        final target = data.profile.targets.water;
        return _Page(
          children: [
            _Heading('Hydration', kicker: _date(day), back: true),
            _Stats([
              _Stat(
                today ? 'Logged today' : 'Logged',
                '$total ml',
                accent: true,
              ),
              _Stat(
                usual == null ? 'Quick amount' : 'Your usual amount',
                '$primary ml',
              ),
            ]),
            if (target != null) _Note('Confirmed daily target · $target ml'),
            const _Section('Log a drink'),
            if (today)
              _ButtonRow([
                FilledButton(
                  onPressed: _saving ? null : () => _quick(primary),
                  child: Text('+$primary ml'),
                ),
                OutlinedButton(
                  onPressed: _saving ? null : () => _quick(secondary),
                  child: Text('+$secondary ml'),
                ),
              ]),
            OutlinedButton(
              onPressed: () => _push(
                context,
                _WaterEditor(day: day),
                '/today/hydration/new',
              ),
              child: const Text('Custom amount'),
            ),
            _Tile(
              title: today ? 'Today’s entries' : _date(day, format: 'd MMM y'),
              subtitle: 'Choose another date',
              icon: Icons.event_outlined,
              onTap: () async {
                final date = await _chooseDate(context, day);
                if (date != null && mounted) {
                  setState(
                    () => _selected = date == store.clock.today ? null : date,
                  );
                }
              },
            ),
            if (data.entries.isEmpty)
              const _Note('No drinks logged for this day.'),
            for (final entry in data.entries)
              _Tile(
                title: '${entry.amount} ml',
                subtitle:
                    '${_time(store.clock.minuteAt(entry.at))} · Edit or remove',
                icon: Icons.water_drop_outlined,
                onTap: () => _push(
                  context,
                  _WaterEditor(day: day, entry: entry),
                  '/today/hydration/${entry.id}',
                ),
              ),
            if (store.mode == StoreMode.personal)
              _Tile(
                title: 'Hydration reminders',
                subtitle: 'Choose a daily time',
                icon: Icons.notifications_none,
                onTap: () => _push(
                  context,
                  const _ReminderScreen(),
                  '/today/hydration/reminders',
                ),
              ),
          ],
        );
      },
    );
  }
}

void _waterSaved(
  BuildContext context,
  LocalStore store,
  String id,
  String operation,
  String message, {
  required bool undoRemoves,
}) {
  final messenger = ScaffoldMessenger.of(context);
  final undo = store.newId();
  unawaited(_updateReminder(store));
  _notice(
    context,
    message,
    undo: () async {
      try {
        await store.setWaterRemoved(
          id: id,
          operation: undo,
          removed: undoRemoves,
          expectedOperation: operation,
        );
        await _updateReminder(store);
      } catch (_) {
        if (messenger.mounted) {
          messenger.showSnackBar(
            const SnackBar(content: Text('The change could not be undone.')),
          );
        }
      }
    },
  );
}

class _WaterEditor extends StatefulWidget {
  const _WaterEditor({required this.day, this.entry});
  final String day;
  final WaterEntry? entry;
  @override
  State<_WaterEditor> createState() => _WaterEditorState();
}

class _WaterEditorState extends State<_WaterEditor> {
  late final _amount = TextEditingController(
    text: widget.entry?.amount.toString() ?? '',
  );
  late String _day = widget.day;
  late int _minute = widget.entry == null
      ? _AppScope.read(context).clock.minuteOfDay
      : _AppScope.read(context).clock.minuteAt(widget.entry!.at);
  bool _usual = false, _saving = false;
  String? _operation;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final amount = int.tryParse(_amount.text.trim());
    if (amount == null || amount <= 0) {
      _notice(context, 'Enter a positive amount in whole millilitres.');
      return;
    }
    if (_saving) return;
    final store = _AppScope.read(context);
    final entry = widget.entry;
    final operation = _operation ??= store.newId();
    setState(() => _saving = true);
    final id = await _attempt(context, () {
      final at =
          entry?.day == _day && _minute == store.clock.minuteAt(entry!.at)
          ? entry.at
          : store.clock.instantOn(_day, _minute);
      return entry == null
          ? store.logWater(
              operation: operation,
              amount: amount,
              at: at,
              usual: _usual,
            )
          : store.editWater(operation, entry, amount, at);
    });
    if (!mounted) return;
    if (id == null) {
      setState(() => _saving = false);
      return;
    }
    if (entry == null) {
      _waterSaved(
        context,
        store,
        id,
        operation,
        '$amount ml logged',
        undoRemoves: true,
      );
    } else {
      unawaited(_updateReminder(store));
      _notice(context, 'Drink updated');
    }
    Navigator.pop(context);
  }

  Future<void> _remove(WaterEntry entry) async {
    if (_saving) return;
    setState(() => _saving = true);
    final store = _AppScope.read(context);
    final op = store.newId();
    final id = await _attempt(
      context,
      () => store.setWaterRemoved(id: entry.id, operation: op, removed: true),
    );
    if (!mounted) return;
    if (id == null) {
      setState(() => _saving = false);
      return;
    }
    _waterSaved(context, store, id, op, 'Drink removed', undoRemoves: false);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      _Heading(
        widget.entry == null ? 'Log a drink' : 'Edit drink',
        kicker: 'Hydration',
        back: true,
      ),
      _integerField(_amount, 'Amount', unit: 'ml'),
      _Tile(
        title: 'Date',
        subtitle: _date(_day, format: 'd MMM y'),
        icon: Icons.event_outlined,
        onTap: () async {
          final day = await _chooseDate(context, _day);
          if (day != null && mounted) setState(() => _day = day);
        },
      ),
      _Tile(
        title: 'Time',
        subtitle: '${_time(_minute)} · Europe/Berlin',
        icon: Icons.schedule,
        onTap: () async {
          final time = await _chooseTime(context, _minute);
          if (time != null && mounted) setState(() => _minute = time);
        },
      ),
      if (widget.entry == null)
        SwitchListTile(
          title: const Text('Use as my usual amount'),
          contentPadding: EdgeInsets.zero,
          value: _usual,
          onChanged: (value) => setState(() => _usual = value),
        ),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: Text(widget.entry == null ? 'Log drink' : 'Save changes'),
      ),
      if (widget.entry case final entry?)
        TextButton(
          onPressed: _saving ? null : () => _remove(entry),
          child: const Text('Remove drink'),
        ),
    ],
  );
}

class _ReminderScreen extends StatefulWidget {
  const _ReminderScreen();
  @override
  State<_ReminderScreen> createState() => _ReminderScreenState();
}

class _ReminderScreenState extends State<_ReminderScreen> {
  int? _scheduled, _draft;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final time = await _localBridge.invokeMethod<int>('reminderTime');
      if (mounted) setState(() => _scheduled = _draft = time);
    } catch (_) {
      if (mounted) {
        _notice(context, 'Android reminder settings are unavailable.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save(int? minute) async {
    final store = _AppScope.read(context);
    setState(() => _busy = true);
    final result = await _attempt(context, () async {
      await _updateReminder(store);
      return _localBridge.invokeMethod<bool>('setReminder', minute);
    });
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result == true) _scheduled = _draft = minute;
    });
    if (result == false) {
      _notice(
        context,
        'Enable notifications in Android settings to schedule a reminder.',
      );
    } else if (result == true) {
      _notice(
        context,
        minute == null ? 'Reminder turned off' : 'Reminder scheduled',
      );
    }
  }

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      const _Heading('Hydration reminders', back: true),
      _Note(
        _scheduled == null
            ? 'Reminders are off.'
            : 'Daily around ${_time(_scheduled!)} Berlin time.',
      ),
      _Tile(
        title: 'Reminder time',
        subtitle: _draft == null ? 'Choose a daily time' : _time(_draft!),
        icon: Icons.schedule,
        onTap: _busy
            ? null
            : () async {
                final time = await _chooseTime(context, _draft ?? 900);
                if (time != null && mounted) setState(() => _draft = time);
              },
      ),
      const _Note(
        'A drink logged in the previous 90 minutes skips the reminder. Android may deliver it after the chosen time.',
      ),
      FilledButton(
        onPressed: _busy || _draft == null ? null : () => _save(_draft),
        child: const Text('Schedule reminder'),
      ),
      if (_scheduled != null)
        OutlinedButton(
          onPressed: _busy ? null : () => _save(null),
          child: const Text('Turn reminders off'),
        ),
    ],
  );
}
