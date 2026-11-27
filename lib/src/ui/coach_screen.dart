part of 'app.dart';

class _CoachScreen extends StatefulWidget {
  const _CoachScreen();
  @override
  State<_CoachScreen> createState() => _CoachScreenState();
}

class _CoachScreenState extends State<_CoachScreen> {
  final _composer = TextEditingController();
  bool _loaded = false, _sending = false, _edited = false;
  CoachIntent _intent = CoachIntent.chat;
  int _limit = 20;
  Future<void> _writes = Future.value();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loaded) return;
    _loaded = true;
    final store = _AppScope.read(context);
    unawaited(
      store.coachComposer().then((saved) {
        if (mounted && !_edited) _composer.text = saved.text;
      }),
    );
  }

  void _persist(String text) {
    _edited = true;
    final store = _AppScope.read(context);
    _writes = _writes.then((_) async {
      try {
        await store.saveCoachComposer(text);
      } catch (_) {
        if (mounted) _notice(context, 'The message draft could not be saved.');
      }
    });
  }

  void _setText(String value) {
    final text = value.length <= 1200 ? value : value.substring(0, 1200);
    _composer.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    _persist(text);
  }

  @override
  void dispose() {
    _composer.dispose();
    super.dispose();
  }

  Future<void> _send({CoachTurn? retry}) async {
    if (_sending) return;
    final message = retry?.text ?? _composer.text.trim();
    if (message.isEmpty) return;
    final service = _AppScope.ai(context);
    final fixture = service.store.mode == StoreMode.fixtures;
    final intent = retry?.intent ?? _intent;
    setState(() => _sending = true);
    try {
      final consent = await _coachConsent(
        context,
        fixture: fixture,
        retry: retry != null,
      );
      if (consent == null || !mounted) return;
      await _writes;
      if (!mounted) return;
      await _attempt(
        context,
        () => service.sendCoach(
          id: retry?.id ?? service.store.newId(),
          text: message,
          intent: intent,
          shareDaily: consent.day,
          shareLastTurn: consent.previous,
          clearComposer: retry == null,
          onQueued: () {
            if (retry == null && mounted) {
              _composer.clear();
              _intent = CoachIntent.chat;
            }
          },
        ),
      );
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) => _Data<List<CoachTurn>>(
    query: ('coach conversation', _limit),
    load: (store) => store.coachTurns(limit: _limit),
    builder: (context, turns) {
      final day = _AppScope.watch(context).clock.today;
      final content = <Widget>[
        if (turns.length == _limit)
          TextButton(
            onPressed: () => setState(() => _limit += 20),
            child: const Text('Earlier messages'),
          ),
        if (turns.isEmpty)
          _Tile(
            title: 'Quick check-in',
            subtitle: 'Body, mood and hunger',
            icon: Icons.favorite_border,
            onTap: () => _openCheckIn(context, day),
          ),
        for (final turn in turns) ...[
          _CoachBubble(text: turn.text, user: true),
          if (turn.reply case final reply?) ...[
            _CoachBubble(text: reply.text),
            if (reply.question case final question?)
              _QuestionCard(question: question, onAnswer: _setText),
            if (turn.proposalId case final id?)
              _ProposalCard(id: id, turn: turn),
            _CoachTools(turn: turn),
          ] else if (turn.status == CoachStatus.failed || !_sending)
            _ShoppingCard(
              children: [
                Text(
                  turn.error == null
                      ? 'This request was interrupted.'
                      : AiFailure(turn.error!).message,
                ),
                OutlinedButton(
                  onPressed: _sending ? null : () => _send(retry: turn),
                  child: const Text('Retry'),
                ),
              ],
            )
          else
            const Center(child: LinearProgressIndicator()),
        ],
      ];
      return SafeArea(
        bottom: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 576),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Heading(
                    'Your coach',
                    action: _SquareButton(
                      icon: Icons.tune,
                      label: 'Coach settings',
                      onPressed: () => _push(
                        context,
                        const _GatewayScreen(),
                        '/settings/coach',
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView(
                      reverse: turns.isNotEmpty,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      children: turns.isEmpty
                          ? _spaced(content)
                          : _spaced(content).reversed.toList(),
                    ),
                  ),
                  if (MediaQuery.viewInsetsOf(context).bottom == 0) ...[
                    _ButtonRow([
                      OutlinedButton(
                        onPressed: _sending
                            ? null
                            : () {
                                _intent = CoachIntent.meals;
                                _setText(
                                  'What is a practical meal option for today?',
                                );
                              },
                        child: const Text('Ask about meals'),
                      ),
                      OutlinedButton(
                        onPressed: () => _push(
                          context,
                          const _WeeklyScreen(),
                          '/progress/weekly',
                        ),
                        child: const Text('Review my week'),
                      ),
                    ]),
                    const SizedBox(height: 8),
                  ],
                  TextField(
                    controller: _composer,
                    enabled: !_sending,
                    minLines: 1,
                    maxLines: 3,
                    maxLength: 1200,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      labelText: 'Message or speak',
                      counterText: '',
                      suffixIcon: _DictateButton(
                        enabled: !_sending,
                        onText: (text) => _setText(
                          [
                            _composer.text.trim(),
                            text,
                          ].where((part) => part.isNotEmpty).join(' '),
                        ),
                      ),
                    ),
                    onChanged: _persist,
                  ),
                  const SizedBox(height: 6),
                  FilledButton(
                    onPressed: _sending ? null : _send,
                    child: const Text('Send message'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    },
  );
}

Future<({bool day, bool previous})?> _coachConsent(
  BuildContext context, {
  required bool fixture,
  required bool retry,
}) {
  var daily = true;
  var previous = false;
  return showDialog<({bool day, bool previous})>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(retry ? 'Retry coach message?' : 'Send coach message?'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                fixture
                    ? 'Uses a local development reply.'
                    : 'Your message and selected context go to your private gateway and OpenAI.',
              ),
              SwitchListTile(
                title: const Text('Today’s summary'),
                subtitle: const Text(
                  'Confirmed preferences, check-in, plan and recorded meal totals',
                ),
                contentPadding: EdgeInsets.zero,
                value: daily,
                onChanged: (value) => setState(() => daily = value),
              ),
              SwitchListTile(
                title: const Text('Previous exchange'),
                contentPadding: EdgeInsets.zero,
                value: previous,
                onChanged: (value) => setState(() => previous = value),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(context, (day: daily, previous: previous)),
            child: const Text('Send to coach'),
          ),
        ],
      ),
    ),
  );
}

class _CoachBubble extends StatelessWidget {
  const _CoachBubble({required this.text, this.user = false});
  final String text;
  final bool user;
  @override
  Widget build(BuildContext context) => Align(
    alignment: user ? Alignment.centerRight : Alignment.centerLeft,
    child: FractionallySizedBox(
      widthFactor: .92,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: user ? _forest : _leaf,
          borderRadius: BorderRadius.circular(17),
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                user ? 'YOU' : 'COACH',
                style: TextStyle(
                  color: user ? _leaf : _green,
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 6),
              SelectableText(
                text,
                style: TextStyle(color: user ? _white : _ink, height: 1.35),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({required this.question, required this.onAnswer});
  final CoachQuestion question;
  final ValueChanged<String> onAnswer;
  @override
  Widget build(BuildContext context) => _ShoppingCard(
    children: [
      Text(question.text),
      if (question.choices.isNotEmpty)
        Wrap(
          spacing: 6,
          runSpacing: 5,
          children: [
            for (final choice in question.choices)
              _Choice(
                value: choice,
                label: choice,
                selected: false,
                onTap: onAnswer,
              ),
          ],
        ),
    ],
  );
}

class _ProposalCard extends StatelessWidget {
  const _ProposalCard({required this.id, required this.turn});
  final String id;
  final CoachTurn turn;
  @override
  Widget build(BuildContext context) {
    final proposal = turn.reply!.proposal!;
    final status = turn.proposalStatus;
    final store = _AppScope.read(context);
    final title = switch (proposal.action) {
      AiAction.shorten => '${proposal.duration}-minute session',
      AiAction.move => 'Move session to ${_time(proposal.start!)}',
      AiAction.suggestMeal ||
      AiAction.swapMeal => '${proposal.slot!.label} suggestion',
    };
    final subtitle = switch (status) {
      ProposalStatus.applied => 'Applied to your day plan',
      ProposalStatus.dismissed => 'Dismissed',
      ProposalStatus.stale => 'Plan or context changed · Ask again',
      _ => 'Preview before applying',
    };
    return _Tile(
      title: title,
      subtitle: subtitle,
      icon: proposal.action.meal
          ? Icons.restaurant_outlined
          : Icons.fitness_center,
      onTap: status == ProposalStatus.pending
          ? () async {
              final preview = await _attempt(
                context,
                () => store.previewCoachProposal(id),
              );
              if (!context.mounted) return;
              if (preview == null) {
                _notice(
                  context,
                  'The plan or context changed. Ask for an updated suggestion.',
                );
                return;
              }
              await _push(
                context,
                _CoachProposalScreen(preview: preview),
                '/coach/proposal/$id',
              );
            }
          : null,
    );
  }
}

class _CoachProposalScreen extends StatefulWidget {
  const _CoachProposalScreen({required this.preview});
  final ProposalPreview preview;
  @override
  State<_CoachProposalScreen> createState() => _CoachProposalScreenState();
}

class _CoachProposalScreenState extends State<_CoachProposalScreen> {
  bool _working = false;
  Future<void> _apply() async {
    if (_working) return;
    final store = _AppScope.read(context);
    setState(() => _working = true);
    final result = await _attempt(
      context,
      () => store.applyCoachProposal(widget.preview.id),
    );
    if (!mounted) return;
    if (result == null) {
      setState(() => _working = false);
      return;
    }
    _notice(
      context,
      result.status == ProposalStatus.applied
          ? 'Plan updated'
          : 'The plan or context changed. Ask again.',
    );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => _Page(
    children: [
      const _Heading('Review proposed change', kicker: 'Coach', back: true),
      _Tile(
        title: 'Current plan',
        subtitle: widget.preview.previous,
        icon: Icons.event_note_outlined,
      ),
      _Tile(
        title: 'Proposed change',
        subtitle: widget.preview.replacement,
        icon: Icons.edit_calendar_outlined,
      ),
      _Note(widget.preview.proposal.reason),
      if (widget.preview.meal case final meal?) ...[
        _Note(
          '${meal.preparation} · ${meal.suggestion.portion?.label ?? 'Portion to confirm'}',
        ),
        const _Section('Ingredients'),
        for (final ingredient in meal.suggestion.ingredients)
          _Tile(
            title: ingredient.label,
            subtitle:
                '${ingredient.quantity} · ${meal.groceries.availability(ingredient).label}',
          ),
        if (meal.suggestion.instructions.trim().isNotEmpty)
          _Note(meal.suggestion.instructions),
        const _Note(
          'Linked grocery quantities update when you apply this meal.',
        ),
      ],
      FilledButton(
        onPressed: _working ? null : _apply,
        child: const Text('Apply change'),
      ),
      OutlinedButton(
        onPressed: _working
            ? null
            : () async {
                final store = _AppScope.read(context);
                final done = await _attempt(context, () async {
                  await store.dismissCoachProposal(widget.preview.id);
                  return true;
                });
                if (context.mounted && done == true) Navigator.pop(context);
              },
        child: const Text('Keep current plan'),
      ),
    ],
  );
}

class _CoachTools extends StatefulWidget {
  const _CoachTools({super.key, required this.turn});
  final CoachTurn turn;
  @override
  State<_CoachTools> createState() => _CoachToolsState();
}

class _CoachToolsState extends State<_CoachTools> {
  bool _reading = false;
  VoiceDevice? _active;
  int? _tab;
  int _activation = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tab = _Tabs.watchIndex(context);
    final visible = ModalRoute.isCurrentOf(context) != false;
    _tab ??= tab;
    if (_reading && (tab != _tab || !visible)) {
      _activation++;
      _reading = false;
      unawaited(_active!.stopSpeaking());
    }
  }

  @override
  void dispose() {
    if (_reading) unawaited(_active!.stopSpeaking());
    super.dispose();
  }

  Future<void> _read() async {
    final voice = _AppScope.voice(context);
    if (_reading) {
      _activation++;
      setState(() => _reading = false);
      await voice.stopSpeaking();
      return;
    }
    final store = _AppScope.read(context);
    final activation = ++_activation;
    _active = voice;
    setState(() => _reading = true);
    try {
      final prefs = await store.coachComposer();
      if (!mounted || activation != _activation) return;
      await voice.speak(widget.turn.reply!.text, prefs.locale);
    } on VoiceFailure catch (error) {
      if (mounted && activation == _activation) _notice(context, error.message);
    } finally {
      if (mounted && activation == _activation) {
        setState(() => _reading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final turn = widget.turn;
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        IconButton(
          tooltip: _reading ? 'Stop reading' : 'Read aloud',
          onPressed: _read,
          icon: Icon(
            _reading ? Icons.stop_circle_outlined : Icons.volume_up_outlined,
          ),
        ),
        if (turn.reply!.evidence.isNotEmpty)
          TextButton(
            onPressed: () =>
                _push(context, _EvidenceScreen(turn: turn), '/coach/evidence'),
            child: const Text('Evidence'),
          ),
        for (final feedback in CoachFeedback.values)
          _Choice(
            value: feedback,
            label: feedback == CoachFeedback.worked
                ? 'Worked'
                : 'Too much prep',
            selected: turn.feedback == feedback,
            onTap: (value) => _attempt(
              context,
              () => _AppScope.read(context).coachFeedback(turn.id, value),
            ),
          ),
      ],
    );
  }
}

class _EvidenceScreen extends StatelessWidget {
  const _EvidenceScreen({required this.turn});
  final CoachTurn turn;
  @override
  Widget build(BuildContext context) => _Page(
    children: [
      const _Heading('Evidence used', back: true),
      for (final id in turn.reply!.evidence)
        if (turn.evidence[id] case final fact?) _Note(fact),
      if (turn.intent != CoachIntent.weekly &&
          turn.day == _AppScope.read(context).clock.today)
        _Tile(
          title: 'Open day plan',
          icon: Icons.event_note_outlined,
          onTap: () => _openPlan(context, turn.day),
        ),
    ],
  );
}
