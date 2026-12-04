# Control Maestro de Sala — encendido/apagado real

> Estado: **definitivo**. Reemplaza la implementación temporal que
> disparaba las tareas programadas de Windows `Cauce_ON`/`Cauce_OFF`
> vía PowerShell (ver git history: `room_power_temporal.md`).

## Qué es

La orden maestra enciende o apaga **todos los dispositivos del
inventario** ejecutando, en paralelo con concurrencia acotada, el mismo
camino de control que el endpoint individual
`POST /api/devices/{uid}/power`: preferencia de WebSocket por
capability reportada en el heartbeat, rescate con el controlador
nativo del tipo (ADB, Samsung MDC, Wake-on-LAN) y fallback WebSocket.
El camino común vive en `app/power/executor.py`; los errores que en el
endpoint individual son 409/504 (`no_channel`/`timeout`) aquí son
resultados fallidos del informe agregado.

La orden exige **el PIN del operador** (verificado contra su cuenta):
es el freno contra pulsaciones accidentales del botón maestro, no un
permiso — el permiso `devices.control` lo exige el endpoint aparte.

## Contrato de API

| Método | Ruta | Permiso | Body | Respuesta |
|---|---|---|---|---|
| POST | `/api/room/power` | `devices.control` | `{action, pin}` | 202 `{job_id, action, total}` |
| GET | `/api/room/power` | `devices.control` | — | 200 progreso del job |

- Body del POST: `{"action": "on"|"off", "pin": "NNNN"}`. PIN
  incorrecto → 400; ya hay un job corriendo → 409.
- El 202 significa "job lanzado", no "sala encendida": cada
  dispositivo tarda (ADB, WOL, esperas de arranque) y el resultado por
  equipo se consulta con el GET.
- GET: `{state: none|running|completed, action, job_id, total,
  succeeded, failed, results: [{device_uid, name, method, executed,
  success, detail}], started_at, finished_at}`. Los resultados se
  llenan en el orden del inventario conforme terminan.
- El job vive **en memoria** (singleton): no hay historial en la BD y
  tras un reinicio del backend el GET vuelve a `state=none`.

## Cómo funciona

1. La ruta lista el inventario (`DeviceService.list_devices`) y llama
   a `RoomMasterService.start_power`, que verifica el PIN del actor
   (`verify_password` contra `password_hash`), crea el job y dispara
   `asyncio.create_task` (la respuesta no espera).
2. El job ejecuta el abanico con un `Semaphore` de
   `CAUCE_ROOM_MASTER_CONCURRENCY` dispositivos a la vez y un deadline
   global de `CAUCE_ROOM_MASTER_TIMEOUT_S`; los dispositivos que no
   llegan a correr dentro del plazo quedan como fallo `deadline` (no
   desaparecen del informe).
3. Timeout por dispositivo: el ya existente
   `CAUCE_POWER_TOTAL_TIMEOUT_S` (dentro del executor compartido).
4. Emparejamiento oportunista Samsung: si una TV concede un token
   durante la orden, el job lo persiste con su propia sesión de BD
   (vive fuera del ciclo de vida de la petición).
5. El estado autoritativo de cada pantalla sigue siendo el heartbeat
   (`device_state`); este job es solo el informe de la orden.

## Configuración (env vars, ver `app/core/config.py`)

| Variable | Default | Uso |
|---|---|---|
| `CAUCE_ROOM_MASTER_TIMEOUT_S` | `150.0` | Deadline global del abanico |
| `CAUCE_ROOM_MASTER_CONCURRENCY` | `4` | Dispositivos simultáneos |

## Archivos involucrados

```
app/power/executor.py               camino común de ejecución (compartido con /devices/{uid}/power)
app/schemas/room.py                 RoomPowerRequest (action+pin) / RoomPowerAccepted / RoomPowerStatus
app/services/room_master_service.py lógica del job (singleton en memoria, fan-out)
app/api/routes/room.py              solo HTTP (POST 202 / GET progreso)
app/api/deps.py                     get_room_master_service
tests/api/test_room.py              autorización, informe, fallos parciales, deadline
```

## Tareas programadas de Windows

Las tareas `Cauce_ON`/`Cauce_OFF` y los `.bat` de
`D:\Syncthing\CAUCE\Control` ya no son invocadas por el backend.
**Deshabilitarlas a mano en el Programador de Tareas del servidor** si
nadie más las usa; no hay dependencia de código sobre ellas.
