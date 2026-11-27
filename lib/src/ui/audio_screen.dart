part of 'app.dart';

void _openAudio(BuildContext context) =>
    _push(context, const _AudioScreen(), '/audio');

String _audioOffset(int milliseconds) =>
    _elapsed(Duration(milliseconds: milliseconds));

AudioTrack? _selectedAudio(AudioLibrary library, AudioPlayback playback) =>
    library.tracks.where((track) => track.id == playback.trackId).firstOrNull ??
    library.tracks.firstOrNull;

class _AudioWatcher extends StatefulWidget {
  const _AudioWatcher({required this.builder});
  final Widget Function(BuildContext, AudioPlayback, Future<void> Function())
  builder;
  @override
  State<_AudioWatcher> createState() => _AudioWatcherState();
}

class _AudioWatcherState extends State<_AudioWatcher>
    with WidgetsBindingObserver {
  AudioPlayback _playback = idleAudio;
  Timer? _timer;
  bool _visible = false, _foreground = true, _reading = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.isCurrentOf(context);
    _visible =
        route != false &&
        _Tabs.watchIndex(context) == _Tabs.routeIndex(context);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  void _sync() {
    if (_foreground && _visible && _timer == null) {
      unawaited(_refresh());
      _timer = Timer.periodic(
        const Duration(seconds: 1),
        (_) => unawaited(_refresh()),
      );
    } else if (!_foreground || !_visible) {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _refresh() async {
    if (!mounted || _reading) return;
    _reading = true;
    try {
      final result = await _AppScope.audio(context).playback();
      if (mounted && result != _playback) setState(() => _playback = result);
    } finally {
      _reading = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _playback, _refresh);
}

class _AudioShortcut extends StatelessWidget {
  const _AudioShortcut();

  @override
  Widget build(BuildContext context) => _Data<AudioLibrary>(
    query: 'audio shortcut',
    load: (store) => store.audioLibrary(),
    builder: (context, library) {
      if (library.tracks.isEmpty) {
        return _Tile(
          title: 'Audio library',
          subtitle: library.playlist == null
              ? 'Add local files or a playlist'
              : 'YouTube playlist',
          icon: Icons.headphones,
          onTap: () => _openAudio(context),
        );
      }
      return _AudioWatcher(
        builder: (context, playback, refresh) {
          final track = _selectedAudio(library, playback)!;
          final current = track.id == playback.trackId;
          final device = _AppScope.audio(context);
          final playing = current && playback.playing;
          final problem = current && playback.error != null;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Tile(
                title: problem
                    ? 'Review audio source'
                    : playing
                    ? 'Pause audio'
                    : current && playback.positionMs > 0
                    ? 'Resume audio'
                    : 'Play audio',
                subtitle:
                    '${track.title}${current ? ' · ${_audioOffset(playback.positionMs)}' : ''}',
                icon: playing
                    ? Icons.pause_circle_outline
                    : Icons.play_circle_outline,
                onTap: current && playback.loading
                    ? null
                    : () async {
                        if (problem) {
                          _openAudio(context);
                          return;
                        }
                        await _attempt(
                          context,
                          playing ? device.pause : () => device.play(track),
                        );
                        await refresh();
                      },
              ),
              TextButton(
                onPressed: () => _openAudio(context),
                child: const Text('Audio library'),
              ),
            ],
          );
        },
      );
    },
  );
}

class _AudioScreen extends StatefulWidget {
  const _AudioScreen();
  @override
  State<_AudioScreen> createState() => _AudioScreenState();
}

class _AudioScreenState extends State<_AudioScreen> {
  bool _working = false;
  double? _scrubbing;

  Future<void> _import({AudioTrack? track}) async {
    if (_working) return;
    final device = _AppScope.audio(context);
    final store = _AppScope.read(context);
    setState(() => _working = true);
    try {
      await _attempt(context, () async {
        final files = await device.pick(multiple: track == null);
        if (files.isEmpty) return;
        if (track == null) {
          await store.importAudio(files);
        } else {
          final file = files.first;
          await store.relinkAudio(track, file);
          if (mounted) {
            await device.play(AudioTrack(track.id, track.title, file.uri));
          }
        }
      });
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _playlist(Uri? current) async {
    final store = _AppScope.read(context);
    final link = await showDialog<String>(
      context: context,
      builder: (context) => _PlaylistDialog(current),
    );
    if (!mounted || link == null) return;
    await _attempt(
      context,
      link.isEmpty ? store.clearPlaylist : () => store.savePlaylist(link),
    );
  }

  @override
  Widget build(BuildContext context) => _Data<AudioLibrary>(
    query: 'audio library',
    load: (store) => store.audioLibrary(),
    builder: (context, library) => _AudioWatcher(
      builder: (context, playback, refresh) {
        final device = _AppScope.audio(context);
        final selected = _selectedAudio(library, playback);
        final current = selected != null && playback.trackId == selected.id;
        final total = current ? playback.durationMs : null;
        final position = current ? playback.positionMs : 0;
        final playing = current && playback.playing;
        final loading = current && playback.loading;
        final problem = current ? playback.error : null;
        final playlist = library.playlist;
        return _Page(
          pageKey: 'audio-library',
          children: [
            const _Heading(audioSeries, kicker: 'Audio library', back: true),
            if (selected != null) ...[
              _Hero(
                label: loading
                    ? 'OPENING AUDIO'
                    : playing
                    ? 'NOW PLAYING'
                    : 'LOCAL AUDIO',
                title: selected.title,
                detail: current && playback.completed
                    ? 'Completed'
                    : '${_audioOffset(position)} elapsed',
                actions: [
                  FilledButton(
                    style: _onHero(),
                    onPressed: _working || loading
                        ? null
                        : () async {
                            await _attempt(
                              context,
                              playing
                                  ? device.pause
                                  : () => device.play(selected),
                            );
                            await refresh();
                          },
                    child: Text(
                      playing
                          ? 'Pause audio'
                          : position > 0
                          ? 'Resume audio'
                          : 'Play audio',
                    ),
                  ),
                  if (problem == 'source' || problem == 'format')
                    OutlinedButton(
                      style: _heroOutline(),
                      onPressed: _working
                          ? null
                          : () => _import(track: selected),
                      child: const Text('Relink file'),
                    ),
                ],
              ),
              if (problem != null)
                _Note(AudioFailure(problem).message, attention: true),
              if (total != null && total > 0)
                _ShoppingCard(
                  children: [
                    Slider(
                      value: (_scrubbing ?? position.toDouble()).clamp(
                        0.0,
                        total.toDouble(),
                      ),
                      max: total.toDouble(),
                      label: _audioOffset((_scrubbing ?? position).round()),
                      semanticFormatterCallback: (value) =>
                          '${_audioOffset(value.round())} elapsed',
                      onChanged: current && playback.seekable && !loading
                          ? (value) => setState(() => _scrubbing = value)
                          : null,
                      onChangeEnd: (value) async {
                        await _attempt(
                          context,
                          () => device.seek(value.round()),
                        );
                        await refresh();
                        if (mounted) setState(() => _scrubbing = null);
                      },
                    ),
                    Text(
                      '${_audioOffset((_scrubbing ?? position).round())} / ${_audioOffset(total)}',
                    ),
                  ],
                ),
              const _Section('Episodes'),
              for (final (index, item) in library.tracks.indexed)
                _Tile(
                  title: item.title,
                  subtitle:
                      'Episode ${index + 1} · ${item.id == playback.trackId && playback.playing ? 'Playing' : 'Local audio'}',
                  icon: Icons.play_circle_outline,
                  onTap: _working
                      ? null
                      : () async {
                          setState(() => _scrubbing = null);
                          await _attempt(context, () => device.play(item));
                          await refresh();
                        },
                ),
              if (library.tracks.length > 1)
                OutlinedButton(
                  onPressed: () =>
                      _push(context, const _AudioOrderScreen(), '/audio/order'),
                  child: const Text('Reorder episodes'),
                ),
            ] else if (playlist == null)
              const _Note(
                'Add audio stored on your phone or save your YouTube playlist link.',
              ),
            _ButtonRow([
              FilledButton(
                onPressed: _working ? null : _import,
                child: const Text('Add audio files'),
              ),
              OutlinedButton(
                onPressed: _working ? null : () => _playlist(playlist),
                child: Text(
                  playlist == null ? 'Add playlist link' : 'Edit playlist link',
                ),
              ),
            ]),
            if (playlist != null)
              _Tile(
                title: 'Open YouTube playlist',
                subtitle: 'External playback · Position is managed by YouTube',
                icon: Icons.open_in_new,
                onTap: () =>
                    _attempt(context, () => device.openPlaylist(playlist)),
              ),
          ],
        );
      },
    ),
  );
}

class _PlaylistDialog extends StatefulWidget {
  const _PlaylistDialog(this.current);
  final Uri? current;
  @override
  State<_PlaylistDialog> createState() => _PlaylistDialogState();
}

class _PlaylistDialogState extends State<_PlaylistDialog> {
  late final _link = TextEditingController(text: widget.current?.toString());
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('YouTube playlist'),
    content: TextField(
      controller: _link,
      keyboardType: TextInputType.url,
      decoration: InputDecoration(
        labelText: 'Playlist link',
        errorText: _error,
        errorMaxLines: 2,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      if (widget.current != null)
        TextButton(
          onPressed: () => Navigator.pop(context, ''),
          child: const Text('Remove link'),
        ),
      FilledButton(
        onPressed: () {
          try {
            Navigator.pop(context, youtubePlaylist(_link.text).toString());
          } on RuleViolation catch (error) {
            setState(() => _error = error.message);
          }
        },
        child: const Text('Save link'),
      ),
    ],
  );
}

class _AudioOrderScreen extends StatelessWidget {
  const _AudioOrderScreen();
  @override
  Widget build(BuildContext context) => _Data<AudioLibrary>(
    query: 'audio order',
    load: (store) => store.audioLibrary(),
    builder: (context, library) {
      final store = _AppScope.read(context);
      return _Page(
        children: [
          const _Heading('Episode order', back: true),
          for (final (index, track) in library.tracks.indexed)
            _Tile(
              title: track.title,
              subtitle: 'Episode ${index + 1}',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Move ${track.title} up',
                    icon: const Icon(Icons.arrow_upward),
                    onPressed: index == 0
                        ? null
                        : () => _attempt(
                            context,
                            () => store.moveAudio(track.id, -1),
                          ),
                  ),
                  IconButton(
                    tooltip: 'Move ${track.title} down',
                    icon: const Icon(Icons.arrow_downward),
                    onPressed: index == library.tracks.length - 1
                        ? null
                        : () => _attempt(
                            context,
                            () => store.moveAudio(track.id, 1),
                          ),
                  ),
                ],
              ),
            ),
        ],
      );
    },
  );
}
