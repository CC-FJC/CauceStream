# ================================================================
# CAUCETACTIL1 (táctil) - sesión única ucald + kiosk CauceStream
#
# - Contraseña de ucald en BLANCO: login de consola sin teclear
#   (reversible con: net user ucald <nueva>).
# - Auto-login del registro (Winlogon) -> ucald, igual que el servidor.
# - cauceadmin DESACTIVADO (reversible: net user cauceadmin /active:yes):
#   desaparece de la pantalla de login; su perfil queda intacto.
# - Tarea "CauceStart": lanza el cliente CauceStream al iniciar
#   sesión de ucald (sin límite de tiempo, no duplica instancias).
# - Acceso directo en el escritorio de ucald para reabrir la app.
# ================================================================

$ErrorActionPreference = 'Stop'

# 1. Contraseña vacía para ucald (kiosk: nadie teclea contraseña)
net user ucald ""

# 2. Auto-login -> ucald
$wl = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon'
Set-ItemProperty $wl -Name AutoAdminLogon     -Value '1'
Set-ItemProperty $wl -Name DefaultUserName    -Value 'ucald'
Set-ItemProperty $wl -Name DefaultDomainName  -Value $env:COMPUTERNAME
Set-ItemProperty $wl -Name DefaultPassword   -Value ''

# 3. Desactivar cauceadmin (única cuenta visible queda ucald)
net user cauceadmin /active:no

# 4. Tarea CauceStart (logon de ucald; ilimitada en tiempo)
$exe = 'C:\Users\ucald\Desktop\windows\cauce_stream.exe'
$dir = 'C:\Users\ucald\Desktop\windows'
$action    = New-ScheduledTaskAction -Execute $exe -WorkingDirectory $dir
$trigger   = New-ScheduledTaskTrigger -AtLogOn -User "$env:COMPUTERNAME\ucald"
$principal = New-ScheduledTaskPrincipal -UserId "$env:COMPUTERNAME\ucald" -LogonType Interactive
$settings  = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -MultipleInstances IgnoreNew -StartWhenAvailable `
    -ExecutionTimeLimit ([TimeSpan]::Zero)
Register-ScheduledTask -TaskName 'CauceStart' -Action $action `
    -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null

# 5. Icono de escritorio para reabrir la app
$lnk = (New-Object -ComObject WScript.Shell).CreateShortcut('C:\Users\ucald\Desktop\CauceStream.lnk')
$lnk.TargetPath = $exe
$lnk.WorkingDirectory = $dir
$lnk.IconLocation = "$exe,0"
$lnk.Description = 'Cliente kiosk de CauceStream - Sala Cauce'
$lnk.Save()

Write-Host 'SETUP-OK'
