# Открывает стенд (порт 8000) для телефона в той же сети Wi-Fi.
# Запуск: PowerShell от имени администратора →
#   powershell -ExecutionPolicy Bypass -File tools\open_firewall.ps1
#
# Зачем: Windows считает раздачу с телефона «общедоступной» сетью, а правило
# «Docker Desktop Backend» для таких сетей стоит в режиме «Блокировать».
# Скрипт выключает эти блокирующие правила и разрешает входящие подключения
# только на порт 8000. Остальные порты (в том числе база на 5433) по-прежнему
# закрыты: для неразрешённых подключений действует запрет по умолчанию.
#
# Вернуть как было:
#   Remove-NetFirewallRule -DisplayName 'MSLU stand 8000'
#   Get-NetFirewallRule -DisplayName 'Docker Desktop Backend' | Where-Object Action -eq Block | Enable-NetFirewallRule

Get-NetFirewallRule -DisplayName 'Docker Desktop Backend' -ErrorAction SilentlyContinue |
  Where-Object { $_.Action -eq 'Block' } | Disable-NetFirewallRule
if (-not (Get-NetFirewallRule -DisplayName 'MSLU stand 8000' -ErrorAction SilentlyContinue)) {
  New-NetFirewallRule -DisplayName 'MSLU stand 8000' -Direction Inbound -Protocol TCP -LocalPort 8000 -Action Allow -Profile Any | Out-Null
}
Get-NetFirewallRule -DisplayName 'Docker Desktop Backend', 'MSLU stand 8000' | Format-Table DisplayName, Enabled, Action, Profile
