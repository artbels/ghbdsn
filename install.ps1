# LayoutFixer: встановлення.
#
# Однією командою (вставте в PowerShell):
#   irm https://raw.githubusercontent.com/artbels/ghbdsn/main/install.ps1 | iex
# Або з уже завантаженої теки: двічі клацніть install.cmd.
#
# Що робить скрипт:
#   1. Перевіряє, чи є AutoHotkey v2. Якщо немає, ставить його через winget (Windows спитає дозволу).
#   2. Кладе LayoutFixer у %LOCALAPPDATA%\LayoutFixer. Ваші settings.ini, snippets.ini та exceptions.txt не чіпає,
#      тому цим самим скриптом можна й оновлюватися.
#   3. Додає ярлик в автозапуск і запускає програму.
# У мережу ходить лише по файли: GitHub (LayoutFixer) і winget (AutoHotkey).
#
# Параметри (якщо запускаєте файл, а не однією командою):
#   -Dir <тека>      куди ставити
#   -Source <тека>   брати файли з локальної теки, а не з GitHub
#   -NoAutostart     не додавати в автозапуск
#   -NoStart         не запускати (і не зупиняти вже запущений LayoutFixer)
param(
    [string]$Dir = (Join-Path $env:LOCALAPPDATA 'LayoutFixer'),
    [string]$Source = '',
    [switch]$NoAutostart,
    [switch]$NoStart
)

$Repo = 'artbels/ghbdsn'
$Branch = 'main'

function Find-AutoHotkey {
    $candidates = @(
        (Join-Path $env:ProgramFiles 'AutoHotkey\v2\AutoHotkey64.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\AutoHotkey\v2\AutoHotkey64.exe'),
        (Join-Path $env:ProgramFiles 'AutoHotkey\v2\AutoHotkey32.exe')
    )
    foreach ($key in 'HKLM:\SOFTWARE\AutoHotkey', 'HKCU:\SOFTWARE\AutoHotkey') {
        try {
            $d = (Get-ItemProperty -Path $key -ErrorAction Stop).InstallDir
            if ($d) { $candidates += (Join-Path $d 'v2\AutoHotkey64.exe') }
        } catch {}
    }
    foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { return $c } }
    return $null
}

function Install-LayoutFixer {
    $ErrorActionPreference = 'Stop'

    # 1. AutoHotkey v2
    $ahk = Find-AutoHotkey
    if (-not $ahk) {
        Write-Host 'AutoHotkey v2 не знайдено. Встановлюю через winget...'
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
            Write-Host 'winget недоступний. Встановіть AutoHotkey v2 з https://www.autohotkey.com/ і запустіть цей скрипт ще раз.' -ForegroundColor Yellow
            return
        }
        winget install --id AutoHotkey.AutoHotkey -e --accept-source-agreements --accept-package-agreements
        $ahk = Find-AutoHotkey
        if (-not $ahk) {
            Write-Host 'AutoHotkey v2 встановити не вдалося. Поставте його з https://www.autohotkey.com/ і запустіть цей скрипт ще раз.' -ForegroundColor Yellow
            return
        }
    }
    Write-Host "AutoHotkey: $ahk"

    # 2. Файли
    $tmp = $null
    if ($Source) {
        $src = [IO.Path]::GetFullPath($Source).TrimEnd('\')
    } else {
        Write-Host "Завантажую LayoutFixer з github.com/$Repo..."
        $tmp = Join-Path $env:TEMP ('layoutfixer-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $tmp | Out-Null
        $zip = Join-Path $tmp 'src.zip'
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -Uri "https://github.com/$Repo/archive/refs/heads/$Branch.zip" -OutFile $zip -UseBasicParsing
        Expand-Archive -Path $zip -DestinationPath $tmp
        $src = (Get-ChildItem -Path $tmp -Directory | Select-Object -First 1).FullName
    }
    if (-not (Test-Path (Join-Path $src 'LayoutFixer.ahk'))) { throw "У теці $src немає LayoutFixer.ahk." }

    New-Item -ItemType Directory -Force -Path $Dir | Out-Null
    $Dir = [IO.Path]::GetFullPath($Dir).TrimEnd('\')
    $script = Join-Path $Dir 'LayoutFixer.ahk'

    # Зупиняємо вже запущений LayoutFixer, щоб не працювали дві копії одночасно.
    if (-not $NoStart) {
        Get-CimInstance Win32_Process -Filter "Name like 'AutoHotkey%'" |
            Where-Object { $_.CommandLine -like '*LayoutFixer.ahk*' } |
            ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
    }

    if ($src -ne $Dir) {
        New-Item -ItemType Directory -Force -Path (Join-Path $Dir 'model') | Out-Null
        foreach ($f in 'LayoutFixer.ahk', 'settings.default.ini', 'snippets.default.ini', 'uninstall.ps1', 'uninstall.cmd', 'LICENSE', 'README.md') {
            $p = Join-Path $src $f
            if (Test-Path $p) { Copy-Item -Path $p -Destination $Dir -Force }
        }
        Copy-Item -Path (Join-Path $src 'model\*') -Destination (Join-Path $Dir 'model') -Force
    }
    if ($tmp) { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }

    # 3. Автозапуск і запуск
    if (-not $NoAutostart) {
        $lnk = Join-Path ([Environment]::GetFolderPath('Startup')) 'LayoutFixer.lnk'
        $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
        $shortcut.TargetPath = $script
        $shortcut.WorkingDirectory = $Dir
        $shortcut.Save()
    }
    if (-not $NoStart) {
        # Через Провідник, щоб програма не залежала від цього вікна PowerShell.
        Start-Process -FilePath explorer.exe -ArgumentList "`"$script`""
    }

    Write-Host ''
    Write-Host "Готово. LayoutFixer встановлено в $Dir" -ForegroundColor Green
    Write-Host 'Значок «H» у треї: налаштування, фрагменти тексту, винятки, вимкнення.'
    Write-Host 'Pause або подвійний Shift: скасувати виправлення чи перевести останнє слово вручну.'
    Write-Host "Видалити: $Dir\uninstall.cmd"
}

Install-LayoutFixer
