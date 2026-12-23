/// El servidor respondió 401: el token venció o ya no sirve. La cola local no se borra.
class SessionExpiredException implements Exception {
  const SessionExpiredException();
}

/// Después de que expiró la sesión, alguien entró con otra cuenta. Las acciones sin enviar
/// son de [expectedName] y no deben mandarse con otro usuario.
class WrongAccountException implements Exception {
  const WrongAccountException(this.expectedName);

  final String expectedName;
}

/// Al cambiar la contraseña, la actual que se escribió no es la correcta (el servidor responde 422).
class WrongPasswordException implements Exception {
  const WrongPasswordException();
}

/// El código para recuperar la contraseña no es el correcto o ya venció (el servidor responde 422).
class InvalidResetCodeException implements Exception {
  const InvalidResetCodeException();
}

/// El recurso ya cambió desde que se mostró (el servidor responde 409): por ejemplo, otra persona
/// ya programó ese trabajo o la visita ya empezó. Hay que volver a pedir la lista.
class ConflictException implements Exception {
  const ConflictException();
}

/// El correo o la contraseña no son correctos, o la cuenta no puede entrar. [message] viene del servidor.
class InvalidLoginException implements Exception {
  const InvalidLoginException(this.message);

  final String message;
}

/// La cuenta tiene verificación en dos pasos: falta el código o el que se escribió no es correcto.
class LoginCodeRequiredException implements Exception {
  const LoginCodeRequiredException(this.message);

  final String message;
}

/// La contraseña nueva no cumple lo que pide el servidor. [message] dice qué le falta.
class WeakPasswordException implements Exception {
  const WeakPasswordException(this.message);

  final String message;
}
