import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'ai_contracts.dart';

abstract interface class VoiceDevice {
  Future<String?> listen(String locale);
  Future<void> stopListening({bool cancel = false});
  Future<void> speak(String text, String locale);
  Future<void> stopSpeaking();
}

class VoiceFailure implements Exception {
  const VoiceFailure(this.code);
  final String code;
  String get message => switch (code) {
    'permission' =>
      'Allow microphone access for dictation, or type your message.',
    'no_match' => 'No words were recognized. Try again or type your message.',
    'tts_unavailable' => 'An offline Android reading voice is unavailable.',
    _ => 'On-device dictation is unavailable. You can type your message.',
  };
}

class AndroidVoice implements VoiceDevice {
  const AndroidVoice();
  static const _channel = MethodChannel('transformation/voice');

  @override
  Future<String?> listen(String locale) async {
    try {
      return await _invoke<String>(
        'listen',
        locale,
      ).timeout(const Duration(seconds: 36));
    } on TimeoutException {
      await stopListening(cancel: true);
      throw const VoiceFailure('no_match');
    }
  }

  @override
  Future<void> stopListening({bool cancel = false}) async {
    try {
      await _invoke<void>('stopListening', cancel);
    } on VoiceFailure {
      // The platform may have already released the microphone.
    }
  }

  @override
  Future<void> speak(String text, String locale) async {
    await _invoke<void>('speak', {'text': text, 'locale': locale});
  }

  @override
  Future<void> stopSpeaking() async {
    try {
      await _invoke<void>('stopSpeaking');
    } on VoiceFailure {
      // There is no active platform voice to stop.
    }
  }

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      throw const VoiceFailure('unavailable');
    } on PlatformException catch (error) {
      throw VoiceFailure(error.code);
    }
  }
}

Future<Uint8List> prepareFoodPhoto(File file, Rect crop) async {
  try {
    final bytes = await const MethodChannel('transformation/local')
        .invokeMethod<Uint8List>('prepareFoodCrop', {
          'path': file.path,
          'area': [crop.left, crop.top, crop.right, crop.bottom],
        });
    if (bytes == null || bytes.length > 650000 || bytes.length < 8) {
      throw const AiFailure('photo');
    }
    return bytes;
  } on MissingPluginException {
    throw const AiFailure('photo');
  } on PlatformException {
    throw const AiFailure('photo');
  }
}
