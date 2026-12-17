# Entorno de ejecución del servidor (arranque automático)

Cómo sobrevive el backend de Cauce a reinicios y cortes de luz en el
PC servidor (MAKER-SERVER, `10.15.1.150`). El backend corre **nativo
en Windows** (venv + uvicorn): los controladores de energía
(`app/power/`) son subprocesos del host (`adb`, `ping`, Wake-on-LAN,
API de Samsung) que un contenedor no tiene. Docker queda solo para
PostgreSQL.

## Cadena de arranque

```
Corte de luz / reinicio
  └─ (1) BIOS: restauración de energía = Power On
       └─ Windows arranca
            └─ (2) Inicio de sesión automático de Admin
                 (HKLM\...\Winlogon: AutoAdminLogon=1,
                  DefaultUserName/DefaultDomainName/DefaultPassword)
                 ├─ (3) Docker Desktop  (Run de HKCU, "Start Docker
                 │       Desktop when you sign in" ya activado)
                 │       └─ contenedor backend-db-1 con restart:
                 │           unless-stopped → PostgreSQL en 5432
                 ├─ (4) Syncthing (tarea "Start Syncthing at logon")
                 │       └─ sincroniza D:\CauceStream con el PC de desarrollo
                 └─ (5) Tarea programada "CauceBackend" (al iniciar sesión)
                         └─ scripts\start_backend.bat
                             ├─ guard: si ya hay backend sano en :8800, salir
                             ├─ esperar PostgreSQL en 127.0.0.1:5432 (hasta 10 min)
                             ├─ alembic upgrade head
                             └─ uvicorn app.main:app --host 0.0.0.0 --port 8800
                                 (1 worker, sin --reload; WS keepalive 20 s)
                                 └─ logs\backend.log
```

- El backend publica **8800** en la LAN (producción; el 8000 queda
  libre para desarrollo). Coincide con `BACKEND_PORT` del `.env`,
  que `docker-compose` usa para publicar el contenedor: un solo
  puerto canónico en todo el sistema.
- uvicorn va en **un solo worker y sin `--reload`**: el gestor de
  WebSockets vive en memoria del proceso (README, canal de
  playback). Desplegar código = sincronizar Syncthing y reiniciar la
  tarea (abajo).
- La programación de sala (encendido/apagado, `docs/schedules.md`)
  la dispara el propio proceso: si el backend no está arriba, las
  ocurrencias se pierden y quedan como `skipped` (por diseño, sin
  catch-up). Por eso esta cadena importa.

## Puesta en marcha (ya hecha; referencia para reinstalar)

1. **Inicio de sesión automático** (requiere token elevado, p. ej.
   SSH de `admin`, que ya lo trae):

   ```bat
   reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon" /v AutoAdminLogon /t REG_SZ /d 1 /f
   reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon" /v DefaultDomainName /t REG_SZ /d MAKER-SERVER /f
   reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon" /v DefaultUserName /t REG_SZ /d Admin /f
   reg add "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon" /v DefaultPassword /t REG_SZ /d <contraseña> /f
   ```

   La contraseña queda en claro en el registro: es el mecanismo
   estándar de Windows para cuentas locales. Si se quiere como
   secreto LSA, usar Autologon.exe de Sysinternals (requiere una
   ejecución gráfica única). La sesión queda abierta en el escritorio:
   el acceso físico a la sala debe seguir siendo controlado.

2. **PostgreSQL con política de reinicio** (sin recrear el
   contenedor ni tocar el volumen `backend_postgres_data`):

   ```bat
   docker update --restart=unless-stopped backend-db-1
   ```

   Los despliegues futuros del compose pueden hacerse desde
   `D:\CauceStream\backend` (mismo nombre de proyecto "backend",
   mismo volumen); el contenedor actual fue creado desde una ruta
   antigua ya borrada y por eso el `docker update`.

3. **Tarea programada del backend** (en el servidor, tras el sync):

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File D:\CauceStream\backend\scripts\install_cauce_backend_task.ps1
   ```

   Detalles críticos que el instalador fija: límite de tiempo de
   ejecución **ilimitado** (el default de 72 h mataría uvicorn),
   reintento cada 1 min si el lanzador falla (hasta 10 veces),
   `IgnoreNew` para no duplicar instancias, sin condiciones de
   batería.

4. **`.env` del servidor** (no se sincroniza): igual al de
   desarrollo más la ruta explícita de adb para no depender del PATH
   de la tarea:

   ```
   CAUCE_ADB_PATH=C:\Users\CCU VR1\AppData\Local\Microsoft\WinGet\Packages\Google.PlatformTools_Microsoft.Winget.Source_8wekyb3d8bbwe\platform-tools\adb.exe
   ```

5. **(Físico, único paso no automatizable) BIOS**: la opción de
   restauración tras pérdida de alimentación (AC Power Recovery /
   "After Power Loss") debe estar en **Power On**. Si está en "Stay
   Off", la máquina no encenderá sola tras el corte y nada de lo
   anterior aplica. Verificar una vez en el SETUP del equipo.

## Migración de la flota al 8800 (puente temporal)

La operación real arrancó con el backend en 8800 y los clientes
nuevos (v1.0.0) apuntando a `http://10.15.1.150:8800` (`.env` de cada
build). Los dispositivos con instalaciones antiguas aún llamaban al
8000, así que quedó un **puente TCP temporal** en el servidor que
reenvía 8000 → 8800 mientras se reinstala la flota:

```bat
netsh interface portproxy add v4tov4 listenport=8000 connectaddress=127.0.0.1 connectport=8800
```

Cuando TODOS los equipos tengan el cliente 1.0.0, liberar de verdad
el puerto 8000:

```bat
netsh interface portproxy delete v4tov4 listenport=8000
```

(verificar con `netsh interface portproxy show all`; opcionalmente
retirar también la regla de firewall "Cauce 8000"). Los instalables
de cada plataforma viven en `dist/client/<plataforma>/`.

## Operación

- **Log**: `D:\CauceStream\backend\logs\backend.log` (append; se
  rota a `backend_prev.log` al pasar de ~100 MB). No se sincroniza
  (`(.stignore)`) ni se versiona (`.gitignore`).
- **Reiniciar el backend** (tras desplegar código):

  ```bat
  schtasks /end /tn CauceBackend
  schtasks /run /tn CauceBackend
  ```

  El lanzador arranca solo si no hay ya otro uvicorn sano en el
  puerto; `/end` mata el uvicorn vivo y `/run` trae el nuevo código.

- **Estado**: `schtasks /query /tn CauceBackend /v` y el log.

## Verificación tras un reinicio real

1. `curl http://localhost:8800/api/health` → `{"status":"ok"}`.
2. `docker ps` → `backend-db-1 ... (healthy)`.
3. `tasklist | findstr /i syncthing` → dos procesos.
4. La flota vuelve a reportar: `SELECT device_uid, status, last_seen
   FROM devices ORDER BY last_seen DESC;` con timestamps frescos.
5. `schtasks /query /tn CauceBackend` → "En ejecución".

## Rollback

- Inicio de sesión automático: borrar los cuatro valores de
  `Winlogon` (`AutoAdminLogon`, `DefaultDomainName`,
  `DefaultUserName`, `DefaultPassword`).
- Tarea: `schtasks /delete /tn CauceBackend /f`.
- Contenedor: `docker update --restart=no backend-db-1`.
- El arranque manual directo (`scripts\start_backend.bat` en una
  consola) siempre queda disponible como último recurso.

## Residuos y notas del entorno

- Las tareas `Cauce_ON` / `Cauce_OFF` del sistema anterior están
  deshabilitadas y sus `.bat` viven en `D:\Syncthing\CAUCE\Control`;
  se pueden borrar cuando se quiera.
- El servidor comparte CPU con otros proyectos (contenedores
  `maker_os-*`, Arbol3D en 8080): ninguna pieza de Cauce debe
  tocarlos.
- Tras un reinicio por Windows Update la cadena se restaura sola;
  las actualizaciones no son enemigo del diseño.
- El venv `D:\venvs\cauce` está sobre Python de la Microsoft Store
  (funciona en la sesión interactiva); si algún día se reinstala
  como Python de python.org solo hay que recrear el venv con
  `requirements.txt` y ajustar `CAUCE_VENV`.
