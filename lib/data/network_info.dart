import 'package:connectivity_plus/connectivity_plus.dart';

/// Lo que la app necesita saber de la conexión del teléfono.
abstract class NetworkInfo {
  Stream<void> get changes; // cambió la conexión: quizá volvió la señal
  Future<bool> onWifi(); // ¿se pueden subir los videos sin gastar los datos del técnico?
}

class DeviceNetworkInfo implements NetworkInfo {
  final _connectivity = Connectivity();

  @override
  Stream<void> get changes => _connectivity.onConnectivityChanged
      .where((types) => !types.contains(ConnectivityResult.none))
      .handleError((Object _) {}); // si el teléfono no sabe decirlo, quedan los reintentos con espera

  @override
  Future<bool> onWifi() async {
    try {
      final types = await _connectivity.checkConnectivity();
      return types.contains(ConnectivityResult.wifi) || types.contains(ConnectivityResult.ethernet);
    } catch (_) {
      return false;
    }
  }
}
