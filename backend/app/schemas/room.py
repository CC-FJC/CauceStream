"""Esquemas del Control Maestro de Sala (encendido/apagado de todos los
dispositivos, verificando el PIN del operador).

Contrato definitivo (reemplaza al temporal de tareas programadas de
Windows; ver `backend/docs/room_master.md`):
- POST /api/room/power  {action, pin} -> 202 {job_id, action, total}
- GET  /api/room/power -> progreso del job en memoria.
"""

from datetime import datetime
from typing import Literal

from pydantic import BaseModel

from app.schemas.common import Pin

PowerAction = Literal["on", "off"]


class RoomPowerRequest(BaseModel):
    """Orden maestra de encendido o apagado de toda la sala.

    El PIN del operador se verifica contra su cuenta: es el freno
    contra pulsaciones accidentales del boton maestro, no un permiso
    (el permiso `devices.control` lo exige el endpoint).
    """

    action: PowerAction
    pin: Pin


class RoomPowerAccepted(BaseModel):
    """La orden fue aceptada y el job corre en segundo plano.

    El 202 NO significa que la sala este encendida/apagada: el progreso
    y el resultado por dispositivo se consultan con GET /room/power.
    """

    job_id: str
    action: PowerAction
    total: int


class MasterDeviceResult(BaseModel):
    """Resultado de la accion sobre un dispositivo del inventario."""

    device_uid: str
    name: str
    # Controlador que corrio ("adb", "websocket", ...) o la causa del
    # fallo de ejecucion ("no_channel", "timeout").
    method: str
    executed: bool
    success: bool
    detail: str


class RoomPowerStatus(BaseModel):
    """Progreso del job maestro en curso o del ultimo terminado.

    - `state`: "none" (nunca ha corrido), "running" o "completed".
    - `results`: se va llenando conforme cada dispositivo termina.
    - El estado autoritativo de cada pantalla sigue llegando por los
      heartbeats; este job es solo el informe de la orden maestra.
    """

    state: Literal["none", "running", "completed"]
    action: PowerAction | None = None
    job_id: str | None = None
    total: int = 0
    succeeded: int = 0
    failed: int = 0
    results: list[MasterDeviceResult] = []
    started_at: datetime | None = None
    finished_at: datetime | None = None
