# Почему телефон не открывает стенд? Запуск из папки стенда:
#   powershell -ExecutionPolicy Bypass -File tools\check_phone.ps1
# Права администратора не нужны: скрипт только смотрит и ничего не меняет.

function Ok($t)   { Write-Host "  [OK] $t" -ForegroundColor Green }
function Bad($t)  { Write-Host "  [!!] $t" -ForegroundColor Red; $script:problems++ }
function Info($t) { Write-Host "       $t" }
$problems = 0

Write-Host "`n1. Стенд работает на этом компьютере?"
if ((Test-NetConnection 127.0.0.1 -Port 8000 -WarningAction SilentlyContinue).TcpTestSucceeded) { Ok "да, http://127.0.0.1:8000 отвечает" }
else { Bad "нет. Запустите Docker Desktop и в папке стенда: docker compose up -d"; exit }

Write-Host "`n2. Адрес для телефона"
$skip = 'vEthernet|WSL|Docker|Loopback|VirtualBox|VMware|Hyper-V'
$addrs = Get-NetIPAddress -AddressFamily IPv4 | Where-Object {
  $_.InterfaceAlias -notmatch $skip -and $_.IPAddress -notlike '169.254.*' -and $_.IPAddress -ne '127.0.0.1' -and
  (Get-NetAdapter -InterfaceIndex $_.InterfaceIndex -ErrorAction SilentlyContinue).Status -eq 'Up' }
$vpnNames = 'VPN|Amnezia|WireGuard|OpenVPN|TAP|TUN|Outline|Cisco|Fortinet|Radmin|ZeroTier|Tailscale|Hamachi'
$lan = $addrs | Where-Object { $_.InterfaceAlias -notmatch $vpnNames -and (Get-NetAdapter -InterfaceIndex $_.InterfaceIndex).InterfaceDescription -notmatch $vpnNames }
if (-not $lan) { Bad "не найдено подключение к Wi-Fi или кабелю. Подключите ноутбук к той же сети, что и телефон"; exit }
foreach ($a in $lan) { Ok "$($a.InterfaceAlias): откройте на телефоне  http://$($a.IPAddress):8000/phone" }
Info "Адреса 172.x от Docker, WSL и VPN телефону не подходят."

Write-Host "`n3. VPN"
$vpn = $addrs | Where-Object { $lan.IPAddress -notcontains $_.IPAddress }
if ($vpn) { Info ("Найдены подключения VPN: " + (($vpn | ForEach-Object InterfaceAlias) -join ', ')) }
foreach ($a in $lan) {
  $route = Find-NetRoute -RemoteIPAddress $a.IPAddress -ErrorAction SilentlyContinue | Where-Object { $_.InterfaceIndex } | Select-Object -First 1
  $reach = (Test-NetConnection $a.IPAddress -Port 8000 -WarningAction SilentlyContinue).TcpTestSucceeded
  if ($reach) { Ok "стенд отвечает по адресу $($a.IPAddress)" }
  elseif ($route -and $route.InterfaceIndex -ne $a.InterfaceIndex) {
    Bad "трафик в локальную сеть уходит в '$($route.InterfaceAlias)' (VPN). Выключите VPN или исключите в нём локальную сеть" }
  else { Bad "стенд не отвечает по адресу $($a.IPAddress). Перезапустите: docker compose down, затем docker compose up -d" }
}

Write-Host "`n4. Брандмауэр Windows"
foreach ($a in $lan) {
  $p = Get-NetConnectionProfile -InterfaceIndex $a.InterfaceIndex -ErrorAction SilentlyContinue
  if ($p) { Info "сеть '$($p.Name)' Windows считает: $(if ($p.NetworkCategory -eq 'Public') {'общедоступной'} else {'частной'})" }
}
$allow = Get-NetFirewallRule -DisplayName 'MSLU stand 8000' -ErrorAction SilentlyContinue | Where-Object { $_.Enabled -eq 'True' }
$block = Get-NetFirewallRule -DisplayName 'Docker Desktop Backend' -ErrorAction SilentlyContinue | Where-Object { $_.Enabled -eq 'True' -and $_.Action -eq 'Block' }
if ($block) { Bad "включено правило 'Docker Desktop Backend: Блокировать' для сетей: $(($block | ForEach-Object Profile) -join ', ')" }
if (-not $allow) { Bad "нет разрешения для порта 8000" }
if ($block -or -not $allow) { Info "Исправить: PowerShell от имени администратора, в папке стенда:"; Info "  powershell -ExecutionPolicy Bypass -File tools\open_firewall.ps1" }
else { Ok "порт 8000 открыт, блокирующих правил Docker нет" }

Write-Host "`n5. Что проверить на телефоне"
Info "- Wi-Fi включён и это та же сеть, что у ноутбука (мобильный интернет не подойдёт)."
Info "- Адрес начинается с http:// и заканчивается на :8000/phone."
Info "- В офисной, университетской или гостевой сети устройства часто не видят друг друга."
Info "  Тогда включите на телефоне раздачу интернета и подключите к ней ноутбук."

if ($problems -eq 0) { Write-Host "`nНа ноутбуке всё в порядке. Если телефон всё равно не открывает, дело в сети (пункт 5).`n" -ForegroundColor Green }
else { Write-Host "`nНайдено проблем: $problems. Исправьте отмеченные [!!] и запустите проверку снова.`n" -ForegroundColor Yellow }
