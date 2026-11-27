part of 'store.dart';

extension AudioRepository on LocalStore {
  Future<AudioLibrary> audioLibrary() async {
    final preference = await _row(
      'SELECT playlist_url FROM audio_preferences WHERE profile_id = ?',
      [_profileId],
    );
    final link = preference?.read<String>('playlist_url');
    return (
      tracks: [
        for (final row in await _rows(
          'SELECT * FROM audio_tracks WHERE profile_id = ? ORDER BY position, rowid',
          [_profileId],
        ))
          AudioTrack(row.read('id'), row.read('title'), row.read('uri')),
      ],
      playlist: link == null ? null : Uri.parse(link),
    );
  }

  Future<void> importAudio(List<AudioDocument> selected) => _write(() async {
    final existing = (await audioLibrary()).tracks;
    final added = existing.map((track) => track.uri).toSet();
    final files = [...selected]..sort(_audioOrder);
    var position = existing.length;
    for (final file in files) {
      final title = _audioTitle(file);
      if (!added.add(file.uri)) continue;
      await _sql('INSERT INTO audio_tracks VALUES (?, ?, ?, ?, ?)', [
        newId(),
        _profileId,
        title,
        file.uri,
        position++,
      ]);
    }
  });

  Future<void> relinkAudio(AudioTrack track, AudioDocument source) =>
      _write(() async {
        _audioTitle(source);
        final library = (await audioLibrary()).tracks;
        if (library.every(
          (entry) => entry.id != track.id || entry.uri != track.uri,
        )) {
          throw const RuleViolation('This audio item changed. Open it again.');
        }
        if (library.any(
          (entry) => entry.id != track.id && entry.uri == source.uri,
        )) {
          throw const RuleViolation(
            'That file is already linked to another item.',
          );
        }
        await _sql(
          'UPDATE audio_tracks SET uri = ? WHERE profile_id = ? AND id = ?',
          [source.uri, _profileId, track.id],
        );
      });

  Future<void> moveAudio(String id, int direction) => _write(() async {
    final tracks = (await audioLibrary()).tracks;
    final from = tracks.indexWhere((track) => track.id == id);
    final dest = from + direction;
    if (from < 0 || direction.abs() != 1 || dest < 0 || dest >= tracks.length) {
      return;
    }
    await _sql('UPDATE audio_tracks SET position = ? WHERE id = ?', [dest, id]);
    await _sql('UPDATE audio_tracks SET position = ? WHERE id = ?', [
      from,
      tracks[dest].id,
    ]);
  });

  Future<void> savePlaylist(String link) => _write(() async {
    final playlist = youtubePlaylist(link);
    await _sql(
      '''
      INSERT INTO audio_preferences VALUES (?, ?) ON CONFLICT(profile_id) DO UPDATE SET playlist_url = excluded.playlist_url
    ''',
      [_profileId, playlist.toString()],
    );
  });

  Future<void> clearPlaylist() => _write(
    () => _sql('DELETE FROM audio_preferences WHERE profile_id = ?', [
      _profileId,
    ]),
  );
}

String _audioTitle(AudioDocument file) {
  final uri = Uri.tryParse(file.uri);
  final title = file.title.trim();
  if (uri == null ||
      uri.scheme != 'content' ||
      uri.host.isEmpty ||
      file.uri.length > 4096 ||
      title.isEmpty) {
    throw const RuleViolation(
      'Choose audio files from the Android file picker.',
    );
  }
  return title.length <= 180 ? title : title.substring(0, 180);
}

int _audioOrder(AudioDocument a, AudioDocument b) {
  final digits = RegExp(r'\d+');
  final left = int.tryParse(digits.firstMatch(a.title)?.group(0) ?? '');
  final right = int.tryParse(digits.firstMatch(b.title)?.group(0) ?? '');
  if (left != null && right != null && left != right) {
    return left.compareTo(right);
  }
  return a.title.toLowerCase().compareTo(b.title.toLowerCase());
}
