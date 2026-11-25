// Control de energía del kiosk en Windows (lado nativo del runner).
//
// Implementa el mismo modelo que tablets y TVs, sin SSH ni tareas
// programadas: el servidor envía `power.command` por el WebSocket de
// playback y aquí se ejecuta.
//
//   cauce.power/power:
//     - wakeScreen: enciende el monitor (SC_MONITORPOWER -1 + nudge de
//       input, porque algunos drivers ignoran el -1) y devuelve el
//       foco al kiosk. Idempotente: con la pantalla ya encendida es
//       éxito.
//     - enterStandby: apaga el MONITOR (SC_MONITORPOWER 2). La app
//       sigue corriendo: heartbeats y WebSocket vivos, el servidor
//       ve "idle". Sin permisos de administrador.
//     - getPowerCapabilities: Windows siempre puede encender y
//       apagar el monitor => can_wake/can_standby true.
//     - request* (Device Admin, batería, notificaciones): no aplican
//       en escritorio; ya están "satisfechos".
//   cauce_stream/device:
//     - isInteractive: estado real del monitor (notificaciones de
//       GUID_CONSOLE_DISPLAY_STATE), la fuente del device_state del
//       heartbeat. Adiós al .totem_state del flujo SSH.
//     - reorderKioskToFront: trae el kiosk al frente al encender.

#include "cauce_power.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <atomic>
#include <memory>

namespace cauce_power {
namespace {

constexpr char kPowerChannelName[] = "cauce.power/power";
constexpr char kDeviceChannelName[] = "cauce_stream/device";

// GUID_CONSOLE_DISPLAY_STATE (Win8+): notifica transiciones del
// monitor (apagado/encendido/dim).
constexpr GUID kConsoleDisplayStateGuid = {
    0x6fe69556, 0x704a, 0x47a0,
    {0xb7, 0x16, 0x3c, 0xd6, 0x8b, 0x8d, 0x0f, 0xf9}};

// Estado del monitor según las notificaciones del sistema. Arranca
// en encendido: las notificaciones solo llegan en transiciones.
std::atomic<bool> g_display_on{true};

HWND g_window = nullptr;

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
    g_power_channel;
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
    g_device_channel;

// SC_MONITORPOWER (lParam de WM_SYSCOMMAND): -1 enciende, 2 apaga.
// PostMessage a todas las ventanas de nivel superior del escritorio;
// apagar/encender el monitor no requiere permisos de administrador.
bool PostMonitorPower(const LPARAM action) {
  return PostMessage(HWND_BROADCAST, WM_SYSCOMMAND, SC_MONITORPOWER,
                     action) != 0;
}

// Micromovimiento de ratón (vuelta inmediata al sitio): el despertar
// de monitor más confiable; algunos drivers ignoran SC_MONITORPOWER
// con lParam -1 cuando el monitor lleva tiempo apagado.
void WakeMonitorWithInput() {
  INPUT input = {};
  input.type = INPUT_MOUSE;
  input.mi.dx = 1;
  input.mi.dy = 0;
  input.mi.dwFlags = MOUSEEVENTF_MOVE;
  SendInput(1, &input, sizeof(INPUT));
  input.mi.dx = -1;
  SendInput(1, &input, sizeof(INPUT));
}

// ENCENDER (action "on"). Devuelve true si se aplicó.
bool WakeScreen() {
  PostMonitorPower(static_cast<LPARAM>(-1));
  WakeMonitorWithInput();
  // Resetea los contadores de inactividad de pantalla de este proceso.
  SetThreadExecutionState(ES_DISPLAY_REQUIRED);
  if (g_window != nullptr) {
    ShowWindow(g_window, SW_SHOW);
    SetForegroundWindow(g_window);
  }
  // Se asume encendido; la notificación del sistema lo corrige si el
  // monitor no despertó.
  g_display_on = true;
  return true;
}

// APAGAR (action "off"). Devuelve true si se aplicó.
bool EnterStandby() {
  const bool posted = PostMonitorPower(2);
  g_display_on = false;
  return posted;
}

flutter::EncodableValue CapsMap() {
  return flutter::EncodableValue(flutter::EncodableMap{
      {flutter::EncodableValue("can_wake"), flutter::EncodableValue(true)},
      {flutter::EncodableValue("can_standby"),
       flutter::EncodableValue(true)},
      // No existe el aprovisionamiento Android en escritorio: el
      // control del monitor funciona sin ninguna de ambas cosas.
      {flutter::EncodableValue("device_owner"),
       flutter::EncodableValue(false)},
      {flutter::EncodableValue("admin_active"), flutter::EncodableValue(true)},
  });
}

void HandlePowerCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (method == "wakeScreen") {
    result->Success(flutter::EncodableValue(WakeScreen()));
  } else if (method == "enterStandby") {
    result->Success(flutter::EncodableValue(EnterStandby()));
  } else if (method == "getPowerCapabilities") {
    result->Success(CapsMap());
  } else if (method == "requestDeviceAdmin" ||
             method == "requestIgnoreBatteryOptimizations" ||
             method == "requestNotifications") {
    // Diálogos de aprovisionamiento Android: en escritorio ya están
    // satisfechos (nada que pedirle al usuario).
    result->Success(flutter::EncodableValue(true));
  } else {
    result->NotImplemented();
  }
}

void HandleDeviceCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  if (method == "isInteractive") {
    result->Success(flutter::EncodableValue(g_display_on.load()));
  } else if (method == "reorderKioskToFront") {
    if (g_window != nullptr) {
      ShowWindow(g_window, SW_SHOW);
      SetForegroundWindow(g_window);
    }
    result->Success(flutter::EncodableValue(true));
  } else {
    result->NotImplemented();
  }
}

}  // namespace

void Initialize(HWND hwnd) {
  g_window = hwnd;
  // Estado real del monitor (la fuente de `isInteractive`): las
  // transiciones llegan como WM_POWERBROADCAST a MessageHandler.
  RegisterPowerSettingNotification(hwnd, &kConsoleDisplayStateGuid,
                                   DEVICE_NOTIFY_WINDOW_HANDLE);
  // El kiosk vive con el monitor apagado (heartbeats debe seguir
  // llegando): evita que Windows suspenda el sistema completo
  // mientras la app corre. El monitor SÍ puede apagarse (no pedimos
  // ES_DISPLAY_REQUIRED continuo).
  SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED);
}

void RegisterChannels(flutter::BinaryMessenger* messenger) {
  g_power_channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kPowerChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  g_power_channel->SetMethodCallHandler(HandlePowerCall);
  g_device_channel =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kDeviceChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  g_device_channel->SetMethodCallHandler(HandleDeviceCall);
}

void OnPowerBroadcast(WPARAM wparam, LPARAM lparam) {
  if (wparam != PBT_POWERSETTINGCHANGE) {
    return;
  }
  const auto* setting =
      reinterpret_cast<const POWERBROADCAST_SETTING*>(lparam);
  if (setting == nullptr ||
      !IsEqualGUID(setting->PowerSetting, kConsoleDisplayStateGuid)) {
    return;
  }
  // Data[0]: 0 apagado, 1 encendido, 2 dim (sigue mostrando
  // contenido): cualquier valor distinto de cero es interactivo.
  g_display_on = setting->Data[0] != 0;
}

}  // namespace cauce_power
