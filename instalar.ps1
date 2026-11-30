# Instala el reportero del tablero de cuentas de Claude en Windows. Idempotente.
#   irm https://raw.githubusercontent.com/santiago-prolibu/claude-tablero/main/instalar.ps1 | iex
#
# Solo ASCII a proposito (sin tildes): Windows PowerShell 5.1 lee un .ps1 sin BOM con la pagina
# de codigos local. Todo va dentro de un bloque para no dejar variables ni preferencias en la
# sesion de quien lo pega, y no usa "exit" porque cerraria su ventana.
& {
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $Raw   = 'https://raw.githubusercontent.com/santiago-prolibu/claude-tablero/main'
    $Dir   = Join-Path $env:USERPROFILE '.claude-tablero'
    $Bin   = Join-Path $Dir 'bin'
    $Tarea = 'claude-tablero'

    # Ruta real del interprete, o $null. El alias de la Store (python.exe en WindowsApps sin
    # Python instalado) no imprime ninguna ruta: asi queda descartado.
    function Resolver-Python([string]$Exe, [string[]]$Extra) {
        if (-not (Get-Command $Exe -ErrorAction SilentlyContinue)) { return $null }
        # Con 'Stop', PowerShell 5.1 convierte el stderr de un programa nativo en error terminante.
        $ErrorActionPreference = 'Continue'
        try {
            $salida = & $Exe @Extra -c 'import sys; sys.version_info >= (3, 7) and print(sys.executable)' 2>$null
        } catch {
            $salida = $null
        }
        $ruta = "$($salida | Select-Object -First 1)".Trim()
        if ($ruta -and (Test-Path -LiteralPath $ruta)) { return $ruta }
        return $null
    }

    # 0. Python
    $Py = $null
    $Lanzador = $null
    $candidatos = @(
        @{ Exe = 'py';      Extra = @('-3'); Texto = 'py -3' },
        @{ Exe = 'python';  Extra = @();     Texto = 'python' },
        @{ Exe = 'python3'; Extra = @();     Texto = 'python3' }
    )
    foreach ($c in $candidatos) {
        $Py = Resolver-Python $c.Exe $c.Extra
        if ($Py) { $Lanzador = $c.Texto; break }
    }
    if (-not $Py) {
        throw 'Falta Python 3.7 o superior. Instalalo desde https://www.python.org/downloads/ (marca "Add python.exe to PATH") y vuelve a correr esto.'
    }
    # pythonw no abre ventana de consola: con python.exe parpadearia una cada 5 minutos.
    $Pyw = Join-Path (Split-Path -Parent $Py) 'pythonw.exe'
    if (-not (Test-Path -LiteralPath $Pyw)) { $Pyw = $Py }

    New-Item -ItemType Directory -Force -Path $Dir, $Bin | Out-Null

    # 1. PAT (solo la primera vez)
    $TokenPath = Join-Path $Dir 'token'
    if (-not (Test-Path -LiteralPath $TokenPath) -or (Get-Item -LiteralPath $TokenPath).Length -eq 0) {
        $seguro = Read-Host 'Pega el PAT de GitHub (scope gist)' -AsSecureString
        $pat = (New-Object System.Net.NetworkCredential('', $seguro)).Password
        if (-not "$pat".Trim()) { throw 'El PAT llego vacio; vuelve a correr el instalador.' }
        # WriteAllText escribe UTF-8 sin BOM ni salto de linea (Set-Content en 5.1 mete BOM).
        [IO.File]::WriteAllText($TokenPath, "$pat".Trim())
    }

    # 2. Scripts
    $Reportar = Join-Path $Dir 'reportar.py'
    Invoke-WebRequest -UseBasicParsing -Uri "$Raw/reportar.py" -OutFile $Reportar
    Invoke-WebRequest -UseBasicParsing -Uri "$Raw/cuentas.py" -OutFile (Join-Path $Bin 'cuentas.py')
    # %~dp0 es la carpeta del .cmd: asi el archivo no lleva rutas con tildes del usuario.
    $shim = "@echo off" + [char]13 + [char]10 + $Lanzador + ' "%~dp0cuentas.py" %*' + [char]13 + [char]10
    [IO.File]::WriteAllText((Join-Path $Bin 'cuentas.cmd'), $shim, [Text.Encoding]::ASCII)

    $pathUsuario = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not $pathUsuario) { $pathUsuario = '' }
    if (($pathUsuario -split ';') -notcontains $Bin) {
        [Environment]::SetEnvironmentVariable('Path', ($pathUsuario.TrimEnd(';') + ';' + $Bin).TrimStart(';'), 'User')
        Write-Host "aviso: agregue $Bin al PATH; abre una terminal nueva para usar el comando cuentas"
    }

    # 3. Tarea programada cada 5 min, como el usuario actual (no pide administrador).
    #    La duracion va explicita (10 anios): la documentacion no dice que pasa si se omite y
    #    [TimeSpan]::MaxValue lo rechaza Windows 10. Reinstalar la renueva.
    $accion  = New-ScheduledTaskAction -Execute $Pyw -Argument ('"{0}"' -f $Reportar)
    $disparo = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5) -RepetitionDuration (New-TimeSpan -Days 3650)
    # Por defecto una tarea no arranca con bateria: un portatil desenchufado dejaria de reportar.
    $ajustes = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 10)
    Register-ScheduledTask -TaskName $Tarea -Action $accion -Trigger $disparo -Settings $ajustes -Description 'Reportero del tablero de cuentas de Claude (cada 5 min)' -Force | Out-Null
    Write-Host "programado: tarea '$Tarea' cada 5 min"

    if (-not (Test-Path -LiteralPath (Join-Path $env:USERPROFILE '.claude.json'))) {
        Write-Host 'aviso: no veo .claude.json en este usuario de Windows. Si usas Claude Code dentro de WSL, corre el instalador de Linux dentro de WSL.'
    }

    # 4. Primer reporte
    Write-Host 'Primer reporte...'
    $ErrorActionPreference = 'Continue'
    & $Py $Reportar
    if ($LASTEXITCODE -eq 0) {
        Write-Host 'ok - mira el tablero'
    } else {
        Write-Host "fallo; revisa $(Join-Path $Dir 'reportar.log')"
    }
}
