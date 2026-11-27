import 'package:flutter/services.dart';

import 'domain.dart';

const audioSeries = 'Ashtavakra Maha Geeta';

class AudioDocument {
  const AudioDocument(this.uri, this.title);
  final String uri, title;
}

class AudioTrack {
  const AudioTrack(this.id, this.title, this.uri);
  final String id, title, uri;
}

typedef AudioLibrary = ({List<AudioTrack> tracks, Uri? playlist});
typedef AudioPlayback = ({
  String? trackId,
  int positionMs,
  int? durationMs,
  bool playing,
  bool loading,
  bool completed,
  bool seekable,
  String? error,
});

const idleAudio = (
  trackId: null,
  positionMs: 0,
  durationMs: null,
  playing: false,
  loading: false,
  completed: false,
  seekable: false,
  error: null,
);

class AudioFailure implements Exception {
  const AudioFailure(this.code);
  final String code;
  String get message => switch (code) {
    'source' =>
      'This audio file is unavailable. Relink it to keep your position.',
    'format' =>
      'Android could not play this audio format. Choose another file.',
    'focus' =>
      'Audio is in use. Try playing again after the other audio stops.',
    'picker' =>
      'The Android file picker could not open or keep access to the selected files.',
    'link' => 'The playlist could not open on this device.',
    _ => 'Audio is unavailable on this device.',
  };
}

abstract interface class AudioDevice {
  Future<List<AudioDocument>> pick({required bool multiple});
  Future<AudioPlayback> playback();
  Future<void> play(AudioTrack track);
  Future<void> pause();
  Future<void> seek(int positionMs);
  Future<void> openPlaylist(Uri playlist);
}

class AndroidAudio implements AudioDevice {
  const AndroidAudio();
  static const _bridge = MethodChannel('transformation/audio');

  @override
  Future<List<AudioDocument>> pick({required bool multiple}) async {
    final selected = await _call<List<Object?>>('pick', multiple);
    return [
      for (final item in selected ?? const [])
        if (item case {'uri': final String uri, 'title': final String title})
          AudioDocument(uri, title),
    ];
  }

  @override
  Future<AudioPlayback> playback() async {
    try {
      final state = await _call<Map<Object?, Object?>>('state');
      return (
        trackId: state?['trackId'] as String?,
        positionMs: state?['positionMs'] as int? ?? 0,
        durationMs: state?['durationMs'] as int?,
        playing: state?['playing'] == true,
        loading: state?['loading'] == true,
        completed: state?['completed'] == true,
        seekable: state?['seekable'] == true,
        error: state?['error'] as String?,
      );
    } on AudioFailure {
      return idleAudio;
    }
  }

  @override
  Future<void> play(AudioTrack track) => _call<void>('play', {
    'id': track.id,
    'title': track.title,
    'uri': track.uri,
  });

  @override
  Future<void> pause() => _call<void>('pause');

  @override
  Future<void> seek(int positionMs) => _call<void>('seek', positionMs);

  @override
  Future<void> openPlaylist(Uri playlist) =>
      _call<void>('openPlaylist', playlist.toString());

  Future<T?> _call<T>(String method, [Object? args]) async {
    try {
      return await _bridge.invokeMethod<T>(method, args);
    } on PlatformException catch (error) {
      throw AudioFailure(error.code);
    } on MissingPluginException {
      throw const AudioFailure('unavailable');
    }
  }
}

Uri youtubePlaylist(String text) {
  final uri = Uri.tryParse(text.trim());
  final lists = uri?.queryParametersAll['list'];
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.userInfo.isNotEmpty ||
      uri.port != 443 ||
      !const {
        'youtube.com',
        'www.youtube.com',
        'm.youtube.com',
        'music.youtube.com',
        'youtu.be',
      }.contains(uri.host) ||
      lists?.length != 1 ||
      !RegExp(r'^[A-Za-z0-9_-]{8,128}$').hasMatch(lists!.single)) {
    throw const RuleViolation(
      'Enter an HTTPS YouTube link that includes a playlist.',
    );
  }
  return Uri.https('www.youtube.com', '/playlist', {'list': lists.single});
}
