import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:window_manager/window_manager.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'config/constants.dart';
import 'screens/auto_playback_screen.dart';
import 'services/cauce_heartbeat_service.dart';
import 'services/device_authorization.dart';
import 'services/device_identity.dart';
import 'services/playback_socket_service.dart';
import 'services/playback_state.dart';
import 'services/power_executor.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await dotenv.load(fileName: '.env');
  _selectVideoBackend();
  // Kiosk de escritorio: con CAUCE_FULLSCREEN=true la ventana arranca a
  // pantalla completa en Windows/Linux/macOS (en tablets/TV la orienta-
  // ción immersive de abajo ya cubre el modo). Un fallo del gestor de
  // ventanas jamás debe tumbar el arranque: se loguea y se continúa.
  await _applyDesktopWindowOptions();
  // Dispositivos con sensor (tablets) rotan solos entre vertical y
  // horizontal: todas las vistas del kiosk se adaptan a la orientación
  // del momento (video/imagen con contain, screensaver con bounds en
  // vivo). Se omite portraitDown (vertical boca abajo): una tablet en
  // soporte no se sostiene invertida; si algún día se monta así, es
  // una línea más. En Android TV no hay sensor y el landscape natural
  // manda; en Windows/Linux la llamada es un no-op.
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  final playbackService = await _startDeviceServices();
  runApp(CauceStreamApp(playbackService: playbackService));
}

/// Selecciona el backend del reproductor de video del kiosk.
///
/// En Linux `video_player` no tiene implementación oficial: fvp (libmdk,
/// decoders VAAPI por hardware) la provee implementando la misma
/// `VideoPlayerPlatform`, de modo que TODO el código de reproducción
/// (`VideoPlayerController`, watchdog, bucle, recuperación) queda intacto.
///
/// El auto-registro de fvp (dartPluginClass, corre antes de `main`) toma
/// TODAS las plataformas, desplazando al ExoPlayer parcheado de las TVs
/// Android y a `video_player_win` del kiosk de Windows. Por eso se llama
/// aquí de forma explícita y acotada:
/// - Linux: fvp se queda como implementación.
/// - Resto: se restaura la implementación previa que fvp desplazó
///   (el propio fvp mantiene la referencia y la devuelve al ver la
///   plataforma fuera de la lista).
void _selectVideoBackend() {
  if (kIsWeb) return;
  fvp.registerWith(
    options: {
      'platforms': Platform.isLinux ? ['linux'] : const <String>[],
    },
  );
  debugPrint(
    '[CAUCE] Backend de video: '
    '${Platform.isLinux ? 'fvp/libmdk' : 'oficial de la plataforma'}',
  );
}

/// Aplica las opciones de ventana del kiosk de escritorio: con
/// `CAUCE_FULLSCREEN=true` la app nace directamente a pantalla completa
/// desde `main` (antes de esperar el primer heartbeat), usando
/// `window_manager`. En Android y web no existe el concepto de ventana:
/// es un no-op. Si el plugin falla (escritorios sin el canal nativo),
/// el arranque continúa en ventana normal.
Future<void> _applyDesktopWindowOptions() async {
  if (kIsWeb ||
      !(Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
    return;
  }
  try {
    await windowManager.ensureInitialized();
    final fullScreen = AppConfig.fullScreen;
    await windowManager.waitUntilReadyToShow(
      WindowOptions(
        title: AppConfig.appName,
        fullScreen: fullScreen,
      ),
      () async {
        await windowManager.show();
        await windowManager.focus();
      },
    );
    debugPrint('[CAUCE] Ventana de escritorio: '
        'fullscreen=${fullScreen ? 'sí' : 'no (CAUCE_FULLSCREEN ausente o false)'}');
  } catch (e) {
    debugPrint('[CAUCE] No se pudo configurar la ventana de escritorio: $e');
  }
}

/// Arranca los servicios globales del protocolo de dispositivos:
/// heartbeat HTTP (conectividad + `current_media`) y WebSocket de
/// playback (asignación vigente). Ambos comparten el [PlaybackState]
/// del medio confirmado en pantalla. Son globales a la app: viven
/// mientras esté abierta, sin importar la navegación.
///
/// Secuencia coordinada por [DeviceAuthorization] (el heartbeat es la
/// única vía de validación; no existe endpoint de consulta de
/// registro):
/// 1. Configuración (.env) e identidad (`device_uid`).
/// 2. [PlaybackState] + estado de autorización (nace `unknown`).
/// 3. [CauceHeartbeatService.start]: el primer heartbeat viaja de
///    inmediato.
/// 4. Se espera su veredicto ([CauceHeartbeatService.firstHeartbeat]):
///    solo una respuesta 200 marca `registered`. 202 (pendiente de
///    registro), 404 (desconocido), 401/422 (configuración inválida)
///    o un servidor inalcanzable dejan el canal WS deshabilitado.
/// 5. [PlaybackSocketService] arranca con esa puerta: sin
///    `registered` no abre conexión y queda a la escucha de
///    transiciones; el heartbeat sigue latiendo y detectará el
///    registro (o la eliminación) del dispositivo más adelante.
///
/// La pantalla funciona igual con o sin registro: sin canal, el
/// contenido persistido llegará en cuanto el registro se confirme;
/// el corazón de la app nunca depende del WebSocket.
Future<PlaybackSocketService?> _startDeviceServices() async {
  final deviceUid = await DeviceIdentity.resolve();
  debugPrint('[CAUCE] device_uid resuelto: "$deviceUid"');

  final serverUrl = AppConfig.cauceServerUrl;
  if (serverUrl == null) {
    debugPrint(
      '[CAUCE] CAUCE_SERVER_URL no está definida: heartbeats y WS '
      'deshabilitados',
    );
    return null;
  }
  if (deviceUid.isEmpty) {
    debugPrint(
      '[CAUCE] No se pudo resolver el nombre del dispositivo: '
      'heartbeats y WS deshabilitados',
    );
    return null;
  }

  final deviceKey = AppConfig.deviceSecret;
  final playbackState = PlaybackState();

  // Estado de autorización compartido: el heartbeat escribe los
  // veredictos del servidor y el canal WS los lee como puerta.
  final authorization = DeviceAuthorization();

  // Diagnóstico de energía al arranque (NO bloqueante: un canal lento o
  // ausente jamás debe retrasar el heartbeat ni el WebSocket).
  final powerExecutor = const MethodChannelPowerExecutor();
  unawaited(_logPowerCapabilities(powerExecutor));
  // Provisionamiento de tablet (diálogos del sistema, una sola vez por
  // instalación): Device Admin para apagar la pantalla por orden
  // remota y exención de optimización de batería para que en espera el
  // cliente siga alcanzable. En TV Owner ya aprovisionada y en
  // plataformas sin canal, es un no-op silencioso.
  unawaited(_ensurePowerProvisioning(powerExecutor));

  // El heartbeat NO lo sustituye el WS: sigue reportando conectividad
  // y el medio realmente en reproducción. Su primer latido es
  // inmediato y su veredicto (el que sea) es lo único que puede
  // autorizar el canal WS.
  final heartbeat = CauceHeartbeatService(
    baseUrl: serverUrl,
    deviceUid: deviceUid,
    deviceKey: deviceKey,
    playbackState: playbackState,
    authorization: authorization,
    resolvePowerCaps: () async {
      // Capacidades reales reportadas cada latido: el servidor prefiere
      // el canal WS para power cuando la app puede ejecutarlo (Device
      // Admin/Owner). Plataformas sin canal nativo → null (sin clave).
      try {
        final caps = await powerExecutor.capabilities();
        return <String, Object?>{
          'can_wake': caps.canWake,
          'can_standby': caps.canStandby,
          'device_owner': caps.deviceOwner,
          'admin_active': caps.adminActive,
        };
      } on PowerExecutorException {
        return null;
      }
    },
  )..start();
  await heartbeat.firstHeartbeat;
  debugPrint(
    '[CAUCE] Veredicto del primer heartbeat: ${authorization.status.name}',
  );

  final playbackService = PlaybackSocketService(
    baseUrl: serverUrl,
    deviceUid: deviceUid,
    deviceKey: deviceKey,
    playbackState: playbackState,
    authorization: authorization,
    powerExecutor: powerExecutor,
  )..start();
  return playbackService;
}

/// Loguea las capacidades de energía del dispositivo (si el box está
/// aprovisionado como Device Owner/Admin y puede apagar pantalla).
/// Corre en segundo plano: nunca bloquea el arranque de los servicios.
Future<void> _logPowerCapabilities(PowerExecutor executor) async {
  try {
    final caps = await executor.capabilities();
    debugPrint(
      '[CAUCE] Capacidades de energía: wake=${caps.canWake} '
      'standby=${caps.canStandby} device_owner=${caps.deviceOwner} '
      'admin_active=${caps.adminActive}',
    );
    if (!caps.canStandby) {
      debugPrint(
        '[CAUCE] Apagar pantalla NO disponible por la app: aprovisionar '
        'como Device Owner (client/docs/device_owner_setup.md)',
      );
    }
  } catch (e) {
    debugPrint('[CAUCE] No se pudieron consultar las capacidades de energía: $e');
  }
}

/// Pide al mediador (una vez por instalación, en diálogos del sistema)
/// los permisos que hacen viable el control de pantalla en tablets
/// sin aprovisionarlas como Device Owner:
/// 1. Notificaciones → One UI cancela ENCENDER en apps sin ellas.
/// 2. Device Admin clásico → `enterStandby` (goToSleep/lockNow).
/// 3. Exención de optimización de batería → en espera el cliente no
///    pierde red ni timers: el servidor puede despertarlo.
/// Ya-provisionado (TV Owner) o sin canal (desktop): no-op. Corre en
/// segundo plano: nunca retrasa heartbeats ni WebSocket.
Future<void> _ensurePowerProvisioning(PowerExecutor executor) async {
  // Solo Android abre diálogos de aprovisionamiento (One UI, Device
  // Admin, batería). En escritorio el canal nativo ya responde listo
  // (Windows controla el monitor sin aprovisionamiento): pedirle los
  // request* solo generaría ruido de log sin efecto real.
  if (!Platform.isAndroid) return;
  try {
    final caps = await executor.capabilities();
    if (caps.deviceOwner) {
      // TV ya aprovisionada como Device Owner: nada que pedir.
      return;
    }
    final notifications = await executor.requestNotifications();
    debugPrint(
      '[CAUCE] Notificaciones ${notifications ? 'habilitadas o '
          'solicitadas' : 'no se pudieron pedir'}: One UI exige '
          'notificaciones activas para ENCENDER la pantalla',
    );
    if (!caps.adminActive) {
      final launched = await executor.requestDeviceAdmin();
      debugPrint(
        '[CAUCE] Device Admin ${launched ? 'pendiente de activar '
            '(diálogo del sistema abierto)': 'no se pudo pedir'}: sin él, '
            'APAGAR PANTALLA quedará denegado en esta tablet',
      );
    }
    final exempt = await executor.requestIgnoreBatteryOptimizations();
    debugPrint(
      '[CAUCE] Exención de optimización de batería '
      '${exempt ? 'activa o solicitada' : 'no se pudo pedir'}: sin ella, '
      'en espera la tablet dejaría de responder al servidor',
    );
  } on PowerExecutorException catch (e) {
    // platformUnsupported (desktop) y derivados: sin canal nativo no
    // hay nada que provisionar en este dispositivo.
    debugPrint('[CAUCE] Provisionamiento de energía no aplica: ${e.code}');
  } catch (e) {
    debugPrint('[CAUCE] No se pudo pedir el provisionamiento de energía: $e');
  }
}

class CauceStreamApp extends StatelessWidget {
  const CauceStreamApp({super.key, this.home, this.playbackService});

  final Widget? home;
  final PlaybackSocketService? playbackService;

  @override
  Widget build(BuildContext context) {
    return MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling),
      child: MaterialApp(
        title: 'CAUCE Stream',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          brightness: Brightness.dark,
          scaffoldBackgroundColor: const Color(0xFF0A1628),
          colorScheme: const ColorScheme.dark(
            primary: Color(0xFF1565C0),
            surface: Color(0xFF0D1D34),
          ),
          useMaterial3: true,
          focusColor: Colors.white,
        ),
        home:
            home ?? AutoPlaybackScreen(playbackService: playbackService),
      ),
    );
  }
}
