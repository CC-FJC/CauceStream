# Cauce — Contexto del sistema

## 1. Propósito

**Cauce** es un sistema de administración y operación para una sala de experiencias interactivas y audiovisuales del **Centro de Ciencias Francisco José de Caldas (CCFJC)**, ubicada en el Centro Cultural Rogelio Salmona.

El sistema busca centralizar la supervisión, configuración y operación de los diferentes dispositivos y experiencias que conforman la sala.

Cauce debe funcionar principalmente dentro de la red local de la sala y debe mantener sus funciones esenciales incluso cuando no exista conexión a Internet.

El backend se ejecuta en un PC servidor local de la infraestructura de la sala.

## 2. Contexto físico

La Sala Cauce puede contener diferentes tipos de dispositivos y experiencias, entre ellos:

- Pantallas y televisores.
- Equipos Windows.
- Dispositivos Android.
- Equipos táctiles.
- Raspberry Pi.
- Dispositivos de realidad virtual.
- Otros dispositivos conectados a la red local.
- Dispositivos IoT o microcontroladores que puedan incorporarse posteriormente.

Los dispositivos ejecutan aplicaciones cliente desarrolladas específicamente para Cauce o integradas con el ecosistema de la sala.

El sistema no debe asumir que todos los dispositivos utilizan el mismo sistema operativo o protocolo de comunicación.

## 3. Arquitectura general

La arquitectura conceptual está compuesta por:

    Servidor Cauce
    FastAPI
    PostgreSQL
          |
          | Red local
          |
    +-----+-----+-----+
    |           |     |
    v           v     v
 Dispositivo  Dispositivo  Dispositivo
   cliente      cliente      cliente

Además, existen aplicaciones móviles que funcionan como clientes de administración y operación del sistema.

El servidor centraliza la información y coordinación del sistema.

## 4. Funcionamiento dentro de la red local

La red local es un componente fundamental del sistema.

Cauce debe poder operar sin depender permanentemente de servicios externos.

La pérdida de acceso a Internet no debe impedir:

- Consultar el estado de los dispositivos.
- Comunicarse con dispositivos dentro de la LAN.
- Ejecutar las funciones principales del sistema.
- Mantener la configuración almacenada localmente.
- Operar las experiencias que no dependan explícitamente de un servicio externo.

Internet puede utilizarse para funciones complementarias cuando esté disponible, pero no debe considerarse un requisito permanente para la operación local.

## 5. Servidor

El backend de Cauce se desarrolla con:

- Python.
- FastAPI.
- SQLAlchemy 2.x asíncrono.
- asyncpg.
- PostgreSQL.
- Alembic.

El servidor es la fuente central de información persistente del sistema.

La aplicación backend seguirá una arquitectura modular:

    API
     ↓
    Services
     ↓
    Repositories
     ↓
    SQLAlchemy Async
     ↓
    PostgreSQL

Las sesiones de base de datos se gestionan mediante inyección de dependencias de FastAPI.

La lógica de negocio no debe quedar directamente dentro de los endpoints.

## 6. Dispositivos

Un **dispositivo** representa un equipo físico que participa en una experiencia de Cauce.

Cada dispositivo puede tener información como:

- Identificador.
- Nombre.
- Tipo.
- Dirección IP actual.
- Puerto o puertos utilizados.
- Sistema operativo o plataforma.
- Aplicación cliente instalada.
- Versión de la aplicación.
- Estado operativo.
- Última comunicación con el servidor.
- Configuración específica.

La dirección IP de un dispositivo puede cambiar.

Por esta razón, la IP no debe utilizarse como identificador permanente del dispositivo.

El sistema debe identificar los dispositivos mediante un identificador propio y permitir actualizar su información de conexión.

### Identidad del dispositivo (device_uid)

El `device_uid` es la identidad con la que el servidor registra cada
equipo (heartbeats, canal WS, asignaciones) y NO es el nombre visible:

- **Android** (Quest, tablets, TV boxes): el nombre configurado del
  equipo cuando existe y difiere del modelo de fábrica; si falta
  (Horizon OS no expone `device_name`, TV boxes vacías), `Build.MODEL`
  más un sufijo de 6 hex de `ANDROID_ID` (p. ej.
  `Meta Quest 3S-a7f2c1`). El sufijo es único por equipo y estable:
  sobrevive a reinstalaciones de la app y solo cambia con reset de
  fábrica o cambio de perfil de usuario.
- **Windows**: nombre del equipo (`COMPUTERNAME`). **Linux**: hostname.

Renombrar un visor/tablet ya no rompe el registro; el nombre bonito lo
edita el operador en el registro del servidor sin tocar la identidad.

## 7. Autoconfiguración de dispositivos

Los dispositivos cliente conocen la dirección del servidor Cauce y pueden comunicarse con él.

Durante el registro o funcionamiento normal, un dispositivo puede enviar información que permita al servidor conocer o actualizar datos como:

- Identidad del dispositivo.
- Dirección IP.
- Puerto.
- Información de la aplicación cliente.
- Estado.
- Capacidades.

El sistema debe estar preparado para que un dispositivo pueda actualizar automáticamente su información de conexión cuando esta cambie.

También debe existir una alternativa de configuración manual para situaciones en las que la autoconfiguración falle.

No se debe asumir que existe descubrimiento automático de dispositivos en la red.

## 8. Heartbeat

Los dispositivos cliente enviarán periódicamente información al servidor para indicar que continúan disponibles.

El heartbeat permitirá posteriormente determinar:

- Si un dispositivo está activo.
- Cuándo fue su última comunicación.
- Información básica del dispositivo.
- Cambios en su configuración de red.
- Estado de la aplicación cliente.

El backend debe considerar que los heartbeats son operaciones frecuentes y concurrentes.

Por esta razón, el acceso a PostgreSQL utiliza SQLAlchemy asíncrono con asyncpg.

La información histórica de heartbeats puede crecer rápidamente, por lo que su diseño debe considerar volumen y retención cuando se implemente.

## 9. Usuarios

El sistema tendrá dos roles principales:

### Administrador

Usuario responsable de la administración del sistema.

Entre sus responsabilidades estarán:

- Gestionar mediadores.
- Activar o desactivar mediadores.
- Configurar permisos.
- Administrar dispositivos.
- Administrar experiencias.
- Configurar y supervisar la operación de la sala.

### Mediador

Usuario encargado de la operación cotidiana de las experiencias.

Sus capacidades estarán determinadas por los permisos asignados a su rol.

Los roles son parte estable del dominio:

- ADMINISTRADOR
- MEDIADOR

No se espera que los usuarios creen nuevos tipos de roles.

Los permisos, en cambio, sí pueden cambiar con el tiempo.

La autorización debe basarse en permisos y no en comprobaciones dispersas del nombre del rol.

### PIN propio (autoservicio)

Cualquier usuario autenticado (administrador o mediador) puede cambiar
el PIN de su propia cuenta con `PATCH /api/users/me/password`,
confirmando el PIN actual: el PIN vigente actúa como prueba de
identidad y no se requiere ningún permiso de gestión. La edición del
PIN de *otros* usuarios sigue siendo exclusiva del administrador vía
`PATCH /api/users/{id}`.

## 10. Experiencias

Una experiencia representa una actividad, instalación o contenido interactivo disponible en la Sala Cauce.

Una experiencia puede involucrar uno o varios dispositivos.

Ejemplos de tipos de experiencia:

- Analógica.
- Audiovisual.
- Realidad aumentada (AR).
- Realidad virtual (VR).
- Interactiva.
- Otras categorías que puedan incorporarse posteriormente.

Una experiencia puede tener información como:

- Nombre.
- Descripción.
- Tipo.
- Estado.
- Dispositivos asociados.
- Configuración específica.
- Contenido asociado.

La definición exacta del modelo de experiencia se realizará posteriormente.

## 11. Operación de dispositivos

El sistema deberá permitir supervisar el estado de los dispositivos y, cuando el dispositivo lo soporte, ejecutar acciones remotas.

Entre las operaciones previstas están:

- Consultar estado.
- Encender o activar.
- Apagar o desactivar.
- Reiniciar.
- Enviar configuración.
- Controlar reproducción.
- Cambiar contenido.
- Ejecutar acciones específicas de una experiencia.

Las capacidades reales dependerán del tipo de dispositivo y de la aplicación cliente.

El backend no debe asumir que todos los dispositivos soportan las mismas operaciones.

### Control Maestro de Sala

Encender o apagar **toda la sala** es una orden maestra sobre el
inventario completo (`POST /api/room/power` con `{action, pin}`): exige
el permiso `devices.control` y el **PIN del operador** (verificado
contra su cuenta; es el freno contra pulsaciones accidentales, no un
permiso). El servidor ejecuta en paralelo, con concurrencia acotada,
el mismo control por dispositivo del endpoint individual (WebSocket
según capability reportada, ADB, Samsung MDC, Wake-on-LAN), y el
progreso del job se consulta con `GET /api/room/power`. El job vive en
memoria del servidor (sin persistencia); el estado autoritativo de
cada pantalla sigue siendo su heartbeat. Solo un job corre a la vez.

La implementación temporal que disparaba las tareas programadas de
Windows `Cauce_ON`/`Cauce_OFF` fue retirada; ver
`backend/docs/room_master.md`.

## 12. Distribución de contenido

Una funcionalidad futura importante es permitir distribuir contenido hacia uno o varios dispositivos.

El sistema podrá trabajar con:

- Imágenes.
- Videos.
- GIF u otros formatos apropiados.
- Contenido reproducido en bucle.
- Contenido programado.
- Contenido sincronizado entre múltiples pantallas.

Un administrador o mediador autorizado podrá seleccionar el contenido y los dispositivos o experiencias destinatarias.

Esta funcionalidad todavía no forma parte del núcleo inicial del backend.

## 13. Programación

El sistema podrá permitir programar acciones para determinadas fechas y horarios.

Ejemplos:

- Encendido de dispositivos.
- Apagado de dispositivos.
- Inicio de una experiencia.
- Cambio de contenido.
- Reproducción de contenido.
- Acciones recurrentes.

Las tareas programadas deben ejecutarse desde el servidor local y no depender obligatoriamente de Internet.

### Programación de encendido/apagado de sala (implementada)

La primera pieza de esta sección ya existe: una programación **única
de sala** (`GET/PUT/PATCH /api/room/schedule`, permisos
`schedules.view`/`schedules.manage`) define hora local de encendido y
apagado (HH:MM en `CAUCE_TIMEZONE`) y días de semana. Un loop asyncio
del propio backend la dispara ejecutando el mismo abanico del Control
Maestro **sin PIN** (no hay operador delante; la autorización fue la
escritura). Decisiones acordadas: las ocurrencias perdidas durante
una caída/reinicio se **saltan** (nunca catch-up), y cada corrida
queda en el historial persistente `schedule_runs` (auditoría de lo
que corre desatendido). Detalle completo en
`backend/docs/schedules.md`.

## 14. Estado en tiempo real

Uno de los objetivos principales de Cauce es proporcionar una visión centralizada del estado de la sala.

El sistema debe poder determinar, entre otros aspectos:

- Qué dispositivos están disponibles.
- Qué dispositivos están desconectados.
- Qué experiencia está asociada a cada dispositivo.
- Cuándo fue la última comunicación.
- Qué contenido se está reproduciendo, cuando el dispositivo pueda reportarlo.
- Qué acciones están pendientes o en ejecución.

Inicialmente puede utilizarse REST y heartbeat.

La utilización de WebSockets u otros mecanismos de comunicación en tiempo real se evaluará cuando exista una necesidad concreta.

## 15. Red e infraestructura

La infraestructura de Cauce se encuentra dentro de una red local administrada por la institución.

Los dispositivos utilizan direcciones IP que pueden ser reservadas o configuradas según la infraestructura de red.

El sistema no debe depender de autodiscovery de red.

El backend debe estar preparado para trabajar con dispositivos cuya IP pueda cambiar.

El servidor debe permanecer accesible dentro de la LAN aunque exista una interrupción del acceso a Internet.

Cuando sea necesario acceder al sistema desde fuera de la red local, podrá utilizarse un mecanismo externo de acceso o túnel, pero este acceso externo no constituye el mecanismo principal de operación de Cauce.

## 16. Principios de diseño

El desarrollo del sistema debe seguir estos principios:

### Separación de responsabilidades

Los endpoints deben encargarse de HTTP.

Los services deben contener la lógica de negocio.

Los repositories deben encargarse del acceso a datos.

### Asincronía

Las operaciones de I/O del backend deben utilizar el enfoque asíncrono establecido.

### Persistencia local

La información fundamental para operar la sala debe almacenarse localmente.

### Tolerancia a cambios de red

La identidad de un dispositivo no debe depender de su IP.

### Evolución incremental

No implementar infraestructura compleja antes de que exista una necesidad real.

### Seguridad

La autenticación, autorización y gestión de credenciales deben tratarse como componentes independientes.

### Configuración

Los parámetros de infraestructura y conexión deben utilizar configuración externa y variables de entorno cuando corresponda.

## 17. Estado actual del proyecto

Actualmente el backend se encuentra en una etapa inicial.

El esqueleto de FastAPI ya está funcionando y la API está disponible mediante `/docs`.

Las decisiones arquitectónicas iniciales incluyen:

- FastAPI.
- SQLAlchemy 2.x asíncrono.
- asyncpg.
- PostgreSQL.
- Alembic.
- Inyección de dependencias mediante `Depends`.
- `AsyncSession` por operación/request.
- Configuración centralizada.
- API bajo `/api`.
- Dependencias de desarrollo separadas del runtime.

El primer módulo funcional del sistema es la gestión de:

- Usuarios.
- Roles.
- Permisos.
- Autenticación.
- Autorización.

Después se desarrollarán progresivamente los módulos de dispositivos, heartbeat, experiencias, contenido y programación.

## 18. Fuera de alcance del backend inicial

No asumir que el backend debe resolver directamente:

- La reproducción audiovisual.
- El renderizado de interfaces.
- El funcionamiento interno de cada dispositivo.
- El control específico de cada fabricante.
- El descubrimiento automático de la red.
- La conexión permanente a Internet.
- La implementación de todas las aplicaciones cliente.

El backend coordina y administra el ecosistema; las aplicaciones cliente ejecutan las capacidades específicas de cada dispositivo.

## 19. Diagnóstico abierto: experiencias webAR (`url`) en tablets

Hallazgo de campo: al abrir el enlace de una experiencia AR en el navegador
de una tablet Samsung, el navegador intentó abrir la sesión WebXR
`immersive-ar` y falló con el mensaje nativo de Scene Viewer:
"No hay sesión immersive-ar. Instala o actualiza Servicios de Google Play
para RA (ARCore)".

Implicaciones:

- El mensaje es de ARCore (solo existe en Android) y aparece cuando el
  navegador SÍ ofrece WebXR AR: el intent salió de un Chrome/Samsung
  Internet externo, no se percibió a través del WebView in-app del cliente
  (que no implementa WebXR; ver sección 18 de navegación in-app).
- El fallo es instalación o actualización de ARCore ("Google Play Services
  for AR"), o certificación del modelo. Pendiente distinguir entre ambas.
- Verificaciones pendientes: comparar modelo exacto de la tablet con la
  lista oficial de dispositivos ARCore; instalar o actualizar ARCore desde
  Play Store y reabrir el enlace.
- Nota de operación: instalar ARCore y cargar la experiencia web requiere
  Internet una vez; la sesión AR en sí funciona offline dentro de la LAN.
- Coherencia con el diseño: el WebView in-app nunca tendrá WebXR; las
  experiencias webAR deben abrirse en el navegador del sistema
  (apertura externa del mismo tipo por medio/configuración).

### Superficie de webs inmersivas en visores VR (decisión aplicada)

El caso webAR se generaliza a la realidad virtual: el WebView in-app
(Android) y las Custom Tabs no implementan WebXR, de modo que para los
dispositivos registrados como visor VR (tipos `visor_vr` / `vr`) el
servidor envía los medios `url` con `display_mode: 'browser'` en el
wire: la web abre en el navegador predeterminado del visor, única
superficie con WebXR. La elección `webview`/`external` del operador
persiste intacta en la asignación (el override solo vive en el mensaje
`playback.sync` / `playback.command`). El cliente levanta su keep-alive
bajo el navegador y ofrece la tarjeta "Volver a la WEB"; el navegador
completo no tiene cierre por API, así que cambiar de contenido trae el
kiosk al frente y la web queda viva en el navegador.

## 20. Regla para futuras decisiones

Cuando se agregue una nueva funcionalidad al backend, evaluar primero:

1. ¿Es una responsabilidad del servidor o del dispositivo cliente?
2. ¿Debe funcionar sin Internet?
3. ¿Qué información necesita persistirse?
4. ¿Qué permisos requiere?
5. ¿Es específica de un tipo de dispositivo?
6. ¿Debe ejecutarse de forma síncrona o asíncrona?
7. ¿Necesita comunicación en tiempo real?
8. ¿Cómo se comporta ante pérdida de conexión?
9. ¿Puede cambiar la IP o configuración del dispositivo?
10. ¿Puede implementarse sin introducir infraestructura innecesaria?

El objetivo es mantener un backend local, modular, mantenible y orientado a la operación real de la Sala Cauce.