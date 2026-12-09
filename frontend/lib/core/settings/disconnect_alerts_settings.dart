/// Ajuste local de las Alertas de Desconexion (perfil).
///
/// Vive en el dispositivo (SharedPreferences), no en la cuenta:
/// al instalar la app en un equipo nuevo arranca DESACTIVADO y el
/// operador decide ahi si quiere avisos push de desconexiones.
library;

import 'package:shared_preferences/shared_preferences.dart';

class DisconnectAlertsSettings {
  static const _enabledKey = 'alerts.disconnect_enabled';

  /// Valor del check: false hasta que el usuario lo active.
  Future<bool> isEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_enabledKey) ?? false;
  }

  Future<void> setEnabled(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_enabledKey, value);
  }
}
