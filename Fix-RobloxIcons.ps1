#Requires -Version 5.1
<#
.SYNOPSIS
    Roblox Icon Fixer — диагностика и исправление загрузки иконок плейсов и аватаров в Roblox (Windows).
#>

[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

$script:HostsPath = "$env:SystemRoot\System32\drivers\etc\hosts"
$script:HostsMarker = "# roblox-icon-fixer"

function Test-IsAdmin {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-HostsFixStatus {
    if (-not (Test-Path $script:HostsPath)) { return $null }
    $match = Get-Content -Path $script:HostsPath -ErrorAction SilentlyContinue |
        Where-Object { $_ -match [regex]::Escape($script:HostsMarker) } |
        Select-Object -First 1
    return $match
}

function Test-RobloxCdn {
    Write-Host "`n=== Диагностика сети и CDN Roblox ===" -ForegroundColor Cyan

    $dnsServers = Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction SilentlyContinue |
        Where-Object { $_.ServerAddresses.Count -gt 0 } |
        ForEach-Object { "$($_.InterfaceAlias): $($_.ServerAddresses -join ', ')" }

    if ($dnsServers) {
        Write-Host "Текущие DNS:" -ForegroundColor DarkCyan
        $dnsServers | ForEach-Object { Write-Host "  $_" -ForegroundColor Gray }
    }

    $apiUrl = "https://thumbnails.roblox.com/v1/games/icons?universeIds=13058&size=150x150&format=Png&isCircular=false"
    $realImageUrl = $null
    Write-Host "`n[API миниатюр] thumbnails.roblox.com" -ForegroundColor Yellow
    try {
        $resp = Invoke-RestMethod -Uri $apiUrl -TimeoutSec 5 -UseBasicParsing
        if ($resp.data -and $resp.data[0].imageUrl) {
            $realImageUrl = $resp.data[0].imageUrl
            Write-Host "  API: OK (получен URL: $realImageUrl)" -ForegroundColor Green
        }
        else {
            Write-Host "  API: Ответ получен, но imageUrl пустой." -ForegroundColor Yellow
        }
    }
    catch {
        Write-Host "  API: ОШИБКА ($($_.Exception.Message))" -ForegroundColor Red
    }

    $targets = @(
        @{ Name = "CDN картинок (tr)"; Host = "tr.rbxcdn.com"; Url = "https://tr.rbxcdn.com/" },
        @{ Name = "CDN картинок (t0)"; Host = "t0.rbxcdn.com"; Url = "https://t0.rbxcdn.com/" }
    )
    if ($realImageUrl) {
        $uri = [Uri]$realImageUrl
        $targets += @{ Name = "Реальная иконка"; Host = $uri.Host; Url = $realImageUrl }
    }

    $cdnBlocked = $false

    foreach ($t in $targets) {
        Write-Host "`n[$($t.Name)] $($t.Host)" -ForegroundColor Yellow

        try {
            $ips = [System.Net.Dns]::GetHostAddresses($t.Host) | ForEach-Object { $_.IPAddressToString }
            Write-Host "  DNS: OK ($($ips -join ', '))" -ForegroundColor Green
        }
        catch {
            Write-Host "  DNS: ОШИБКА ($($_.Exception.Message))" -ForegroundColor Red
            $cdnBlocked = $true
            continue
        }

        try {
            $req = [System.Net.HttpWebRequest]::Create($t.Url)
            $req.Method = "GET"
            $req.Timeout = 5000
            $req.UserAgent = "Mozilla/5.0"
            $resp = $req.GetResponse()
            $code = [int]$resp.StatusCode
            $resp.Close()
            Write-Host "  HTTPS: OK (HTTP $code)" -ForegroundColor Green
        }
        catch [System.Net.WebException] {
            if ($_.Exception.Response) {
                $code = [int]$_.Exception.Response.StatusCode
                Write-Host "  HTTPS: Сервер отвечает (HTTP $code)" -ForegroundColor Green
            }
            else {
                Write-Host "  HTTPS: НЕТ ОТВЕТА ($($_.Exception.Message))" -ForegroundColor Red
                $cdnBlocked = $true
            }
        }
        catch {
            Write-Host "  HTTPS: ОШИБКА ($($_.Exception.Message))" -ForegroundColor Red
            $cdnBlocked = $true
        }
    }

    Write-Host ""
    if ($cdnBlocked) {
        Write-Host "[Проверка DoH (DNS через HTTPS)]" -ForegroundColor Cyan
        try {
            $doh = Invoke-RestMethod -Uri "https://dns.google/resolve?name=tr.rbxcdn.com&type=A" -TimeoutSec 5 -UseBasicParsing
            $ips = ($doh.Answer | Where-Object { $_.type -eq 1 } | ForEach-Object { $_.data })
            if ($ips) {
                Write-Host "  DoH (dns.google): OK ($($ips -join ', '))" -ForegroundColor Green
                Write-Host "  Подсказка: включите 'DNS через HTTPS (DoH)' в настройках Windows 11 или используйте пункт 5." -ForegroundColor Yellow
            }
            else {
                Write-Host "  DoH (dns.google): A-запись не возвращена (Status: $($doh.Status))." -ForegroundColor Yellow
                Write-Host "  Подсказка: попробуйте пункт 5 (привязать tr.rbxcdn.com к рабочему IP от t0.rbxcdn.com)." -ForegroundColor Yellow
            }
        }
        catch {
            Write-Host "  DoH (dns.google): недоступен ($($_.Exception.Message))" -ForegroundColor Red
        }
    }
    else {
        Write-Host "[OK] Реальная иконка и серверы картинок Roblox доступны." -ForegroundColor Green
    }
}

function Clear-RobloxCache {
    Write-Host "`n=== Очистка кэша Roblox и DNS ===" -ForegroundColor Cyan

    $procs = Get-Process -Name "RobloxPlayerBeta", "RobloxPlayerLauncher" -ErrorAction SilentlyContinue
    if ($procs) {
        Write-Host "Закрытие запущенного Roblox..." -ForegroundColor Yellow
        $procs | Stop-Process -Force -ErrorAction SilentlyContinue
        Start-Sleep -Seconds 1
    }

    $cachePaths = @(
        "$env:LOCALAPPDATA\Roblox\Downloads",
        "$env:LOCALAPPDATA\Roblox\http",
        "$env:LOCALAPPDATA\Temp\Roblox"
    )

    foreach ($path in $cachePaths) {
        if (Test-Path $path) {
            try {
                Remove-Item -Path "$path\*" -Recurse -Force -ErrorAction SilentlyContinue
                Write-Host "  Очищено: $path" -ForegroundColor Green
            }
            catch {
                Write-Host "  Не удалось полностью очистить: $path" -ForegroundColor Yellow
            }
        }
        else {
            Write-Host "  Пропущено (не найдено): $path" -ForegroundColor DarkGray
        }
    }

    Write-Host "Сброс кэша DNS (ipconfig /flushdns)..." -ForegroundColor Yellow
    $null = ipconfig /flushdns
    Write-Host "[OK] Кэш очищен." -ForegroundColor Green
}

function Set-PublicDns {
    param([switch]$Reset)

    if (-not (Test-IsAdmin)) {
        Write-Host "`n[!] Для изменения DNS требуются права администратора." -ForegroundColor Red
        Write-Host "    Нажмите правой кнопкой по run.bat -> 'Запуск от имени администратора'." -ForegroundColor Yellow
        return
    }

    $adapters = Get-NetAdapter | Where-Object { $_.Status -eq 'Up' -and $_.Virtual -eq $false }
    if (-not $adapters) {
        Write-Host "`n[!] Активные сетевые адаптеры не найдены." -ForegroundColor Red
        return
    }

    foreach ($adapter in $adapters) {
        if ($Reset) {
            Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ResetServerAddresses
            Write-Host "  [$($adapter.Name)] DNS сброшен на автоматический (DHCP)." -ForegroundColor Green
        }
        else {
            Set-DnsClientServerAddress -InterfaceIndex $adapter.ifIndex -ServerAddresses ("1.1.1.1", "8.8.8.8")
            Write-Host "  [$($adapter.Name)] Установлен DNS: 1.1.1.1, 8.8.8.8" -ForegroundColor Green
        }
    }

    $null = ipconfig /flushdns
    Write-Host "[OK] Готово." -ForegroundColor Green
}

function Set-RobloxHosts {
    param([switch]$Remove)

    if (-not (Test-IsAdmin)) {
        Write-Host "`n[!] Для изменения файла hosts требуются права администратора." -ForegroundColor Red
        Write-Host "    Нажмите правой кнопкой по run.bat -> 'Запуск от имени администратора'." -ForegroundColor Yellow
        return
    }

    if (-not (Test-Path "$($script:HostsPath).bak")) {
        Copy-Item -Path $script:HostsPath -Destination "$($script:HostsPath).bak" -Force
    }

    $lines = Get-Content -Path $script:HostsPath -Encoding UTF8 |
        Where-Object { $_ -notmatch [regex]::Escape($script:HostsMarker) }

    if ($Remove) {
        Set-Content -Path $script:HostsPath -Value $lines -Encoding ASCII
        $null = ipconfig /flushdns
        Write-Host "[OK] Запись из hosts удалена." -ForegroundColor Green
        return
    }

    try {
        $t0Ips = [System.Net.Dns]::GetHostAddresses("t0.rbxcdn.com") |
            Where-Object { $_.AddressFamily -eq [System.Net.Sockets.AddressFamily]::InterNetwork } |
            ForEach-Object { $_.IPAddressToString }
    }
    catch {
        Write-Host "[!] Не удалось получить IP для t0.rbxcdn.com." -ForegroundColor Red
        return
    }

    if (-not $t0Ips -or $t0Ips.Count -eq 0) {
        Write-Host "[!] IPv4-адрес для t0.rbxcdn.com не найден." -ForegroundColor Red
        return
    }

    $ip = $t0Ips[0]
    $lines += "$ip tr.rbxcdn.com $($script:HostsMarker)"
    Set-Content -Path $script:HostsPath -Value $lines -Encoding ASCII
    $null = ipconfig /flushdns
    Write-Host "[OK] В hosts добавлено: $ip tr.rbxcdn.com" -ForegroundColor Green

    Write-Host "Проверка загрузки реальной иконки..." -ForegroundColor Yellow
    try {
        $api = Invoke-RestMethod -Uri "https://thumbnails.roblox.com/v1/games/icons?universeIds=13058&size=150x150&format=Png&isCircular=false" -TimeoutSec 5 -UseBasicParsing
        $imgUrl = $api.data[0].imageUrl
        $resp = Invoke-WebRequest -Uri $imgUrl -TimeoutSec 5 -UseBasicParsing
        Write-Host "[OK] Иконка успешно загружена! (HTTP $($resp.StatusCode), $($resp.RawContentLength) байт)" -ForegroundColor Green
    }
    catch {
        Write-Host "[!] Загрузка не удалась: $($_.Exception.Message)" -ForegroundColor Red
    }
}

function Invoke-AutoFix {
    Write-Host "`n=== Автоматическое исправление ===" -ForegroundColor Cyan
    Clear-RobloxCache
    Set-RobloxHosts
}

function Show-Menu {
    while ($true) {
        $isAdmin = Test-IsAdmin
        $hostsFix = Get-HostsFixStatus

        Write-Host "`n=============================================" -ForegroundColor Cyan
        Write-Host "         Roblox Icon Fixer (Windows)         " -ForegroundColor Cyan
        Write-Host "=============================================" -ForegroundColor Cyan
        if ($isAdmin) {
            Write-Host "  Права: Администратор" -ForegroundColor Green
        }
        else {
            Write-Host "  Права: Обычные (для пунктов 3-7 нужен Админ)" -ForegroundColor Yellow
        }
        if ($hostsFix) {
            Write-Host "  hosts: Активен ($hostsFix)" -ForegroundColor Green
        }
        else {
            Write-Host "  hosts: Не изменён" -ForegroundColor DarkGray
        }
        Write-Host "---------------------------------------------" -ForegroundColor DarkGray
        Write-Host "1. Диагностика сети и CDN Roblox"
        Write-Host "2. Очистить кэш Roblox и кэш DNS"
        Write-Host "3. Установить DNS 1.1.1.1 / 8.8.8.8       [Админ]"
        Write-Host "4. Сбросить DNS на автоматический (DHCP)  [Админ]"
        Write-Host "5. Привязать tr.rbxcdn.com в hosts        [Админ]"
        Write-Host "6. Удалить привязку tr.rbxcdn.com из hosts[Админ]"
        Write-Host "7. Автоисправление (кэш + hosts)          [Админ]"
        Write-Host "0. Выход"

        $choice = Read-Host "`nВыберите действие (0-7)"
        switch ($choice) {
            "1" { Test-RobloxCdn }
            "2" { Clear-RobloxCache }
            "3" { Set-PublicDns }
            "4" { Set-PublicDns -Reset }
            "5" { Set-RobloxHosts }
            "6" { Set-RobloxHosts -Remove }
            "7" { Invoke-AutoFix }
            "0" { return }
            default { Write-Host "Неверный выбор." -ForegroundColor Red }
        }
    }
}

Show-Menu
