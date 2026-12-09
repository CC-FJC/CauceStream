/// Notificaciones locales de desconexion (solo Android).
///
/// Canal propio de importancia alta (con sonido) para que el
/// aviso se note; en Windows y web el motor es un no-op
/// silencioso: la seccion de alertas del perfil no se muestra
/// alli.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class DisconnectNotifier {
  DisconnectNotifier({FlutterLocalNotificationsPlugin? plugin})
    : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;

  static const _channelId = 'cauce_disconnections';

  /// true cuando la plataforma puede notificar (Android nativo).
  bool get supported => !kIsWeb && Platform.isAndroid;

  bool _initialized = false;

  Future<void> initialize() async {
    if (!supported || _initialized) return;
    await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
      ),
    );
    _initialized = true;
  }

  /// Pide POST_NOTIFICATIONS (Android 13+); en versiones
  /// anteriores, o con el permiso ya concedido, no hace falta y
  /// devuelve true.
  Future<bool> requestPermission() async {
    if (!supported) return false;
    await initialize();
    final android = _plugin.resolvePlatformSpecificImplementation<
      AndroidFlutterLocalNotificationsPlugin
    >();
    final granted = await android?.requestNotificationsPermission();
    return granted ?? true;
  }

  /// Avisa que [deviceName] se desconecto. El id por dispositivo
  /// hace que una nueva caida del mismo equipo reemplace su
  /// notificacion anterior en vez de apilar copias.
  Future<void> notifyDisconnected({
    required int deviceId,
    required String deviceName,
  }) async {
    if (!supported) return;
    await initialize();
    await _plugin.show(
      id: deviceId,
      title: 'Dispositivo desconectado',
      body: '$deviceName se desconecto',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          _channelId,
          'Desconexiones',
          channelDescription:
              'Avisos de dispositivos de la sala que se desconectan',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
    );
  }
}
