import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'app.dart';
import 'controllers/activity_controller.dart';
import 'controllers/connectivity_controller.dart';
import 'controllers/devices_controller.dart';
import 'controllers/disconnect_alerts_controller.dart';
import 'controllers/media_library_controller.dart';
import 'controllers/room_controller.dart';
import 'controllers/schedule_controller.dart';
import 'controllers/users_controller.dart';
import 'core/config/api_config.dart';
import 'core/disconnect/disconnect_notifier.dart';
import 'core/network/api_client.dart';
import 'core/settings/disconnect_alerts_settings.dart';
import 'core/theme/cauce_theme.dart';
import 'services/activity_service.dart';
import 'services/assignment_service.dart';
import 'services/auth_service.dart';
import 'services/connectivity_service.dart';
import 'services/device_service.dart';
import 'services/media_service.dart';
import 'services/role_service.dart';
import 'services/room_service.dart';
import 'services/thumbnail_service.dart';
import 'services/user_service.dart';
import 'session/server_directory.dart';
import 'session/session_controller.dart';
import 'session/token_storage.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Directorio de servidores (pares Nombre -> IP del MISMO backend):
  // persistido solo en este dispositivo. load() aplica la URL activa
  // (o siembra 'Local sala' + 'Tailscale' en el primer arranque) al
  // override de ApiConfig antes de crear el cliente HTTP; desde la
  // pastilla del login se puede conmutar sin reiniciar la app.
  final servers = ServerDirectory();
  await servers.load();

  final apiClient = ApiClient(baseUrl: ApiConfig.apiBaseUrl);
  final session = SessionController(
    storage: TokenStorage(),
    authService: AuthService(client: apiClient),
    userService: UserService(client: apiClient),
    apiClient: apiClient,
  );
  final devices = DevicesController(
    service: DeviceService(client: apiClient),
    assignmentService: AssignmentService(client: apiClient),
  );
  final mediaService = MediaService(client: apiClient);
  final mediaLibrary = MediaLibraryController(
    service: mediaService,
    thumbnails: ThumbnailService(service: mediaService),
  );

  // Encendido/apagado maestro de la sala: endpoint TEMPORAL
  // (backend/docs/room_power_temporal.md), aislado de DeviceService.
  final roomService = RoomService(client: apiClient);
  final room = RoomController(service: roomService);

  // Programacion de encendido/apagado de la sala (horario y dias):
  // comparte el dominio /room con el control maestro.
  final schedule = ScheduleController(service: roomService);

  // Administracion de personal (pestana Usuarios): usuarios y roles.
  final users = UsersController(
    service: UserService(client: apiClient),
    roleService: RoleService(client: apiClient),
  );

  // Registro de actividad de la sala (pestana Actividad): eventos de
  // pantallas y contenido con filtros y paginacion.
  final activity = ActivityController(
    service: ActivityService(client: apiClient),
  );

  // Indicador LAN: sondeo del endpoint de salud del servidor activo
  // (local o Tailscale, segun ApiConfig).
  final connectivity = ConnectivityController(service: ConnectivityService());

  // Alertas de Desconexion (perfil): ajuste por dispositivo,
  // notificaciones locales y servicio en primer plano de Android
  // que sigue sondeando con la app en segundo plano.
  final disconnectAlerts = DisconnectAlertsController(
    settings: DisconnectAlertsSettings(),
    notifier: DisconnectNotifier(),
  );
  await disconnectAlerts.bootstrap();

  // Conmutacion en runtime: al activar otro par del directorio, el
  // cliente compartido se redirige y la pastilla re-sondea el
  // destino nuevo al instante. El servicio de alertas tambien se
  // reinicia: capturo la URL al arrancar y sondearia el servidor
  // equivocado.
  servers.onActiveChanged = () {
    apiClient.setBaseUrl(ApiConfig.apiBaseUrl);
    connectivity.refresh();
    disconnectAlerts.restartForServerChange();
  };

  // Recarga del perfil al volver la red: si la carga inicial
  // coincidio con una caida, el rol quedaba desconocido y la UI
  // ocultaba funciones de administrador para siempre (el sondeo
  // notifica solo en CAMBIO de estado, asi que esto dispara en la
  // transicion hacia `active`).
  connectivity.addListener(() {
    if (connectivity.status == LanStatus.active) {
      session.reloadProfileOnReconnect();
    }
  });

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: session),
        ChangeNotifierProvider.value(value: devices),
        ChangeNotifierProvider.value(value: mediaLibrary),
        ChangeNotifierProvider.value(value: connectivity),
        ChangeNotifierProvider.value(value: disconnectAlerts),
        ChangeNotifierProvider.value(value: room),
        ChangeNotifierProvider.value(value: schedule),
        ChangeNotifierProvider.value(value: users),
        ChangeNotifierProvider.value(value: activity),
        ChangeNotifierProvider.value(value: servers),
      ],
      child: const CauceApp(),
    ),
  );
}

/// Aplicacion CauceStream.
class CauceApp extends StatelessWidget {
  const CauceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CauceStream',
      debugShowCheckedModeBanner: false,
      theme: CauceTheme.light,
      home: const SessionGate(),
    );
  }
}
