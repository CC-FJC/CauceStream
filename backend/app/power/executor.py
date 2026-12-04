"""Ejecucion compartida de acciones de encendido/apagado por dispositivo.

Un unico camino para el endpoint individual
(POST /api/devices/{uid}/power) y para el Control Maestro de Sala
(POST /api/room/power): preferencia de WebSocket por capability reportada
en el heartbeat, rescate con el controlador nativo si el WS no entrega,
espera acotada del canal caido y timeout por dispositivo.

Los llamadores solo mapean [PowerExecution] a su contrato: el endpoint
individual eleva `no_channel`/`timeout` a 409/504; el maestro los
convierte en resultados fallidos del informe agregado.
"""

from __future__ import annotations

import asyncio
from dataclasses import dataclass, replace
from typing import Literal

from app.core.config import get_settings
from app.models.device import Device
from app.power.base import DevicePowerController, PowerControllerRegistry, PowerResult
from app.power.websocket import WebSocketPowerController
from app.core.ws import connection_manager

Action = Literal["on", "off"]


@dataclass(frozen=True)
class PowerExecution:
    """Resultado de ejecutar una accion sobre un dispositivo.

    - `result`: salida del controlador; None cuando la accion no pudo
      ejecutarse (sin canal vivo o timeout), con `error` indicando por que.
    - `error`: `"no_channel"` (fallback WS sin canal tras la espera) o
      `"timeout"` (deadline por dispositivo agotado).
    - `command_id`/`delivered`: solo con entrega WebSocket.
    - `granted_token`: token de pairing Samsung aceptado en pantalla
      durante la ejecucion (emparejamiento oportunista); los llamadores
      deciden si lo persisten.
    """

    result: PowerResult | None
    error: Literal["no_channel", "timeout"] | None = None
    command_id: str | None = None
    delivered: bool = False
    granted_token: str | None = None


def _pick_controller(
    device: Device,
    action: Action,
    registry: PowerControllerRegistry,
) -> tuple[DevicePowerController, DevicePowerController | None, WebSocketPowerController | None]:
    """Controlador a usar y rescate nativo.

    Preferencia WS por capacidad: un dispositivo con controlador nativo
    de servidor (p. ej. ADB en google_tv) cuya app reporto en su
    heartbeat (payload.power_caps) poder ejecutar esta accion (Device
    Admin/Owner activo) prefiere su canal WebSocket vivo: no depende del
    paring/puerto ADB y el propio cliente confirma la ejecucion. El
    controlador nativo queda como rescate dentro de la misma ejecucion
    si el WS no entrega.
    """
    controller = registry.for_device(device)
    rescue: DevicePowerController | None = None
    ws_controller: WebSocketPowerController | None = None
    action_capability = "can_standby" if action == "off" else "can_wake"
    reported_caps = (device.payload or {}).get("power_caps")
    if (
        not controller.requires_live_channel
        and isinstance(reported_caps, dict)
        and reported_caps.get(action_capability) is True
        and connection_manager.has(device.device_uid)
    ):
        ws_controller = WebSocketPowerController()
        rescue = controller
        controller = ws_controller
    return controller, rescue, ws_controller


async def execute_power_action(
    device: Device,
    action: Action,
    registry: PowerControllerRegistry,
) -> PowerExecution:
    """Ejecuta `on`/`off` sobre un dispositivo con el camino comun.

    Nunca lanza por motivos de negocio: los fallos llegan en el
    `PowerExecution` (error o result.success=False). Devuelve siempre
    un resultado mapeable por ambos endpoints.
    """
    settings = get_settings()
    controller, rescue, ws_controller = _pick_controller(device, action, registry)

    if controller.requires_live_channel and not connection_manager.has(device.device_uid):
        # El canal caido suele ser una ventana pasajera (el cliente
        # reconecta solo en segundos tras un fallo de red). Esperamos
        # acotadamente a que vuelva antes de declarar el fallo: un blip
        # no debe traducirse en "no funciona".
        channel_back = await connection_manager.wait_for_connection(
            device.device_uid, timeout=settings.CAUCE_POWER_CHANNEL_WAIT_S
        )
        if not channel_back:
            return PowerExecution(
                result=None,
                error="no_channel",
            )

    try:
        result = await asyncio.wait_for(
            controller.turn_on(device) if action == "on" else controller.turn_off(device),
            timeout=settings.CAUCE_POWER_TOTAL_TIMEOUT_S,
        )
    except asyncio.TimeoutError:
        return PowerExecution(
            result=None,
            error="timeout",
        )

    # Rescate: la preferencia WS no entrego (canal roto a mitad de la
    # ejecucion). Se intenta el controlador nativo del tipo y se reporta
    # el resultado del rescate con el contexto de ambos intentos.
    if ws_controller is not None and not result.success and rescue is not None:
        rescue_result = await asyncio.wait_for(
            rescue.turn_on(device) if action == "on" else rescue.turn_off(device),
            timeout=settings.CAUCE_POWER_TOTAL_TIMEOUT_S,
        )
        result = replace(
            rescue_result,
            detail=(
                f"WS no entrego ({result.detail}); "
                f"rescate {rescue_result.method}: {rescue_result.detail}"
            ),
        )
        ws_controller = None

    # command_id/delivered solo tienen sentido con entrega WebSocket.
    command_id: str | None = None
    delivered = False
    ws_used = ws_controller or (
        controller if isinstance(controller, WebSocketPowerController) else None
    )
    if ws_used is not None and result.method == ws_used.method:
        command_id = ws_used.last_command_id
        delivered = result.success

    # Emparejamiento oportunista Samsung: si el comando abrio el dialogo
    # en pantalla (TV sin token guardado) y alguien lo acepto, el evento
    # de conexion trajo un token NUEVO. Se expone para que el llamador lo
    # persista: esa aceptacion no debe perderse.
    granted = getattr(controller, "last_granted_token", None)
    if not (isinstance(granted, str) and granted):
        granted = None

    return PowerExecution(
        result=result,
        command_id=command_id,
        delivered=delivered,
        granted_token=granted,
    )
