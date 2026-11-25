#ifndef RUNNER_CAUCE_POWER_H_
#define RUNNER_CAUCE_POWER_H_

#include <flutter/binary_messenger.h>

#include <windows.h>

// Control de energía del kiosk en Windows: el equivalente del
// MainActivity.kt de Android para los canales `cauce.power/power` y
// `cauce_stream/device` (power/isInteractive), nativo del runner.
namespace cauce_power {

// Prepara el control de energía para la ventana del kiosk:
// suscribe las notificaciones de estado del monitor y evita que
// Windows suspenda el sistema completo (los heartbeats viven aunque
// la pantalla esté apagada). Llamar una vez desde OnCreate.
void Initialize(HWND hwnd);

// Registra los handlers de los method channels de energía y
// dispositivo. Llamar tras RegisterPlugins con el messenger del
// engine; los canales viven tanto como la ventana (miembros
// estáticos del módulo, como el propio runner).
void RegisterChannels(flutter::BinaryMessenger* messenger);

// Procesa WM_POWERBROADCAST: actualiza el estado interno del
// monitor con GUID_CONSOLE_DISPLAY_STATE (la fuente nativa de
// `isInteractive`, sin memoria de archivos como el tótem SSH).
void OnPowerBroadcast(WPARAM wparam, LPARAM lparam);

}  // namespace cauce_power

#endif  // RUNNER_CAUCE_POWER_H_
