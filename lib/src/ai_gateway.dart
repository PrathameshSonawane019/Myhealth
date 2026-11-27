import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'ai_contracts.dart';

class AiConnection {
  const AiConnection(this.origin, this.installationId);
  final String origin, installationId;
}

abstract interface class AiGateway {
  Future<AiConnection?> connection();
  Future<AiConnection> enroll(String address, String code);
  Future<void> disconnect();
  Future<AiJson> coach(AiJson request);
  Future<AiJson> food(AiJson request);
  Future<AiJson> weekly(AiJson request);
}

class PrivateGateway implements AiGateway {
  const PrivateGateway();
  static const _secure = MethodChannel('transformation/private');

  @override
  Future<AiConnection?> connection() async {
    final current = await _credentials();
    return current == null
        ? null
        : AiConnection(current.origin.toString(), current.id);
  }

  @override
  Future<AiConnection> enroll(String address, String code) async {
    final origin = gatewayOrigin(address);
    final enrollment = code.trim();
    if (!RegExp(r'^[A-Za-z0-9_-]{32}$').hasMatch(enrollment)) {
      throw const AiFailure('invalid_enrollment');
    }
    final response = await _post(origin, '/v1/enroll', {'code': enrollment});
    final data = wireMap(response, {
      'schema_version',
      'installation_id',
      'token',
    });
    final id = wireText(data['installation_id'], 36);
    final token = wireText(data['token'], 43);
    if (data['schema_version'] != 1 ||
        !_installationId.hasMatch(id) ||
        !_token.hasMatch(token)) {
      throw const AiFailure('invalid_output');
    }
    await _storage<void>('saveGateway', {
      'address': origin.toString(),
      'id': id,
      'token': token,
    });
    return AiConnection(origin.toString(), id);
  }

  @override
  Future<void> disconnect() => _storage<void>('clearGateway');

  @override
  Future<AiJson> coach(AiJson request) => _call('/v1/coach/turn', request);
  @override
  Future<AiJson> food(AiJson request) => _call('/v1/food/parse', request);
  @override
  Future<AiJson> weekly(AiJson request) => _call('/v1/reviews/draft', request);

  Future<_GatewayCredential?> _credentials() async {
    final Object? saved;
    try {
      saved = await _secure.invokeMethod<Object?>('readGateway');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      throw const AiFailure('secure_storage');
    }
    if (saved == null) return null;
    if (saved is! Map<Object?, Object?> ||
        saved['address'] is! String ||
        saved['id'] is! String ||
        saved['token'] is! String) {
      throw const AiFailure('secure_storage');
    }
    final id = saved['id']! as String;
    final token = saved['token']! as String;
    if (!_installationId.hasMatch(id) || !_token.hasMatch(token)) {
      throw const AiFailure('secure_storage');
    }
    return _GatewayCredential(
      gatewayOrigin(saved['address']! as String),
      id,
      token,
    );
  }

  Future<T?> _storage<T>(String method, [Object? arguments]) async {
    try {
      return await _secure.invokeMethod<T>(method, arguments);
    } on PlatformException {
      throw const AiFailure('secure_storage');
    } on MissingPluginException {
      throw const AiFailure('secure_storage');
    }
  }

  Future<AiJson> _call(String path, AiJson request) async {
    final credential = await _credentials();
    if (credential == null) throw const AiFailure('not_enrolled');
    return _post(credential.origin, path, request, token: credential.token);
  }

  Future<AiJson> _post(
    Uri origin,
    String path,
    AiJson payload, {
    String? token,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      return await (() async {
        final request = await client.postUrl(origin.replace(path: path));
        request.followRedirects = false;
        request.headers.contentType = ContentType.json;
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        if (token != null) {
          request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        }
        final data = utf8.encode(jsonEncode(payload));
        request.contentLength = data.length;
        request.add(data);
        final response = await request.close();
        final bytes = BytesBuilder(copy: false);
        await for (final part in response) {
          bytes.add(part);
          if (bytes.length > 64 * 1024) throw const AiFailure('invalid_output');
        }
        final decoded = jsonDecode(utf8.decode(bytes.takeBytes()));
        if (decoded is! AiJson) throw const AiFailure('invalid_output');
        if (response.statusCode != HttpStatus.ok) {
          final error = decoded['error'];
          throw AiFailure(
            error is AiJson && error['code'] is String
                ? error['code']! as String
                : response.statusCode == HttpStatus.unauthorized
                ? 'unauthorized'
                : 'offline',
          );
        }
        return decoded;
      })().timeout(const Duration(seconds: 38));
    } on TimeoutException {
      throw const AiFailure('timeout');
    } on IOException {
      throw const AiFailure('offline');
    } on FormatException {
      throw const AiFailure('invalid_output');
    } finally {
      client.close(force: true);
    }
  }
}

Uri gatewayOrigin(String address) {
  final uri = Uri.tryParse(address.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      uri.port < 1 ||
      uri.port > 65535) {
    throw const AiFailure('invalid_url');
  }
  return uri.replace(path: '');
}

final _installationId = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
);
final _token = RegExp(r'^[A-Za-z0-9_-]{43}$');

class _GatewayCredential {
  const _GatewayCredential(this.origin, this.id, this.token);
  final Uri origin;
  final String id, token;
}
