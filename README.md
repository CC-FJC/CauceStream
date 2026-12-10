# CauceStream

Sistema de administración y operación de la **Sala Cauce**, la sala de
experiencias interactivas y audiovisuales del **Centro de Ciencias
Francisco José de Caldas (CCFJC)**, en el Centro Cultural Rogelio
Salmona.

Centraliza la supervisión, configuración y operación de los
dispositivos y experiencias de la sala: pantallas, TVs, equipos
Windows y Linux, tablets, visores VR y otros equipos conectados a la
red local. Está diseñado para operar dentro de la LAN de la sala y
mantener sus funciones esenciales **sin conexión a Internet**.

## Arquitectura

```
          Administración (frontend Flutter)
                    |
                    |  REST + WebSocket
                    v
             Servidor Cauce
             FastAPI · PostgreSQL
                    |
                    |  Red local (LAN)
        +-----------+-----------+
        v           v           v
   Dispositivo  Dispositivo  Dispositivo   (cliente Flutter)
   (heartbeat + WebSocket de playback)
```

El servidor es la fuente central de información: registra
dispositivos, recibe sus heartbeats, determina su estado (activo /
en espera / desconectado) y distribuye el contenido asignado.

## Componentes

El repositorio se organiza en tres proyectos independientes, **cada
uno con su propio README** con el detalle de instalación, ejecución,
contratos de API y estructura:

| Carpeta     | Proyecto                                                                 | README                |
|-------------|--------------------------------------------------------------------------|-----------------------|
| `backend/`  | Servidor FastAPI + PostgreSQL (API REST, WebSocket, heartbeats, medios)  | [backend/README.md](backend/README.md) |
| `frontend/`| App de administración Flutter (móvil/desktop: dispositivos, medios, usuarios, actividad) | [frontend/README.md](frontend/README.md) |
| `client/`   | Cliente reproductor Flutter para los dispositivos de la sala (Android TV, Windows, Linux): reproduce lo asignado o muestra el salvapantallas | [client/README.md](client/README.md) |

Además de los READMEs por carpeta:

- [`contexto.md`](contexto.md) — contexto y decisiones de diseño del
  sistema (propósito, arquitectura, principios, reglas para nuevas
  funcionalidades). Es la referencia conceptual del proyecto.
- [`AGENTS.md`](AGENTS.md) — instrucciones de trabajo para el agente
  de código (flujo PC/servidor, preferencias de release).
- `backend/docs/` — documentación específica de módulos del backend
  (p. ej. control de energía de dispositivos, control maestro de sala).

## Modelo de trabajo

- La edición del código se hace en una **carpeta sincronizada**
  (Syncthing); la ejecución del **backend** (Docker, pip, pytest,
  uvicorn, alembic) se hace en el **servidor Windows** de la sala por
  SSH, no en la máquina de edición.
- El **frontend** se edita sincronizado y se ejecuta en el PC de
  desarrollo; el **cliente** se despliega en los dispositivos de la
  sala.
- Los releases se copian sin comprimir en `dist/`:
  `dist/frontend/` para la app de administración y
  `dist/client/<plataforma>/` para el reproductor.
