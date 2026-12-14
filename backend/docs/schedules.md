# Programación de encendido/apagado de la sala

> Estado: **implementado** (backend). Primera pieza de la programación
> general prevista en la sección 13 de `contexto.md`: encendido y
> apagado de **todas las estaciones** del inventario.

## Qué es

Una programación única de sala (`room_schedule`, una fila) define a
qué hora local se enciende y se apaga toda la sala y en qué días de la
semana. La ejecución reutiliza el Control Maestro
(`POST /api/room/power`): el mismo abanico con concurrencia acotada
sobre el inventario completo (`app/power/executor.py`: WebSocket por
capability, ADB, Samsung MDC, Wake-on-LAN).

El disparo lo hace un loop asyncio dentro del proceso del backend
(mismo patrón que el barrido de offline y el poll de Samsung): sin
brokers externos, sin tareas de Windows, sin Internet.

## Decisiones de diseño (acordadas)

- **Programación única**: una sola fila; PUT reemplaza, PATCH
  modifica (p. ej. alternar `enabled`).
- **Ocurrencias perdidas se saltan**, nunca se recuperan: tras un
  reinicio/caída del backend, cualquier instante ya vencido se
  reprograma desde ahora sin ejecutarse. Preferencia del operador:
  un encendido sorpresa en el arranque es peor que una ocurrencia
  saltada.
- **Historial persistido**: `schedule_runs` registra cada disparo
  (con el informe agregado del job: total/exitosos/fallidos) y cada
  salto por job ocupado. Las corridas programadas ocurren sin nadie
  delante: el fallo silencioso deja de ser invisible.
- **Sin PIN en la ejecución programada**: el PIN del botón maestro es
  el freno contra pulsaciones accidentales de un operador presente;
  la programación se autorizó al configurarla (`schedules.manage`).

## Contrato de API

| Método | Ruta | Permiso | Body |
|---|---|---|---|
| GET | `/api/room/schedule` | `schedules.view` | — |
| PUT | `/api/room/schedule` | `schedules.manage` | `{on_time, off_time, weekdays, enabled?}` |
| PATCH | `/api/room/schedule` | `schedules.manage` | cualquiera de los campos |
| GET | `/api/room/schedule/runs?limit=&offset=` | `schedules.view` | — |

- **GET** responde `null` (200) cuando no hay programación. Si existe:
  `{on_time, off_time, weekdays, enabled, next_on_at, next_off_at,
  created_at, updated_at}`. Los `next_*_at` son UTC; `null` si está
  deshabilitada.
- **PUT** crea o reemplaza. `on_time`/`off_time`: `HH:MM` en hora
  local de la sala (`CAUCE_TIMEZONE`). `weekdays`: números de día de
  Python (0=lunes … 6=domingo), se ordenan y deduplican. Validaciones:
  `on_time != off_time` (400), formatos y rango de días (422).
- **PATCH** parcial; 404 si no existe programación.
- **GET /runs**: `{total, runs}` con la más reciente primero:
  `{id, action: "on"|"off", status: "completed"|"skipped_busy",
  triggered_at, started_at, finished_at, total, succeeded, failed,
  detail, created_at}`.

## Semántica de ocurrencias

- **Estrictamente después de ahora**: al escribir la programación (y
  al reprogramar tras cada disparo), el próximo instante es la primera
  ocurrencia estrictamente futura. Guardar a las 08:00:10 una
  programación de las 08:00 salta al siguiente día permitido (nada de
  disparos sorpresa inmediatos).
- **Reinicio del backend**: el primer tick clasifica cualquier
  instante ya vencido como *perdido mientras el proceso no estaba* y
  lo reprograma. Un instante futuro guardado sigue válido.
- **Job maestro ocupado**: si al disparar hay una orden manual en
  curso (o viceversa), el runner reintenta en los ticks siguientes
  durante `CAUCE_SCHEDULE_BUSY_RETRY_S` (10 min por defecto); agotada
  la ventana registra `skipped_busy` y reprograma.
- **Un solo proceso**: el runner y el inventario de canales WS viven
  en memoria del proceso; uvicorn debe correr con **1 worker** (ya
  requerido por el canal WS). Con más de un worker habría disparos
  duplicados.
- **Solapamientos**: no se validan (encender lo ya encendido es
  inofensivo); `on_time == off_time` sí se rechaza.

## Cómo funciona

1. `ScheduleService` (PUT/PATCH) persiste y recalcula
   `next_on_at`/`next_off_at` en UTC desde ahora.
2. `ScheduleRunner` (loop arrancado en el lifespan) hace tick cada
   `CAUCE_SCHEDULE_TICK_S` s: lee la fila, y por cada instante vencido
   dispara `RoomMasterService.start_system_power` (mismo `_launch`
   que el endpoint manual, sin verificación de PIN), espera el job
   (acotado por `CAUCE_ROOM_MASTER_TIMEOUT_S`), registra la corrida y
   reprograma.
3. El job maestro resultante es visible también en
   `GET /api/room/power` (mismo singleton): la última corrida
   programada aparece allí como "último job".
4. El estado autoritativo de cada pantalla sigue siendo su heartbeat;
   la programación es el cuándo, no un estado.

## Configuración (env vars)

| Variable | Default | Uso |
|---|---|---|
| `CAUCE_TIMEZONE` | `America/Bogota` | Zona IANA en la que se interpretan `on_time`/`off_time` (requiere `tzdata`, ya en requirements; sin DST desde 1994) |
| `CAUCE_SCHEDULE_TICK_S` | `30.0` | Frecuencia de revisión del runner |
| `CAUCE_SCHEDULE_BUSY_RETRY_S` | `600.0` | Ventana de reintento ante job maestro ocupado |

## Archivos involucrados

```
app/models/schedule.py                  RoomSchedule (fila única) + ScheduleRun
alembic/versions/2026_12_11_0013_room_schedule.py
app/repositories/schedule_repository.py
app/services/schedule_service.py       CRUD + next_occurrence (matemática de ocurrencias)
app/services/schedule_runner.py        tick/disparo/reintentos (loop asyncio)
app/services/room_master_service.py     start_system_power (mismo abanico, sin PIN)
app/schemas/schedule.py
app/api/routes/schedule.py
app/core/tasks.py                      room_schedule_loop (registrado en main.py lifespan)
tests/test_schedule_service.py         matemática de próximas ocurrencias
tests/test_schedule_runner.py           ticks: disparo, pérdida tras reinicio, busy
tests/api/test_schedules.py            superficie HTTP completa
```

## Próximas etapas (fuera de alcance aquí)

- Programaciones por experiencia o por subconjunto de dispositivos
  (el modelo actual es toda la sala).
- Acciones programadas de contenido/reproducción (sección 13 de
  `contexto.md`).
- Retención/limpieza del historial `schedule_runs` (crece ~2-3
  filas/día; sin política por ahora).
