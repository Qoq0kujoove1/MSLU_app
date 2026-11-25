# Собирает веб-версию Flutter-приложения (mobile/) и кладёт её в стенд: backend/web/flutter.
# После этого приложение открывается со стенда по адресу http://<стенд>:8000/app/
# (тот же адрес, что у API, поэтому CORS не нужен). Затем пересобрать стенд: docker compose up --build -d
# Запуск: powershell -ExecutionPolicy Bypass -File tools\build_flutter.ps1
$ErrorActionPreference = 'Stop'
$stand = Split-Path -Parent $PSScriptRoot
$mobile = Join-Path (Split-Path -Parent $stand) 'mobile'
$flutter = (Get-Command flutter -ErrorAction SilentlyContinue).Source
if (-not $flutter) { $flutter = Join-Path $env:USERPROFILE 'dev\flutter\bin\flutter.bat' }
if (-not (Test-Path $flutter)) { throw "Не найден Flutter SDK: поставьте его или добавьте flutter в PATH" }

Push-Location $mobile
try {
    # номер сборки — время сборки: он же в version.json; открытое приложение сравнивает их и предлагает «Обновить»
    $build = [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    & $flutter build web --release --base-href /app/ --no-web-resources-cdn --build-number $build --dart-define=MSLU_BUILD=$build
    if ($LASTEXITCODE -ne 0) { throw "flutter build web завершился с ошибкой" }
} finally { Pop-Location }

$out = Join-Path $stand 'backend\web\flutter'
if (Test-Path $out) { Remove-Item -Recurse -Force $out }
Copy-Item -Recurse (Join-Path $mobile 'build\web') $out
Write-Host "Готово: $out. Пересоберите стенд (docker compose up --build -d) и откройте /app/"
