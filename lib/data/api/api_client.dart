import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../domain/api_errors.dart';
import '../../domain/models/app_config.dart';
import '../../domain/models/payload.dart';
import '../../domain/session_errors.dart';

/// Habla con la API de Telyser: pone el token, entiende los errores y avisa cuando la sesión ya no
/// sirve. Los repositorios de `api_repositories.dart` son los únicos que la usan.
class ApiClient {
  ApiClient(
    this._config, {
    required String? Function() token,
    required void Function(String? token) onUnauthorized,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
    this.uploadTimeout = const Duration(minutes: 5),
  })  : _token = token,
        _onUnauthorized = onUnauthorized,
        _client = client ?? http.Client();

  final AppConfig _config;
  final String? Function() _token; // el de la sesión abierta; null = nadie ha entrado
  final void Function(String? token) _onUnauthorized; // recibe el token que se usó: puede no ser ya el actual
  final http.Client _client;
  final Duration timeout;
  final Duration uploadTimeout; // un video tarda mucho más que lo demás

  Future<Map<String, dynamic>> get(String path, {Map<String, String>? query, Duration? timeout}) =>
      _send(http.Request('GET', _uri(path, query)), timeout: timeout);

  Future<Map<String, dynamic>> post(String path, Map<String, dynamic> body) =>
      _send(http.Request('POST', _uri(path))..headers['Content-Type'] = 'application/json'..body = jsonEncode(body));

  Future<Map<String, dynamic>> delete(String path) => _send(http.Request('DELETE', _uri(path)));

  /// Sube un archivo sin cargarlo completo en la memoria.
  Future<Map<String, dynamic>> upload(String path, Map<String, String> fields, String filePath) async => _send(
        http.MultipartRequest('POST', _uri(path))
          ..fields.addAll(fields)
          ..files.add(await http.MultipartFile.fromPath('file', filePath)),
        timeout: uploadTimeout,
      );

  void close() => _client.close();

  Uri _uri(String path, [Map<String, String>? query]) =>
      _config.api(path, query) ?? (throw StateError('La demostración no usa el servidor'));

  Future<Map<String, dynamic>> _send(http.BaseRequest request, {Duration? timeout}) async {
    final token = _token();
    request.headers['Accept'] = 'application/json';
    if (token != null) request.headers['Authorization'] = 'Bearer $token';

    final http.Response response;
    try {
      response = await _client.send(request).then(http.Response.fromStream).timeout(timeout ?? this.timeout);
    } on TimeoutException {
      throw const NoConnectionException();
    } on IOException { // sin red, servidor apagado, certificado inválido
      throw const NoConnectionException();
    } on http.ClientException { // la conexión se cortó a la mitad
      throw const NoConnectionException();
    }

    final body = _decode(response);
    if (response.statusCode < 300) {
      if (body == null) throw const NoConnectionException(); // contestó otra cosa: por ejemplo, el portal de un Wi-Fi
      return body;
    }
    if (response.statusCode == 401) {
      _onUnauthorized(token);
      throw const SessionExpiredException();
    }
    throw ApiValidationException(response.statusCode, body ?? const {});
  }

  /// El JSON de la respuesta; vacío si no trae contenido (204) y null si no es un objeto JSON.
  static Map<String, dynamic>? _decode(http.Response response) {
    if (response.bodyBytes.isEmpty) return response.statusCode == 204 ? const {} : null;
    try {
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      return data is Map<String, dynamic> ? data : null;
    } on FormatException {
      return null;
    }
  }
}

/// Un error con el detalle por campo que manda Laravel (`errors`), para que cada repositorio lo
/// traduzca. Fuera de `data/` solo se ve como [ApiException].
class ApiValidationException extends ApiException {
  ApiValidationException(super.status, Map<String, dynamic> body)
      : errors = body['errors'] is Map ? Map<String, dynamic>.from(body['errors'] as Map) : const {},
        super(code: readString(body, 'code'), message: readString(body, 'message') ?? 'El sistema no pudo responder.');

  final Map<String, dynamic> errors; // campo -> mensajes
}
