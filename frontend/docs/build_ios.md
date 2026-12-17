# Build iOS de CauceStream (frontend de administración)

Estado del soporte iOS: la carpeta `ios/` ya está generada y configurada
(bundle id, iconos, ATS). **La compilación del `.ipa` solo puede hacerse
en macOS con Xcode**; Windows no puede producir binarios iOS. Esta guía
es para quien tenga un Mac del equipo.

## Lo que ya quedó configurado

- Carpeta `ios/` generada con `flutter create --platforms=ios`
  (template Swift Package Manager, sin CocoaPods).
- Bundle ID: `edu.ccfjc.cauceStream` (iOS no acepta el guion bajo del
  `edu.ccfjc.cauce_stream` de Android).
- Nombre visible: `CauceStream` (igual que el label de Android).
- Iconos de la app generados desde `assets/icons/app_icon.png` con
  `flutter_launcher_icons` (canal alfa aplanado; App Store Connect
  rechaza iconos con alfa): `ios/Runner/Assets.xcassets/AppIcon.appiconset`.
- `NSAppTransportSecurity/NSAllowsArbitraryLoads` en `Info.plist`: el
  backend es HTTP sin TLS tanto en la red local (10.x) como por la ruta
  Tailscale (100.x); equivalente al `usesCleartextTraffic` de Android.
- Deployment target: iOS 13.0.

## Compilar el IPA en el Mac

Requisitos: macOS con Xcode 16+ y Flutter 3.44.x (`flutter doctor` en
verde; la primera vez abrir `ios/Runner.xcworkspace` en Xcode para
aceptar la instalación de componentes).

```sh
cd frontend
flutter pub get
flutter build ipa --release
```

- El `.ipa` queda en `build/ios/ipa/`. `flutter build ipa` abre Xcode
  para elegir el *signing team* (Apple ID de la institución); si no hay
  cuenta Apple Developer, usar `flutter build ios --release
  --no-codesign` y firmar después.
- El `.ipa` firmado se instala con TestFlight/App Store Connect, con
  distribución ad-hoc, o arrastrándolo a un iPhone conectado en Xcode
  (Devices y destinos). Copiar el resultado final a
  `dist/frontend/` (sin comprimir).

## Diferencias de comportamiento esperadas en iOS

- **Servicio en primer plano**: `flutter_foreground_task` mantiene el
  sondeo de desconexiones vivo en Android; iOS no tiene servicios en
  primer plano equivalentes y congela el trabajo en segundo plano. Las
  alertas de desconexión llegarán solo con la app abierta o en primer
  plano. Probar en un device real antes de entregar.
- **Notificaciones locales**: iOS pide permiso la primera vez
  (`POST_NOTIFICATIONS` en Android). Sin permiso no hay alertas.
- El resto (HTTP contra el backend, WebSocket, biblioteca de medios,
  selector de servidor local/Tailscale) es código Dart compartido y no
  requiere cambios.
