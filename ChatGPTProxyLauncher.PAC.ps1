$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

function Get-LocalHttpProxy([object]$Value) {
    $raw = ([string]$Value).Trim()
    $match = [regex]::Match($raw, '^(?:http://)?(?:localhost|127\.0\.0\.1|\[::1\]):([0-9]{1,5})/?$', 'IgnoreCase')
    if (!$match.Success) { return }
    $port = [int]$match.Groups[1].Value
    if ($port -lt 1 -or $port -gt 65535) { return }
    if ($raw -notmatch '^http://') { $raw = 'http://' + $raw }
    return $raw.TrimEnd('/')
}

function Get-ManualHttpsProxy([string]$Value) {
    foreach ($part in ($Value -split ';')) {
        if ($part -match '^\s*https\s*=\s*(.*)$') { return Get-LocalHttpProxy $Matches[1] }
    }
    if ($Value -notmatch '[=;]') { return Get-LocalHttpProxy $Value }
}

function Get-OsProxy { return [System.Net.WebRequest]::GetSystemWebProxy() }

function Get-RouteCandidates([object]$Config, [uri[]]$Targets) {
    $settings = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    $system = Get-OsProxy
    $routes = foreach ($target in $Targets) {
        try {
            $result = $system.GetProxy($target)
            if (!$result -or $result -eq $target) { 'DIRECT' }
            elseif ($result.Scheme -eq 'http' -and !$result.UserInfo -and $result.AbsolutePath -eq '/' -and !$result.Query -and !$result.Fragment) {
                $proxyHost = $result.Host
                if ($proxyHost -eq '[0000:0000:0000:0000:0000:0000:0000:0001]') { $proxyHost = '[::1]' }
                $local = Get-LocalHttpProxy ("http://${proxyHost}:" + $result.Port)
                if ($local) { $local } else { 'UNSUPPORTED' }
            } else { 'UNSUPPORTED' }
        } catch { 'UNRESOLVED' }
    }
    $localRoutes = @($routes | Where-Object { $_ -like 'http://*' })
    if ($settings.AutoConfigURL) {
        [Console]::WriteLine("Windows PAC routes for OpenAI: " + ($routes -join ', '))
    } else {
        [Console]::WriteLine("Windows proxy routes for OpenAI: " + ($routes -join ', '))
    }
    $manual = if ($settings.ProxyEnable -eq 1) { Get-ManualHttpsProxy $settings.ProxyServer }
    $explicit = if ($Config -and $Config.localHttpProxy) { Get-LocalHttpProxy $Config.localHttpProxy }
    if ($Config -and $Config.localHttpProxy -and !$explicit) { throw 'localHttpProxy must be an HTTP or mixed loopback endpoint with an explicit port.' }
    $seen = @{}
    foreach ($candidate in @($localRoutes) + @($manual, $explicit)) {
        if ($candidate -and !$seen.ContainsKey($candidate)) {
            $seen[$candidate] = $true
            $candidate
        }
    }
    if (@($routes | Where-Object { $_ -eq 'DIRECT' }).Count -eq $Targets.Count) { 'DIRECT' }
}

function Find-WorkingRoute([object]$Config, [uri[]]$Targets) {
    foreach ($route in (Get-RouteCandidates $Config $Targets)) {
        $proxyArgs = if ($route -eq 'DIRECT') { @('--noproxy','*') } else { @('--proxy',$route,'--noproxy','localhost,127.0.0.1,::1') }
        $opts = @('-q','--http1.1','--connect-timeout','4','--max-time','7','-s','-o','NUL','-w','%{http_code}')
        $status = & $curl @opts @proxyArgs -H 'Content-Type: application/x-www-form-urlencoded' --data 'grant_type=diagnostic_invalid' $Targets[0].AbsoluteUri
        $ok = $LASTEXITCODE -eq 0 -and $status -eq '400'
        [Console]::WriteLine("OAuth probe ($route): HTTP $status")
        if (!$ok) { continue }
        $status = & $curl @opts @proxyArgs --head $Targets[1].AbsoluteUri
        $ok = $LASTEXITCODE -eq 0 -and $status -match '^[234][0-9]{2}$' -and $status -ne '407'
        [Console]::WriteLine("ChatGPT HTTPS probe ($route): HTTP $status")
        if ($ok) { return $route }
    }
}

function Start-ConfiguredClient([object]$Config) {
    if (!$Config -or !$Config.proxyClientExe) { return $false }
    $path = [Environment]::ExpandEnvironmentVariables([string]$Config.proxyClientExe)
    if ($path -notmatch '^[a-z]:\\' -or [IO.Path]::GetExtension($path) -ne '.exe' -or
        !(Test-Path -LiteralPath $path -PathType Leaf)) { throw 'proxyClientExe must point to an existing local .exe by absolute path.' }
    $processName = [IO.Path]::GetFileNameWithoutExtension($path)
    if (Get-Process -Name $processName -ErrorAction SilentlyContinue) { return $false }
    [Console]::WriteLine("Starting configured proxy client: $processName")
    Start-Process -FilePath $path -WorkingDirectory ([IO.Path]::GetDirectoryName($path))
    return $true
}

if ($functionsOnly) { return }
try {
    $config = $null
    $configPath = Join-Path $launcherDirectory 'ChatGPTProxyLauncher.local.json'
    if (Test-Path -LiteralPath $configPath -PathType Leaf) {
        $config = Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json
    }
    $curl = Join-Path ([Environment]::SystemDirectory) 'curl.exe'
    if (!(Test-Path -LiteralPath $curl -PathType Leaf)) { throw 'Windows curl.exe was not found.' }
    $targets = @([uri]'https://auth.openai.com/oauth/token', [uri]'https://chatgpt.com/')
    $route = Find-WorkingRoute $config $targets
    if (!$route -and !$checkOnly -and (Start-ConfiguredClient $config)) {
        for ($attempt = 0; $attempt -lt 3 -and !$route; $attempt++) {
            Start-Sleep -Seconds 2
            $route = Find-WorkingRoute $config $targets
        }
    }
    if (!$route) { throw 'No working route. Check the proxy client, PAC/Rule settings, and its local HTTP/mixed port.' }
    [Console]::WriteLine("Selected route: $route")
    if ($checkOnly) { exit 0 }
    $package = Get-AppxPackage -Name OpenAI.Codex | Select-Object -First 1
    if (!$package.InstallLocation) { throw 'Codex package not found for this Windows user.' }
    $exe = Join-Path $package.InstallLocation 'app\ChatGPT.exe'
    if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw 'Codex executable not found.' }
    $proxy = if ($route -eq 'DIRECT') { $null } else { $route }
    foreach ($name in @('HTTP_PROXY','HTTPS_PROXY','ALL_PROXY')) {
        [Environment]::SetEnvironmentVariable($name,$proxy,'Process')
    }
    [Environment]::SetEnvironmentVariable('NO_PROXY','localhost,127.0.0.1,::1','Process')
    [Console]::WriteLine('If Codex is already open, fully quit it first for the new process settings to take effect.')
    Start-Process -FilePath $exe
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
