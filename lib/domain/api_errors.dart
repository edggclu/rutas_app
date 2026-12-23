/// No hubo respuesta del servidor: sin señal, tiempo agotado o una red que pide aceptar condiciones.
class NoConnectionException implements Exception {
  const NoConnectionException();
}

/// El texto de un error para mostrárselo a la persona. [fallback] es para lo que no viene del servidor.
String errorText(Object error, {required String fallback}) => switch (error) {
      NoConnectionException() => 'Sin señal. Revisa tu conexión e intenta de nuevo.',
      ApiException(:final message) => message,
      _ => fallback,
    };

/// El servidor respondió con un error. [message] ya viene en español y se le puede mostrar a la persona.
class ApiException implements Exception {
  const ApiException(this.status, {this.code, this.message = 'El sistema no pudo responder.'});

  final int status;
  final String? code; // 'not_your_visit', 'weak_password'...
  final String message;

  /// Se arregla solo: hay que esperar y volver a intentar (muchas peticiones o falla del servidor).
  bool get isTemporary => status == 429 || status >= 500;

  @override
  String toString() => 'ApiException($status, $code, $message)';
}
