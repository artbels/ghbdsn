# Живий тест LayoutFixer: тимчасово вимикає фільтр програмних натискань, проганяє e2e-test.ahk
# у власному віконці та на тестовій сторінці Chrome, знімає діагностику й повертає все як було.
# Запуск: powershell -File run-live-test.ps1 [gui|chrome|both] [сценарії через кому]
param([string]$Target = "both", [string]$Only = "")

$root = Split-Path $PSScriptRoot -Parent
$ahk = "C:\Program Files\AutoHotkey\v2\AutoHotkey64.exe"
$ini = Join-Path $root "settings.ini"
$orig = [IO.File]::ReadAllText($ini, [Text.Encoding]::UTF8)

# Запускаємо через Провідник, а не напряму. Процес, запущений напряму, належить до дерева процесів того,
# хто запустив тест (наприклад, застосунку Claude), і гине разом із ним: так LayoutFixer зник із трею
# 14.11.2026, коли Claude оновився й перезапустився.
function Restart-Fixer {
    Start-Process -FilePath explorer.exe -ArgumentList "`"$root\LayoutFixer.ahk`""
    Start-Sleep -Seconds 4
}

function Run-Mode([string]$mode) {
    $res = Join-Path $PSScriptRoot "e2e-result-$mode.txt"
    Remove-Item $res -ErrorAction SilentlyContinue
    $args = @("/ErrorStdOut", "`"$PSScriptRoot\e2e-test.ahk`"", "`"$res`"", $mode)
    if ($Only) { $args += $Only }
    $p = Start-Process -FilePath $ahk -ArgumentList $args -Wait -PassThru -RedirectStandardError "$env:TEMP\lf-e2e-err.txt"
    "=== $mode (exit $($p.ExitCode))"
    Get-Content "$env:TEMP\lf-e2e-err.txt" -ErrorAction SilentlyContinue
    if (Test-Path $res) { Get-Content $res -Encoding UTF8; Remove-Item $res } else { "no result file" }
}

try {
    [IO.File]::WriteAllText($ini, ($orig -replace '(?m)^ignore_injected=1', 'ignore_injected=0'), (New-Object Text.UTF8Encoding($false)))
    Restart-Fixer
    if ($Target -eq "gui" -or $Target -eq "both") { Run-Mode "gui" }
    if ($Target -eq "chrome" -or $Target -eq "both") { Run-Mode "chrome" }
    Remove-Item (Join-Path $root "diag.txt") -ErrorAction SilentlyContinue
    Start-Process -FilePath $ahk -ArgumentList "`"$PSScriptRoot\dump-diag.ahk`"" -Wait
    Start-Sleep -Milliseconds 800
    "=== diag"
    if (Test-Path (Join-Path $root "diag.txt")) { Get-Content (Join-Path $root "diag.txt") -Encoding UTF8 | Select-Object -Last 90 }
}
finally {
    [IO.File]::WriteAllText($ini, $orig, (New-Object Text.UTF8Encoding($false)))
    Restart-Fixer
    "=== restored: " + ((Get-Content $ini -Encoding UTF8 | Select-String '^ignore_injected').Line)
    if (Test-Path (Join-Path $root "exceptions.txt")) { "exceptions.txt exists:"; Get-Content (Join-Path $root "exceptions.txt") -Encoding UTF8 }
}
