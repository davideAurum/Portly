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

# Why an answer was not the expected one, for "... <this>".
function Format-PtRemoteStatus {
    param([Parameter(Mandatory)]$Response)
    if ($Response.Status -eq 0) { return 'nothing answered' }
    return "HTTP $($Response.Status)"
}

# portly connect <address> [--name <label>]: asks the main PC to let this one in, waits for the
# approval there and saves the device secret. Nothing is saved unless it is approved.
function Invoke-PtConnect {
    param(
        [AllowEmptyCollection()][string[]]$Options,
        [Parameter(Mandatory)][string]$Path,
        [switch]$HasTask,
        [double]$PollSeconds = 2
    )
    $usage = 'Usage: portly connect https://<pc>.<tailnet>.ts.net [--name <label>]'
    $typed = $null
    $label = "$env:COMPUTERNAME command line"
    for ($i = 0; $i -lt $Options.Count; $i++) {
        if ($Options[$i].ToLowerInvariant() -eq '--name') {
            if ($i + 1 -ge $Options.Count) { Write-PtFailure $usage; return 2 }
            $i++
            $label = $Options[$i]
        } elseif ($Options[$i].StartsWith('--')) {
            Write-PtFailure "Unknown option '$($Options[$i])'."
            return 2
        } elseif ($null -eq $typed) {
            $typed = $Options[$i]
        } else {
            Write-PtFailure $usage
            return 2
        }
    }
    $label = ($label -replace '\p{C}', '').Trim()
    if ($label.Length -gt 60) { $label = $label.Substring(0, 60).Trim() }
    if ($null -eq $typed -or -not $label) { Write-PtFailure $usage; return 2 }
    $address = ConvertTo-PtRemoteAddress $typed
    if (-not $address) {
        Write-PtFailure "'$typed' is not the main PC's address: https://<pc>.<tailnet>.ts.net, with no path."
        return 2
    }
    if ($HasTask) {
        Write-PtFailure "This PC runs Portly itself (it has the '$PortlyTaskName' task). portly connect is for another PC."
        return 1
    }
    if (Test-Path -LiteralPath $Path) {
        Write-PtFailure 'This PC already has a connection. Run portly disconnect first.'
        return 1
    }

    $health = Invoke-PtRemoteApi -Address $address -Method GET -Path '/api/health'
    # The gate answers 403 before it looks at the path: a Host it does not take on that port.
    if ($health.Status -eq 403) {
        Write-PtFailure "Portly refused $address (HTTP 403). On the main PC, point the proxy at the remote port (tailscale serve --bg 5758) and check that PORTLY_REMOTE_ORIGIN is this address."
        return 1
    }
    if ($health.Status -ne 200) {
        Write-PtFailure "Portly is not reachable at $address ($(Format-PtRemoteStatus $health)). Is the main PC on, and is Tailscale connected here?"
        return 1
    }
    if ((Get-PtProperty $health.Json 'app') -ne 'portly') {
        Write-PtFailure "$address answered, but it is not Portly."
        return 1
    }
    if (-not (Get-PtProperty $health.Json 'remote')) {
        Write-PtFailure "$address reaches Portly's own port, which is for the main PC only. Point the proxy there at the remote port instead: tailscale serve --bg 5758"
        return 1
    }

    $asked = Invoke-PtRemoteApi -Address $address -Method POST -Path '/api/devices/requests' -Body ([pscustomobject]@{ label = $label } | ConvertTo-Json -Compress)
    $enroll = Get-PtCookieValue -SetCookies $asked.SetCookies -Name $PortlyEnrollCookie
    if ($asked.Status -eq 429) {
        Write-PtFailure 'Too many requests are waiting for approval on the main PC. Answer or deny one there, or try again in 10 minutes.'
        return 1
    }
    if ($asked.Status -ne 201 -or -not $enroll) {
        Write-PtFailure "The main PC's Portly did not take the request ($(Format-PtRemoteStatus $asked)). Are other PCs switched on there (PORTLY_REMOTE_ORIGIN)?"
        return 1
    }
    $code = "$(Get-PtProperty $asked.Json 'code')"
    Write-PtField 'Code' $code
    Write-PtInfo "On the main PC, check the code and approve: Settings > Devices, or portly devices approve $code"
    Write-PtInfo 'Waiting (up to 10 minutes; Ctrl+C gives up)...'

    # This PC's own clock: the server says 'expired' first, after its 10 minutes.
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    while ($watch.Elapsed.TotalSeconds -lt 630) {
        $poll = Invoke-PtRemoteApi -Address $address -Method GET -Path '/api/devices/requests/current' -Cookie "$PortlyEnrollCookie=$enroll"
        if ($poll.Status -eq 200) {
            switch ("$(Get-PtProperty $poll.Json 'status')") {
                'approved' {
                    $secret = Get-PtCookieValue -SetCookies $poll.SetCookies -Name $PortlyDeviceCookie
                    if (-not $secret) { Write-PtFailure 'The main PC approved the request but sent no login. Try again.'; return 1 }
                    Save-PtConnection -Path $Path -Address $address -Label $label -Secret $secret
                    Write-PtOk "Connected to $address. portly status, devices and update now act on the main PC."
                    return 0
                }
                'denied' { Write-PtFailure 'The request was denied on the main PC.'; return 1 }
                'expired' { Write-PtFailure 'The request expired before anyone approved it. Run portly connect again.'; return 1 }
            }
        } elseif ($poll.Status -ne 0 -and $poll.Status -lt 500) {
            Write-PtFailure "The main PC's Portly lost the request ($(Format-PtRemoteStatus $poll)). Run portly connect again."
            return 1
        }
        Start-Sleep -Milliseconds ([int]($PollSeconds * 1000))
    }
    Write-PtFailure 'No answer within 10 minutes. Run portly connect again.'
    return 1
}

# portly disconnect: removes this PC on the main PC (best effort) and then the connection file.
function Invoke-PtDisconnect {
    param([AllowEmptyCollection()][string[]]$Options, [Parameter(Mandatory)][string]$Path)
    if ($Options.Count -gt 0) { Write-PtFailure 'disconnect takes no options.'; return 2 }
    $connection = Read-PtConnection -Path $Path
    if ($null -eq $connection) { Write-PtInfo 'This PC is not connected to a main PC.'; return 0 }
    $removed = $false
    if (-not $connection.Problem) {
        $answer = Invoke-PtRemoteApi -Address $connection.Address -Method DELETE -Path '/api/device' -Cookie "$PortlyDeviceCookie=$($connection.Secret)"
        # 401: the main PC no longer knows this device.
        $removed = $answer.Status -in 204, 401
    }
    Remove-PtConnection -Path $Path
    Write-PtOk 'Disconnected: this PC has forgotten the main PC.'
    if (-not $removed) { Write-PtWarn 'The main PC could not be told. Remove this PC there in Settings > Devices.' }
    return 0
}

# Says why a request to the main PC did not work.
function Write-PtRemoteFailure {
    param([Parameter(Mandatory)]$Response, [Parameter(Mandatory)][string]$Address)
    if ($Response.Status -eq 0) {
        Write-PtFailure "Portly on the main PC is not reachable at $Address. Is it on, and is Tailscale connected here?"
    } elseif ($Response.Status -in 502, 503, 504 -and -not (Get-PtProperty (Get-PtProperty $Response.Json 'error') 'code')) {
        Write-PtFailure "The main PC answers at $Address, but its Portly is not running (HTTP $($Response.Status)). Run portly start on the main PC."
    } elseif ($Response.Status -eq 401) {
        Write-PtFailure "The main PC no longer knows this PC (removed there, or unused for 30 days). Run portly disconnect, then portly connect $Address."
    } else {
        Write-PtFailure "Portly on the main PC did not answer as expected (HTTP $($Response.Status)) at $Address."
    }
}

# True when the connection file could be read; else says what to do.
function Test-PtConnectionUsable {
    param([Parameter(Mandatory)]$Connection)
    if (-not $Connection.Problem) { return $true }
    Write-PtFailure "$($Connection.Problem) Run portly disconnect, then portly connect <address>."
    return $false
}

# One request to the main PC as this device.
function Invoke-PtDeviceApi {
    param(
        [Parameter(Mandatory)]$Connection,
        [Parameter(Mandatory)][string]$Method,
        [Parameter(Mandatory)][string]$Path,
        [string]$Body = ''
    )
    return Invoke-PtRemoteApi -Address $Connection.Address -Method $Method -Path $Path -Body $Body -Cookie "$PortlyDeviceCookie=$($Connection.Secret)"
}

# The hub's name: the first part of its host name, or the whole of an IP address.
function Get-PtHubName {
    param([Parameter(Mandatory)][string]$Address)
    $hostName = ([System.Uri]$Address).Host
    if ($hostName -match '^[\d.]+$|:') { return $hostName }
    return $hostName.Split('.')[0]
}

# portly status on a connected PC: the hub's state (Healthy, Errors or Not detected) for the line
# above, then this PC, then the hub. Exit 0 only when healthy.
function Invoke-PtRemoteStatus {
    param([Parameter(Mandatory)]$Connection, [AllowEmptyCollection()][string[]]$Options, [scriptblock]$Banner)
    if ($Options.Count -gt 0) {
        Write-PtFailure "'$($Options[0])' is for this PC's own Portly; on a connected PC, portly status takes no options."
        return 2
    }

    # Everything is asked first, so the line above can say how it went.
    $state = 'Errors'
    $link = 'Not connected'
    $failed = $null
    $health = $null
    $vault = ''
    $update = $null
    $devices = $null
    if (-not $Connection.Problem) {
        $answer = Invoke-PtRemoteApi -Address $Connection.Address -Method GET -Path '/api/health'
        if ($answer.Status -eq 200 -and (Get-PtProperty $answer.Json 'app') -eq 'portly') {
            $health = $answer
            $vault = "$(Get-PtProperty $health.Json 'vault')"
            $self = Invoke-PtDeviceApi -Connection $Connection -Method GET -Path '/api/device'
            if ($self.Status -eq 200) {
                $link = 'Connected to hub'
                $state = 'Healthy'
                $update = Invoke-PtDeviceApi -Connection $Connection -Method GET -Path '/api/update'
                $devices = Invoke-PtDeviceApi -Connection $Connection -Method GET -Path '/api/devices'
                foreach ($asked in $update, $devices) {
                    if ($asked.Status -ne 200) { $state = 'Errors'; $failed = $asked }
                }
                if ($vault -ne 'ready') { $state = 'Errors' }
            } else {
                if ($self.Status -eq 401) { $link = 'Not recognised by the hub' }
                $failed = $self
            }
        } else {
            $failed = $answer
            # No answer, a proxy with no Portly behind it, or something that is not Portly.
            $own = Get-PtProperty (Get-PtProperty $answer.Json 'error') 'code'
            if ($answer.Status -eq 0 -or $answer.Status -eq 200 -or ($answer.Status -in 502, 503, 504 -and -not $own)) {
                $state = 'Not detected'
                $link = 'Cannot reach hub'
            }
        }
    }
    if ($Banner) { & $Banner $(if ($state -eq 'Healthy') { 'Ok' } else { 'Bad' }) $state | Out-Host }

    Write-PtSection 'This PC'
    Write-PtField 'Name' "$env:COMPUTERNAME"
    Write-PtField 'Role' 'Client'
    Write-PtField 'Connection' $link
    if ($Connection.Address) {
        Write-PtSection 'Hub'
        Write-PtField 'Name' (Get-PtHubName -Address $Connection.Address)
        Write-PtField 'Address' $Connection.Address
        if ($health) {
            Write-PtField 'Version' "$(Get-PtProperty $health.Json 'version')"
            Write-PtField 'Vault' $vault
        }
        if ($update -and $update.Status -eq 200) {
            $text = if (Get-PtProperty $update.Json 'updateAvailable') { "$(Get-PtProperty $update.Json 'latest') is available: portly update" } else { 'none known' }
            Write-PtField 'Update' $text
        }
        if ($devices -and $devices.Status -eq 200) {
            $waiting = @(@(Get-PtProperty $devices.Json 'requests') | Where-Object { $null -ne $_ }).Count
            $text = if ($waiting -gt 0) { "$waiting waiting for approval: portly devices" } else { 'none waiting' }
            Write-PtField 'Requests' $text
        }
    }

    if ($Connection.Problem) { $null = Test-PtConnectionUsable -Connection $Connection; return 1 }
    if ($failed) { Write-PtRemoteFailure -Response $failed -Address $Connection.Address; return 1 }
    if ($state -ne 'Healthy') { Write-PtFailure "The hub's vault is $vault."; return 1 }
    # Without the line above (piped output), say it here.
    if (-not (Test-PtFancyOutput)) { Write-PtOk 'Hub: Healthy' }
    return 0
}

# portly update on a connected PC: starts the main PC's own updater (ARCHITECTURE section 18) after
# a yes, and follows the run across the restart.
function Invoke-PtRemoteUpdate {
    param(
        [Parameter(Mandatory)]$Connection,
        [AllowEmptyCollection()][string[]]$Options,
        [double]$PollSeconds = 2,
        [double]$TimeoutSeconds = 1200,
        [double]$RevokeSeconds = 20,
        [bool]$CanPrompt = (Test-PtCanPrompt)
    )
    $yes = $false
    $dryRun = $false
    foreach ($option in $Options) {
        switch ($option.ToLowerInvariant()) {
            '--yes' { $yes = $true }
            '--dry-run' { $dryRun = $true }
            default {
                Write-PtFailure "'$option' is not an option for updating the main PC (only --yes and --dry-run)."
                return 2
            }
        }
    }
    if (-not (Test-PtConnectionUsable -Connection $Connection)) { return 1 }
    $answer = Invoke-PtDeviceApi -Connection $Connection -Method GET -Path '/api/update?refresh=1'
    if ($answer.Status -ne 200) { Write-PtRemoteFailure -Response $answer -Address $Connection.Address; return 1 }
    $why = switch ("$(Get-PtProperty $answer.Json 'availability')") {
        'ready' { '' }
        'checkout' { 'The main PC runs Portly from a Git checkout: update it there (git pull, then portly update).' }
        'unsupervised' { 'The main PC''s Portly was not started by its task, so it cannot update itself.' }
        'no-task' { 'The main PC has no Portly Updater task: run scripts\install-autostart.ps1 there.' }
        default { 'The main PC cannot update itself from here.' }
    }
    if ($why) { Write-PtFailure $why; return 1 }
    $installed = "$(Get-PtProperty $answer.Json 'installed')"
    $target = "$(Get-PtProperty $answer.Json 'latest')"
    if (-not (Get-PtProperty $answer.Json 'updateAvailable')) {
        if (Get-PtProperty $answer.Json 'checkFailed') {
            Write-PtFailure "The main PC could not check for a newer version (it has $installed). Try again later."
            return 1
        }
        Write-PtOk "The main PC is up to date ($installed)."
        return 0
    }
    if ($dryRun) { Write-PtOk "Dry run: the main PC would be updated from $installed to $target. Nothing was started."; return 0 }
    if (-not $yes) {
        if (-not $CanPrompt) { Write-PtFailure "Nobody to ask here: pass --yes to update the main PC to $target."; return 1 }
        if (-not (Read-PtYesNo -Question "Update the main PC from $installed to $target (its Portly restarts)?")) {
            Write-PtInfo 'Nothing was changed.'
            return 0
        }
    }

    $started = Invoke-PtDeviceApi -Connection $Connection -Method POST -Path '/api/update' -Body ([pscustomobject]@{ version = $target } | ConvertTo-Json -Compress)
    # A refusal Portly explains itself (a changed version, its task, GitHub out of reach).
    $reason = "$(Get-PtProperty (Get-PtProperty $started.Json 'error') 'message')" -replace '\p{C}', ''
    if ($started.Status -in 409, 502 -and $reason) { Write-PtFailure "The main PC did not start the update: $reason"; return 1 }
    if ($started.Status -ne 202) { Write-PtRemoteFailure -Response $started -Address $Connection.Address; return 1 }
    $runId = "$(Get-PtProperty (Get-PtProperty $started.Json 'run') 'id')"
    Write-PtInfo "Updating the main PC to $target; its Portly restarts on the way."
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $last = ''
    $refusedAt = $null
    while ($watch.Elapsed.TotalSeconds -lt $TimeoutSeconds) {
        Start-Sleep -Milliseconds ([int]($PollSeconds * 1000))
        $now = Invoke-PtDeviceApi -Connection $Connection -Method GET -Path '/api/update'
        # One refusal can come from a restart, so only one that lasts counts (as in the web app).
        if ($now.Status -eq 401) {
            if ($null -ne $refusedAt -and $watch.Elapsed.TotalSeconds - $refusedAt -ge $RevokeSeconds) {
                Write-PtRemoteFailure -Response $now -Address $Connection.Address
                return 1
            }
            if ($null -eq $refusedAt) { $refusedAt = $watch.Elapsed.TotalSeconds }
            continue
        }
        $refusedAt = $null
        # Nothing answering, or a proxy error: the server is restarting.
        if ($now.Status -ne 200) { continue }
        $run = Get-PtProperty $now.Json 'run'
        $state = ''
        if ($null -ne $run -and "$(Get-PtProperty $run 'id')" -eq $runId) { $state = "$(Get-PtProperty $run 'state')" }
        if ($state -eq 'done' -or (-not $state -and "$(Get-PtProperty $now.Json 'installed')" -eq $target)) {
            Write-PtOk "Portly on the main PC is now $target."
            return 0
        }
        if ($state -in 'failed', 'rolled-back') {
            Write-PtFailure "The update ended as $state ($(Get-PtProperty $run 'code')). The details are in logs\update.log on the main PC."
            return 1
        }
        if ($state -and $state -ne $last) { Write-PtInfo "Update: $state"; $last = $state }
    }
    Write-PtFailure 'The update has not finished after 20 minutes. Check with portly status.'
    return 1
}
