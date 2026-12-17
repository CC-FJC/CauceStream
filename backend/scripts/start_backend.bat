@echo off
rem ================================================================
rem Cauce backend - lanzador de produccion (servidor Windows).
rem
rem Lo invoca la tarea programada "CauceBackend" al iniciar sesion de
rem Admin (ver scripts/install_cauce_backend_task.ps1 y
rem backend/docs/server_startup.md). Tambien sirve para arrancar a
rem mano: se puede ejecutar directamente desde una consola.
rem
rem Orden: guard de doble inicio -> espera de PostgreSQL -> migraciones
rem Alembic -> uvicorn (1 worker, sin --reload, puerto 8800).
rem Los hitos se muestran en ESTA ventana y quedan en el log
rem backend\logs\backend.log (no se sincroniza).
rem
rem Variables sobrescribibles (definirlas antes de llamar si cambia
rem el layout): CAUCE_VENV (default D:\venvs\cauce) y
rem CAUCE_BACKEND_PORT (default 8800).
rem ================================================================
setlocal EnableExtensions

rem Raiz del backend: la carpeta padre de scripts\ (independiente del
rem directorio desde el que se invoque el .bat).
set "BACKEND_ROOT=%~dp0.."
pushd "%BACKEND_ROOT%" || (echo No se pudo entrar a %BACKEND_ROOT% & exit /b 1)

if not defined CAUCE_VENV set "CAUCE_VENV=D:\venvs\cauce"
set "PYTHON=%CAUCE_VENV%\Scripts\python.exe"
if not exist "%PYTHON%" (
    echo Venv no encontrado: %PYTHON% - ver CAUCE_VENV.
    popd
    exit /b 1
)
if not defined CAUCE_BACKEND_PORT set "CAUCE_BACKEND_PORT=8800"

if not exist "logs" mkdir "logs"

rem Rotacion simple: si el log supera ~100 MB, conservar el anterior.
for %%A in ("logs\backend.log") do if %%~zA GTR 104857600 move /y "logs\backend.log" "logs\backend_prev.log" >nul

title CauceStream Backend - API puerto %CAUCE_BACKEND_PORT%
echo ================================================================
echo   CauceStream Backend  (tarea programada CauceBackend)
echo   Sirve la API en el puerto %CAUCE_BACKEND_PORT% de la red local.
echo   Esta ventana muestra los hitos del arranque; el detalle
echo   completo (heartbeats, WebSockets) vive en:
echo   %CD%\logs\backend.log
echo ================================================================

rem --- 1. Guard: si ya hay un backend sano atendiendo el puerto,
rem no hacer nada (la tarea se reinicia, jamas debe duplicar uvicorn).
"%PYTHON%" -c "import sys,urllib.request; sys.exit(0 if b'ok' in urllib.request.urlopen('http://127.0.0.1:%CAUCE_BACKEND_PORT%/api/health', timeout=3).read() else 1)" >nul 2>&1
if not errorlevel 1 (
    call :say "Backend ya atiende el puerto %CAUCE_BACKEND_PORT%; nada que hacer."
    popd
    exit /b 0
)

rem --- 2. Esperar a PostgreSQL (contenedor db publica 5432 en host).
rem Docker Desktop arranca con la sesion y puede tardar varios minutos
rem tras un reinicio; la tarea reintenta sola si se agota la espera.
call :say "Esperando PostgreSQL en 127.0.0.1:5432 ..."
set /a DB_WAIT=0
:waitdb
"%PYTHON%" -c "import socket,sys; s=socket.socket(); s.settimeout(2); r=0 if s.connect_ex(('127.0.0.1',5432))==0 else 1; s.close(); sys.exit(r)" >nul 2>&1
if not errorlevel 1 goto dbup
set /a DB_WAIT+=5
if %DB_WAIT% GEQ 600 (
    call :say "PostgreSQL inalcanzable tras 600 s; la tarea reintentara."
    popd
    exit /b 1
)
echo   ... esperando (%DB_WAIT% s)^|
ping -n 6 127.0.0.1 >nul
goto waitdb
:dbup
call :say "PostgreSQL listo."

rem --- 3. Migraciones pendientes (no-op cuando la BD esta al dia).
call :say "Aplicando migraciones Alembic ..."
"%CAUCE_VENV%\Scripts\alembic.exe" upgrade head >> "logs\backend.log" 2>&1
if errorlevel 1 (
    call :say "alembic upgrade fallo; la tarea reintentara."
    popd
    exit /b 1
)
call :say "Base de datos al dia."

rem --- 4. Servidor API. 1 worker (el gestor de WebSockets vive en
rem memoria del proceso) y sin --reload: los despliegues son sync de
rem Syncthing + reinicio de la tarea, nunca recarga en caliente.
call :say "Iniciando uvicorn en 0.0.0.0:%CAUCE_BACKEND_PORT% ..."
"%CAUCE_VENV%\Scripts\uvicorn.exe" app.main:app --host 0.0.0.0 --port %CAUCE_BACKEND_PORT% --log-level info --ws-ping-interval 20 --ws-ping-timeout 20 >> "logs\backend.log" 2>&1
set "UVICORN_RC=%errorlevel%"
call :say "uvicorn termino con codigo %UVICORN_RC%; la tarea reintentara si fue un fallo."
popd
exit /b %UVICORN_RC%

rem --- subroutine: hito visible en la ventana Y en el log ---------
:say
echo [%date% %time%] %~1
echo [%date% %time%] %~1>> "logs\backend.log"
exit /b 0
