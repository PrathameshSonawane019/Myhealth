part of 'app.dart';

class _GatewayScreen extends StatefulWidget {
  const _GatewayScreen();
  @override
  State<_GatewayScreen> createState() => _GatewayScreenState();
}

class _GatewayScreenState extends State<_GatewayScreen> {
  final _address = TextEditingController();
  final _code = TextEditingController();
  AiConnection? _connected;
  String? _error;
  bool _busy = false, _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final connection = await _AppScope.ai(context).gateway.connection();
      if (mounted) setState(() => _connected = connection);
    } on AiFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  @override
  void dispose() {
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_busy) return;
    final gateway = _AppScope.ai(context).gateway;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final connection = await gateway.enroll(_address.text, _code.text);
      if (mounted) {
        _code.clear();
        setState(() => _connected = connection);
      }
    } on AiFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _disconnect() async {
    final choice = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disconnect this device?'),
        content: const Text(
          'A new enrollment code will be needed to reconnect.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Disconnect'),
          ),
        ],
      ),
    );
    if (choice != true || !mounted) return;
    try {
      await _AppScope.ai(context).gateway.disconnect();
      if (mounted) {
        setState(() {
          _connected = null;
          _error = null;
        });
      }
    } on AiFailure catch (error) {
      if (mounted) setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fixture = _AppScope.read(context).mode == StoreMode.fixtures;
    return _Page(
      children: [
        const _Heading('Coach settings', back: true),
        const _Section('AI connection'),
        if (fixture)
          const _Note('Development fixture replies run locally.')
        else if (_connected case final connection?) ...[
          _Tile(
            title: 'Enrolled on this device',
            subtitle: connection.origin,
            icon: Icons.verified_user_outlined,
          ),
          SelectableText('Installation ID\n${connection.installationId}'),
          OutlinedButton(
            onPressed: _disconnect,
            child: const Text('Disconnect'),
          ),
        ] else ...[
          const _Note(
            'Enter the HTTPS address and one-time code from your private gateway.',
          ),
          TextField(
            controller: _address,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(labelText: 'Gateway address'),
          ),
          TextField(
            controller: _code,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(labelText: 'Enrollment code'),
          ),
          FilledButton(
            onPressed: _busy ? null : _connect,
            child: const Text('Connect gateway'),
          ),
        ],
        if (_error case final error?) _Note(error, attention: true),
        const _Section('Voice'),
        _Data(
          query: 'voice locale',
          load: (store) => store.coachComposer(),
          builder: (context, settings) => _Tile(
            title: 'Dictation language',
            subtitle: settings.locale == 'de-DE' ? 'German' : 'English',
            icon: Icons.mic_none,
            onTap: () async {
              final language = await _sheetChoice(
                context,
                'Dictation language',
                const ['en-GB', 'de-DE'],
                (value) => value == 'de-DE' ? 'German' : 'English',
              );
              if (language == null || !context.mounted) return;
              await _attempt(
                context,
                () => _AppScope.read(context).saveVoiceLocale(language),
              );
            },
          ),
        ),
        const _Note(
          'Dictation and reading use installed Android voices. Dictated text stays editable until you send it.',
        ),
        _Tile(
          title: 'What my coach knows',
          subtitle: 'Confirmed preferences and data sharing',
          icon: Icons.lock_outline,
          onTap: () =>
              _push(context, const _CoachPrivacyScreen(), '/settings/memory'),
        ),
      ],
    );
  }
}

class _CoachPrivacyScreen extends StatelessWidget {
  const _CoachPrivacyScreen();
  @override
  Widget build(BuildContext context) => _Data<Profile>(
    query: 'coach privacy',
    load: (store) => store.profile(),
    builder: (context, profile) => _Page(
      children: [
        const _Heading('What my coach knows', back: true),
        const _Section('You confirmed'),
        if (profile.confirmedRoutine) ...[
          _Tile(
            title: 'Food preference',
            subtitle: profile.routine.diet,
            icon: Icons.restaurant_outlined,
            onTap: () => _push(
              context,
              _RoutineEditor(profile: profile),
              '/settings/routine',
            ),
          ),
          _Tile(
            title: 'Training routine',
            subtitle:
                '${profile.routine.gym} · ${_weekdayLabels(profile.routine.days).join(', ')}',
            icon: Icons.fitness_center,
            onTap: () => _push(
              context,
              _RoutineEditor(profile: profile),
              '/settings/routine',
            ),
          ),
        ],
        if (profile.goal.approvedAt != null)
          _Tile(
            title: 'Working goal',
            subtitle:
                '${amountText(profile.goal.primary)}% · ${_date(profile.goal.checkpoint)}',
            icon: Icons.flag_outlined,
            onTap: () => _push(
              context,
              _ProfileEditor(profile: profile),
              '/settings/profile',
            ),
          ),
        if (!profile.confirmedRoutine && profile.goal.approvedAt == null)
          const _Note('Finish setup to confirm preferences for the coach.'),
        const _Section('Data sharing'),
        const _Note(
          'Coach requests send your message and the context you select to your private gateway and OpenAI. Food analysis sends the selected crop or description. Weekly drafts send the week’s displayed summary.',
        ),
        const _Note(
          'Conversation history and confirmed entries are stored in your private on-device diary.',
        ),
      ],
    ),
  );
}

class _DictateButton extends StatefulWidget {
  const _DictateButton({required this.onText, this.enabled = true});
  final ValueChanged<String> onText;
  final bool enabled;
  @override
  State<_DictateButton> createState() => _DictateButtonState();
}

class _DictateButtonState extends State<_DictateButton> {
  bool _listening = false;
  VoiceDevice? _active;
  int? _tab;
  int _activation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tab = _Tabs.watchIndex(context);
    final visible = ModalRoute.isCurrentOf(context) != false;
    _tab ??= tab;
    if (_listening && (tab != _tab || !visible)) {
      _activation++;
      _listening = false;
      unawaited(_active!.stopListening(cancel: true));
    }
  }

  Future<void> _toggle() async {
    if (_listening) {
      await _active?.stopListening();
      return;
    }
    final voice = _AppScope.voice(context);
    final store = _AppScope.read(context);
    final activation = ++_activation;
    _active = voice;
    setState(() => _listening = true);
    try {
      final settings = await store.coachComposer();
      if (!mounted || activation != _activation) return;
      final text = await voice.listen(settings.locale);
      if (mounted &&
          activation == _activation &&
          text != null &&
          text.trim().isNotEmpty) {
        widget.onText(text.trim());
      }
    } on VoiceFailure catch (error) {
      if (mounted && activation == _activation) _notice(context, error.message);
    } finally {
      if (mounted && activation == _activation) {
        setState(() => _listening = false);
      }
    }
  }

  @override
  void dispose() {
    if (_listening && _active != null) {
      unawaited(_active!.stopListening(cancel: true));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: _listening ? 'Stop dictation' : 'Dictate',
    style: IconButton.styleFrom(
      minimumSize: const Size(48, 48),
      foregroundColor: _green,
    ),
    icon: Icon(_listening ? Icons.stop_circle_outlined : Icons.mic_none),
    onPressed: widget.enabled ? _toggle : null,
  );
}
