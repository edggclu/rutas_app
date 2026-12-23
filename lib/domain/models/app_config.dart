/// A qué servidor se conecta la app. Se elige al compilar:
///
///     flutter build apk --dart-define=API_URL=https://servidor
///
/// Sin `API_URL` la app corre como demostración, con los datos de `assets/mock`.
class AppConfig {
  const AppConfig._(this._root);

  /// Lo que se dio al compilar.
  factory AppConfig.fromEnvironment() => AppConfig.parse(const String.fromEnvironment('API_URL'));

  /// Lanza [ArgumentError] si la dirección no sirve. Sin https solo acepta una computadora de la
  /// red local: por esa conexión viajan la contraseña y los datos de los clientes.
  factory AppConfig.parse(String url) {
    final text = url.trim();
    if (text.isEmpty) return const AppConfig._(null);
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty || !(uri.isScheme('https') || (uri.isScheme('http') && _isLocal(uri.host)))) {
      throw ArgumentError.value(url, 'API_URL', 'Usa una dirección con https://');
    }
    return AppConfig._(uri);
  }

  final Uri? _root;

  /// Datos de prueba, sin servidor.
  bool get isDemo => _root == null;

  /// Una ruta de la API (`/api/v1/...`). null en la demostración.
  Uri? api(String path, [Map<String, String>? query]) => _resolve('api/v1/$path', query);

  /// Una página de la web. null en la demostración.
  Uri? web(String path) => _resolve(path, null);

  Uri? _resolve(String path, Map<String, String>? query) {
    final root = _root;
    if (root == null) return null;
    final base = root.path.endsWith('/') ? root.path.substring(0, root.path.length - 1) : root.path;
    return root.replace(path: '$base/$path', queryParameters: query);
  }

  static bool _isLocal(String host) =>
      host == 'localhost' ||
      host.startsWith('127.') ||
      host.startsWith('10.') ||
      host.startsWith('192.168.') ||
      RegExp(r'^172\.(1[6-9]|2\d|3[01])\.').hasMatch(host);
}
