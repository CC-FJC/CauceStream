# ================================================================
# Cauce backend - instalador de la tarea programada "CauceBackend".
#
# Ejecutar EN EL SERVIDOR (MAKER-SERVER) desde PowerShell:
#   powershell -NoProfile -ExecutionPolicy Bypass -File install_cauce_backend_task.ps1
#
# Crea la tarea que arranca scripts/start_backend.bat al iniciar
# sesion de Admin. Con el inicio de sesion automatico activado
# (ver backend/docs/server_startup.md), la cadena completa se
# levanta sola tras un reinicio o un corte de luz.
#
# Sin limites de tiempo de ejecucion (uvicorn corre indefinidamente),
# reintento si el lanzador falla (PostgreSQL aun no listo, crash),
# y nunca duplica instancias. No requiere elevacion: la tarea corre
# en la sesion interactiva de Admin, igual que el arranque manual.
# ================================================================

$ErrorActionPreference = 'Stop'

$taskName = 'CauceBackend'
$bat      = 'D:\CauceStream\backend\scripts\start_backend.bat'
$workdir  = 'D:\CauceStream\backend'
$account  = "$env:COMPUTERNAME\Admin"

if (-not (Test-Path $bat)) {
    throw "No se encontro el lanzador: $bat (sync de Syncthing pendiente?)"
}

$action    = New-ScheduledTaskAction -Execute $bat -WorkingDirectory $workdir
$trigger   = New-ScheduledTaskTrigger -AtLogOn -User $account
$principal = New-ScheduledTaskPrincipal -UserId $account -LogonType Interactive
$settings  = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -StartWhenAvailable `
    -MultipleInstances IgnoreNew `
    -RestartCount 10 `
    -RestartInterval (New-TimeSpan -Minutes 1) `
    -ExecutionTimeLimit (New-TimeSpan -Seconds 0)

Register-ScheduledTask -TaskName $taskName `
    -Action $action -Trigger $trigger -Principal $principal -Settings $settings `
    -Force | Out-Null

Write-Host "Tarea '$taskName' registrada: arranca al iniciar sesion de $account."
Write-Host "Arrancar ahora mismo:        schtasks /run /tn $taskName"
Write-Host "Ver estado:                 schtasks /query /tn $taskName /v"
Write-Host "Reiniciar el backend:       schtasks /end /tn $taskName && schtasks /run /tn $taskName"
