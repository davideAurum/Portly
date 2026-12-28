# `portly` on a PC that is not the main PC (ARCHITECTURE section 20, docs/design/cli-other-pcs.md):
# this PC is a connected device and talks to the main PC's Portly at its remote address.
#
# Dot-source after Common.ps1. Works in Windows PowerShell 5.1 and PowerShell 7+. Keep this file
# ASCII-only. The device secret is kept encrypted (per-user DPAPI), is sent only to the saved
# address and is never written to output or a log.

Set-StrictMode -Version 3.0

$PortlyDeviceCookie = '__Host-portly_device'
$PortlyEnrollCookie = '__Host-portly_enroll'

# 'https://host[:port]' (or http://localhost[:port], to try it on one PC) for a typed address, or
# $null for anything else: no path, query, fragment or credentials.
function ConvertTo-PtRemoteAddress {
    param([AllowEmptyString()][string]$Text)
    $value = "$Text".Trim()
    if ($value -notmatch '^https?://[^/?#@\\\s]+/?$') { return $null }
    $uri = $null
    if (-not [System.Uri]::TryCreate($value, [System.UriKind]::Absolute, [ref]$uri)) { return $null }
    if ($uri.Scheme -eq 'http' -and $uri.Host -ne 'localhost') { return $null }
    return "$($uri.Scheme)://$($uri.Authority)".ToLowerInvariant()
}

# Outside the data folder, so removing an old Portly there leaves this PC connected. Read from the
# variable (not GetFolderPath), so the self-checks can point it at a scratch folder.
function Get-PtConnectionPath {
    if (-not $env:LOCALAPPDATA) { throw 'Could not find your local application data folder (%LOCALAPPDATA%).' }
    return Join-Path $env:LOCALAPPDATA 'Portly-cli\connection.json'
}

function Save-PtConnection {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$Address,
        [Parameter(Mandatory)][string]$Label,
        [Parameter(Mandatory)][string]$Secret
    )
    $folder = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $folder)) { $null = New-Item -ItemType Directory -Path $folder -Force }
    $sealed = ConvertTo-SecureString -String $Secret -AsPlainText -Force | ConvertFrom-SecureString
    $json = [pscustomobject]@{ address = $Address; label = $Label; secret = $sealed } | ConvertTo-Json
    $temporary = "$Path.new"
    [System.IO.File]::WriteAllText($temporary, $json, (New-Object System.Text.UTF8Encoding($false)))
    Move-Item -LiteralPath $temporary -Destination $Path -Force
}

# $null without a file; else { Address; Label; Secret; Problem }. A file that cannot be read (broken,
# or written by another Windows user) gives Problem and no Secret, and is left where it is.
function Read-PtConnection {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try {
        $data = [System.IO.File]::ReadAllText($Path) | ConvertFrom-Json
        $address = ConvertTo-PtRemoteAddress "$(Get-PtProperty $data 'address')"
        if (-not $address) { throw 'it holds no usable address' }
        $secure = ConvertTo-SecureString -String "$(Get-PtProperty $data 'secret')"
        $secret = (New-Object System.Net.NetworkCredential('', $secure)).Password
        if (-not $secret) { throw 'it holds no device secret' }
        return [pscustomobject]@{ Address = $address; Label = "$(Get-PtProperty $data 'label')"; Secret = $secret; Problem = $null }
    } catch {
        return [pscustomobject]@{
            Address = $null; Label = $null; Secret = $null
            Problem = "The connection file $Path cannot be read (damaged, or written by another Windows user)."
        }
    }
}

function Remove-PtConnection {
    param([Parameter(Mandatory)][string]$Path)
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Force }
}

# One request to the main PC's remote address. Returns { Status; Json; SetCookies } ($Status 0:
# nothing answered; $Json $null when the body is not JSON). It never throws on an HTTP error status.
# No proxy, no redirects and no cookie container: the secret goes to this address only.
function Invoke-PtRemoteApi {
    param(
        [Parameter(Mandatory)][string]$Address,
        [Parameter(Mandatory)][ValidateSet('GET', 'POST', 'DELETE')][string]$Method,
        [Parameter(Mandatory)][string]$Path,
        [string]$Cookie = '',
        [string]$Body = '',
        [double]$TimeoutSeconds = 15
    )
    Add-Type -AssemblyName System.Net.Http
    $handler = New-Object System.Net.Http.HttpClientHandler
    $handler.UseProxy = $false
    $handler.AllowAutoRedirect = $false
    $handler.UseCookies = $false
    $client = New-Object System.Net.Http.HttpClient -ArgumentList $handler
    try {
        $client.Timeout = [System.TimeSpan]::FromSeconds($TimeoutSeconds)
        $request = New-Object System.Net.Http.HttpRequestMessage -ArgumentList ([System.Net.Http.HttpMethod]::new($Method)), "$Address$Path"
        $request.Headers.TryAddWithoutValidation('X-Portly', '1') | Out-Null
        $request.Headers.TryAddWithoutValidation('User-Agent', 'Portly-CLI (Windows)') | Out-Null
        if ($Cookie) { $request.Headers.TryAddWithoutValidation('Cookie', $Cookie) | Out-Null }
        if ($Method -eq 'POST') {
            $text = if ($Body) { $Body } else { '{}' }
            $request.Content = New-Object System.Net.Http.StringContent -ArgumentList $text, ([System.Text.Encoding]::UTF8), 'application/json'
        }
        $response = $client.SendAsync($request).GetAwaiter().GetResult()
        $answer = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $json = $null
        if ($answer.Length -gt 0) { try { $json = $answer | ConvertFrom-Json } catch { $json = $null } }
        $values = $null
        $setCookies = @()
        if ($response.Headers.TryGetValues('Set-Cookie', [ref]$values)) { $setCookies = @($values) }
        return [pscustomobject]@{ Status = [int]$response.StatusCode; Json = $json; SetCookies = $setCookies }
    } catch {
        return [pscustomobject]@{ Status = 0; Json = $null; SetCookies = @() }
    } finally {
        $client.Dispose()
    }
}

# The value a Set-Cookie header gives the cookie $Name, or $null.
function Get-PtCookieValue {
    param([AllowEmptyCollection()][string[]]$SetCookies, [Parameter(Mandatory)][string]$Name)
    foreach ($header in $SetCookies) {
        if ($header -match "^\s*$([regex]::Escape($Name))=([^;]+)") { return $Matches[1] }
    }
    return $null
}
