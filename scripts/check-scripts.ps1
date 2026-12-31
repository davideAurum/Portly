<#
.SYNOPSIS
    Self-checks for the Portly PowerShell scripts and the native host. Registers, starts and
    stops nothing, and never writes the registry.

.DESCRIPTION
    1. Every .ps1 under scripts\ parses without errors, is ASCII-only and uses CRLF endings; every
       GitHub Actions action is pinned to a commit SHA; package.json engines.node,
       scripts\release\node-runtime.json and ci.yml name the same Node major.
    2. Unit checks of scripts\lib\Common.ps1 (port parsing, access-denied detection, task-result
       text, process selection (node.exe and Portly's copies portly-supervisor.exe and
       portly-server.exe), the copies themselves - made, refreshed, kept while in use and refused
       when they do not run, in a temporary folder - the retry of a file another program reads
       for a moment (Invoke-PtSharingRetry), the task definition objects for -Trigger
       Browser and Logon, extension IDs (Chromium's own vectors, the manifest key against Node's
       crypto, the extension's PINNED_EXTENSION_ID and every ID quoted in the docs), the top-level
       files of web\dist-static against the names publish-static.ps1 recognises as a Portly publish
       (when built), publish-static.ps1's helpers against throwaway repositories (the fetch and
       fast-forward of a clone behind its origin, a fetch that fails; the .gitattributes that
       keeps install.ps1 and setup.ps1 byte for byte under core.autocrlf=true), the release notes
       publish-release.ps1 takes from CHANGELOG.md (a fixture, and the committed CHANGELOG.md for
       the version in package.json), the native host
       files and their registration - written to a temporary folder with a fake registry - the
       health check against a loopback fixture server).
    3. Runs the generated launcher.cmd exactly as Chrome starts a native host
       (cmd.exe /d /s /c) and checks the answers, with schtasks.exe replaced by
       scripts\tests\schtasks-stub.mjs (so the real task is never run).
    4. Runs the native host's node tests (node scripts\check-native-host.mjs).
    5. Runs install-autostart.ps1 -DryRun (both modes), uninstall-autostart.ps1 -DryRun,
       status.ps1, a start.ps1 argument error, setup.ps1 -DryRun -PagesUrl, -RemoteOrigin and
       -RemoteLogin, a copy of setup.ps1 -DryRun on this checkout (it says it does not update it),
       update.ps1 -DryRun (a checkout with uncommitted changes is refused unless -AllowDirty),
       try-branch.ps1 -DryRun, the portly command, install-cli.ps1 -DryRun, get-extension.ps1 (into
       a temporary folder, from a zip made there) and publish-static.ps1 -DryRun (against
       throwaway repositories in a temporary folder: clones level with, behind, ahead of and
       diverged from their origin, and one whose origin cannot be fetched) in child processes of
       Windows PowerShell 5.1 and PowerShell 7 (when installed), and verifies that the scheduled
       task, the native host registry keys, the native host folder and the folder of Portly's
       copies of node.exe did not change.

.PARAMETER SkipChildRuns
    Skip step 5.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\check-scripts.ps1
#>
#Requires -Version 5.1
[CmdletBinding()]
param(
    [switch]$SkipChildRuns
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\Common.ps1')

$script:passed = 0
$script:failures = New-Object System.Collections.Generic.List[string]

function Assert-That {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][bool]$Condition, [string]$Detail = '')
    if ($Condition) {
        $script:passed++
        Write-Host "  ok    $Name" -ForegroundColor Green
    } else {
        $script:failures.Add($Name)
        Write-Host "  FAIL  $Name" -ForegroundColor Red
        if ($Detail) { Write-Host "        $Detail" -ForegroundColor DarkYellow }
    }
}

function Assert-Throws {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][scriptblock]$Action, [string]$Pattern = '')
    $threw = $false
    $message = ''
    try { & $Action | Out-Null } catch { $threw = $true; $message = $_.Exception.Message }
    $matched = $threw -and (-not $Pattern -or $message -match $Pattern)
    Assert-That -Name $Name -Condition $matched -Detail $(if ($threw) { "message: $message" } else { 'did not throw' })
}

function Get-FreePort {
    $listener = New-Object System.Net.Sockets.TcpListener ([System.Net.IPAddress]::Loopback, 0)
    $listener.Start()
    try { return ([System.Net.IPEndPoint]$listener.LocalEndpoint).Port } finally { $listener.Stop() }
}

$repoRoot = Get-PtRepoRoot -ScriptRoot $PSScriptRoot
$workDir = Join-Path ([System.IO.Path]::GetTempPath()) ("portly-check-" + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $workDir -Force

# ---------------------------------------------------------------------------------------------
Write-Host ''
Write-Host 'Syntax and encoding' -ForegroundColor White
$scriptFiles = @(Get-ChildItem -LiteralPath $PSScriptRoot -Filter '*.ps1' -Recurse -File | Sort-Object FullName)
Assert-That -Name 'found the scripts' -Condition ($scriptFiles.Count -ge 6)
foreach ($file in $scriptFiles) {
    $relative = $file.FullName.Substring($repoRoot.Length).TrimStart('\')
    $tokens = $null
    $parseErrors = $null
    $null = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$parseErrors)
    $detail = (@($parseErrors) | ForEach-Object { "line $($_.Extent.StartLineNumber): $($_.Message)" }) -join '; '
    Assert-That -Name "$relative parses" -Condition (@($parseErrors).Count -eq 0) -Detail $detail

    $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
    $nonAscii = @($bytes | Where-Object { $_ -gt 127 }).Count
    Assert-That -Name "$relative is ASCII-only" -Condition ($nonAscii -eq 0) -Detail "$nonAscii non-ASCII bytes"
    $text = [System.Text.Encoding]::ASCII.GetString($bytes)
    $bareLf = ([regex]::Matches($text, '(?<!\r)\n')).Count
    Assert-That -Name "$relative uses CRLF line endings" -Condition ($bareLf -eq 0 -and $text.EndsWith("`r`n")) -Detail "$bareLf bare LF"
}
$templatePath = Join-Path $repoRoot 'native-host\launcher.cmd'
$templateText = [System.IO.File]::ReadAllText($templatePath)
Assert-That -Name 'native-host\launcher.cmd template: @echo off first, one {{NODE_EXE}}, no "start" command' -Condition (
    $templateText.StartsWith('@echo off') -and
    $templateText.Split([string[]]@('{{NODE_EXE}}'), [System.StringSplitOptions]::None).Count -eq 2 -and
    $templateText -match '(?m)^"\{\{NODE_EXE\}\}" "%~dp0launcher\.mjs" %\*\r?$' -and
    $templateText -notmatch '(?im)^\s*start\b' -and
    @([System.IO.File]::ReadAllBytes($templatePath) | Where-Object { $_ -gt 127 }).Count -eq 0)

# The repository root's portly.cmd and nexus.repo.json: how nexus puts `portly` on PATH on any PC.
$rootCmd = Join-Path $repoRoot 'portly.cmd'
$rootCmdText = if (Test-Path -LiteralPath $rootCmd) { [System.IO.File]::ReadAllText($rootCmd) } else { '' }
Assert-That -Name 'portly.cmd is ASCII with CRLF line endings' -Condition (
    $rootCmdText.StartsWith('@echo off') -and $rootCmdText.EndsWith("`r`n") -and $rootCmdText -notmatch '(?<!\r)\n' -and $rootCmdText -notmatch '[^\x00-\x7F]')
$previousAppData = $env:LOCALAPPDATA
$previousPreference = $ErrorActionPreference
$env:LOCALAPPDATA = Join-Path $workDir 'no-launcher'
$ErrorActionPreference = 'Continue'
try {
    $rootHelp = @(& cmd.exe /d /c $rootCmd --help 2>&1 | ForEach-Object { "$_" }) -join "`n"
    $rootHelpExit = $LASTEXITCODE
    $null = & cmd.exe /d /c $rootCmd --bogus 2>&1
    $rootBogusExit = $LASTEXITCODE
} finally {
    $env:LOCALAPPDATA = $previousAppData
    $ErrorActionPreference = $previousPreference
}
Assert-That -Name 'portly.cmd runs this checkout''s portly.ps1 and passes its exit code on' -Condition (
    $rootHelpExit -eq 0 -and $rootHelp.Contains('Usage: portly') -and $rootBogusExit -eq 2) -Detail "$rootHelpExit/$rootBogusExit $rootHelp"
# cmd.exe looks in the current folder first, so portly.cmd must name system programs by full path.
$planted = Join-Path $workDir 'planted'
$null = New-Item -ItemType Directory -Path $planted -Force
foreach ($name in @('schtasks.cmd', 'powershell.cmd')) {
    [System.IO.File]::WriteAllText((Join-Path $planted $name), "@echo PLANTED $name`r`n@exit /b 0`r`n", [System.Text.Encoding]::ASCII)
}
$previousAppData = $env:LOCALAPPDATA
$previousPreference = $ErrorActionPreference
$env:LOCALAPPDATA = Join-Path $workDir 'no-launcher'
$ErrorActionPreference = 'Continue'
Push-Location -LiteralPath $planted
try {
    $plantedRun = @(& cmd.exe /d /c $rootCmd --help 2>&1 | ForEach-Object { "$_" }) -join "`n"
} finally {
    Pop-Location
    $env:LOCALAPPDATA = $previousAppData
    $ErrorActionPreference = $previousPreference
}
Assert-That -Name 'portly.cmd runs no program from the folder it is called in' -Condition (
    -not $plantedRun.Contains('PLANTED') -and $plantedRun.Contains('Usage: portly') -and
    $rootCmdText -notmatch '(?im)^\s*(schtasks|powershell)(\.exe)?\s') -Detail $plantedRun
$nexusFile = Join-Path $repoRoot 'nexus.repo.json'
$nexus = if (Test-Path -LiteralPath $nexusFile) { [System.IO.File]::ReadAllText($nexusFile) | ConvertFrom-Json } else { $null }
Assert-That -Name 'nexus.repo.json names portly.cmd as the portly command and has no setup step' -Condition (
    (Get-PtProperty (Get-PtProperty (Get-PtProperty $nexus 'commands') 'portly') 'file') -ceq 'portly.cmd' -and $null -eq (Get-PtProperty $nexus 'setup'))

# GitHub Actions: every action pinned to a full commit SHA with its version as a comment
# (`uses: owner/repo@<40 hex> # vX.Y.Z`); a tag such as @v4 can be moved to other code.
$workflowDir = Join-Path $repoRoot '.github\workflows'
if (Test-Path -LiteralPath $workflowDir -PathType Container) {
    foreach ($workflow in @(Get-ChildItem -LiteralPath $workflowDir -File | Where-Object { $_.Extension -in @('.yml', '.yaml') })) {
        $usesLines = @([regex]::Matches([System.IO.File]::ReadAllText($workflow.FullName), '(?m)^\s*(?:-\s+)?uses:\s*(\S+)(.*)$'))
        $unpinned = @($usesLines | Where-Object {
                $_.Groups[1].Value -notmatch '^\./' -and
                -not ($_.Groups[1].Value -cmatch '^[^@\s]+@[0-9a-f]{40}$' -and $_.Groups[2].Value -match '#\s*v\d')
            } | ForEach-Object { $_.Groups[1].Value })
        Assert-That -Name ".github\workflows\$($workflow.Name) pins every action to a commit SHA (with a version comment)" -Condition (
            $usesLines.Count -gt 0 -and $unpinned.Count -eq 0) -Detail "not pinned: $($unpinned -join ', ')"
    }
}

# The Node major is pinned (ARCHITECTURE 2a): package.json engines.node (">=N <N+1"), the release
# runtime in scripts\release\node-runtime.json and ci.yml's node-version must name the same major,
# and so must Common.ps1's $PortlyNodeMajor (with the winget id built from it) and setup.ps1's own
# $SetupNodeMajor (it cannot dot-source Common.ps1). Moving to a new major changes them together.
$packageJson = [System.IO.File]::ReadAllText((Join-Path $repoRoot 'package.json')) | ConvertFrom-Json
$enginesNode = "$(Get-PtProperty (Get-PtProperty $packageJson 'engines') 'node')"
$enginesPin = [regex]::Match($enginesNode, '^>=\s*(\d+)(?:\.\d+){0,2}\s+<\s*(\d+)(?:\.\d+){0,2}$')
$enginesMajor = -1
if ($enginesPin.Success -and [int]$enginesPin.Groups[2].Value -eq ([int]$enginesPin.Groups[1].Value + 1)) { $enginesMajor = [int]$enginesPin.Groups[1].Value }
$runtimePin = [System.IO.File]::ReadAllText((Join-Path $repoRoot 'scripts\release\node-runtime.json')) | ConvertFrom-Json
$runtimeVersion = "$(Get-PtProperty $runtimePin 'version')"
$runtimeMajor = -1
if ($runtimeVersion -match '^(\d+)\.\d+\.\d+$') { $runtimeMajor = [int]$Matches[1] }
$ciNodeVersions = @([regex]::Matches([System.IO.File]::ReadAllText((Join-Path $repoRoot '.github\workflows\ci.yml')), '(?m)^\s*node-version:\s*["'']?([^\s"'']+)') | ForEach-Object { $_.Groups[1].Value })
$ciMajor = -1
if ($ciNodeVersions.Count -eq 1 -and $ciNodeVersions[0] -match '^(\d+)(?:\.\d+)*$') { $ciMajor = [int]$Matches[1] }
Assert-That -Name "package.json engines.node ($enginesNode), scripts\release\node-runtime.json ($runtimeVersion) and .github\workflows\ci.yml node-version ($($ciNodeVersions -join ', ')) name the same Node major" -Condition (
    $enginesMajor -gt 0 -and $runtimeMajor -eq $enginesMajor -and $ciMajor -eq $enginesMajor) -Detail (
    "engines.node must be '>=N <N+1' (one major; got '$enginesNode'), node-runtime.json version must be N.x.y (got '$runtimeVersion') and ci.yml must have one node-version: N (got '$($ciNodeVersions -join ', ')'); change the three together")
Assert-That -Name "scripts\lib\Common.ps1 PortlyNodeMajor ($PortlyNodeMajor) is that major and PortlyNodeWingetId is OpenJS.NodeJS.$enginesMajor" -Condition (
    $PortlyNodeMajor -eq $enginesMajor -and $PortlyNodeWingetId -ceq "OpenJS.NodeJS.$enginesMajor") -Detail "engines.node '$enginesNode', winget id '$PortlyNodeWingetId'"
$setupText = [System.IO.File]::ReadAllText((Join-Path $PSScriptRoot 'setup.ps1'))
$setupMajor = -1
if ($setupText -match '(?m)^\$SetupNodeMajor\s*=\s*(\d+)\s*$') { $setupMajor = [int]$Matches[1] }
Assert-That -Name "scripts\setup.ps1 SetupNodeMajor ($setupMajor) is that major (it cannot dot-source Common.ps1)" -Condition ($setupMajor -eq $enginesMajor) -Detail "engines.node '$enginesNode'"
Assert-That -Name "scripts\setup.ps1 builds winget's OpenJS.NodeJS.$enginesMajor from that constant and falls back to OpenJS.NodeJS.LTS" -Condition (
    $setupText -match '(?m)^\$SetupNodePackage\s*=\s*"OpenJS\.NodeJS\.\$SetupNodeMajor"\s*$' -and
    $setupText -match '(?m)^\$SetupNodeLtsPackage\s*=\s*''OpenJS\.NodeJS\.LTS''\s*$')

# ---------------------------------------------------------------------------------------------
Write-Host ''
Write-Host 'Common.ps1 helpers' -ForegroundColor White

Assert-That -Name 'ConvertTo-PtPort accepts 5757' -Condition ((ConvertTo-PtPort '5757') -eq 5757)
Assert-That -Name 'ConvertTo-PtPort trims whitespace' -Condition ((ConvertTo-PtPort ' 8080 ') -eq 8080)
foreach ($bad in @('', 'abc', '0', '65536', '-1', '+80', '1e3', '5757.0', '0x10', '123456')) {
    Assert-Throws -Name "ConvertTo-PtPort rejects '$bad'" -Action { ConvertTo-PtPort $bad }
}
Assert-That -Name 'Test-PtTruthy' -Condition ((Test-PtTruthy '1') -and (Test-PtTruthy ' TRUE ') -and -not (Test-PtTruthy '0') -and -not (Test-PtTruthy $null))

$json = '{"ok":true,"version":"1.2.3"}' | ConvertFrom-Json
Assert-That -Name 'Get-PtProperty reads existing properties' -Condition ((Get-PtProperty $json 'version') -eq '1.2.3')
Assert-That -Name 'Get-PtProperty returns null for missing properties' -Condition ($null -eq (Get-PtProperty $json 'vault') -and $null -eq (Get-PtProperty $null 'x'))

$comDenied = New-Object System.Runtime.InteropServices.COMException ('Operation failed', -2147024891)
$wrapped = New-Object System.Exception ('outer', (New-Object System.Exception ('Access is denied.')))
Assert-That -Name 'Test-PtAccessDenied: HRESULT 0x80070005' -Condition (Test-PtAccessDenied $comDenied)
Assert-That -Name 'Test-PtAccessDenied: UnauthorizedAccessException' -Condition (Test-PtAccessDenied (New-Object System.UnauthorizedAccessException))
Assert-That -Name 'Test-PtAccessDenied: inner "Access is denied."' -Condition (Test-PtAccessDenied $wrapped)
Assert-That -Name 'Test-PtAccessDenied: other errors are not access denied' -Condition (-not (Test-PtAccessDenied (New-Object System.Exception ('The system cannot find the file specified.'))))
try { throw $comDenied } catch { $record = $_ }
Assert-That -Name 'Test-PtAccessDenied: ErrorRecord' -Condition (Test-PtAccessDenied $record)

Assert-That -Name 'Format-PtTaskResult 0' -Condition ((Format-PtTaskResult 0) -eq '0x0 (success)')
Assert-That -Name 'Format-PtTaskResult running' -Condition ((Format-PtTaskResult 267009) -eq '0x41301 (running)')
Assert-That -Name 'Format-PtTaskResult exit code 3' -Condition ((Format-PtTaskResult 3) -match 'port already in use')
Assert-That -Name 'Format-PtTaskResult exit code 1 points to start.ps1' -Condition ((Format-PtTaskResult 1) -match 'start\.ps1')
Assert-That -Name 'Format-PtTaskResult negative HRESULT' -Condition ((Format-PtTaskResult -2147216609) -match '^0x8004131F ')

Assert-That -Name 'Get-PtCommandLineProgram (quoted, unquoted, forward slashes, empty)' -Condition (
    (Get-PtCommandLineProgram '"C:\WINDOWS\System32\conhost.exe" --headless "C:\n\node.exe"') -eq 'conhost.exe' -and
    (Get-PtCommandLineProgram 'C:/Program/Node.EXE C:\x\supervisor.ts') -eq 'node.exe' -and
    (Get-PtCommandLineProgram 'node') -eq 'node' -and (Get-PtCommandLineProgram $null) -eq '')

$t0 = Get-Date '2026-01-01T08:00:00'
$fakeRoot = 'C:\Repo\Portly'
$processes = @(
    # The scheduled task's host: its command line names supervisor.ts too, but it is not a supervisor.
    [pscustomobject]@{ ProcessId = 5; ParentProcessId = 2; Name = 'conhost.exe'; CreationDate = $t0.AddSeconds(-1); CommandLine = '"C:\WINDOWS\System32\conhost.exe" --headless "C:\Program Files\nodejs\node.exe" "C:\Repo\Portly\server\src\supervisor.ts"' }
    [pscustomobject]@{ ProcessId = 6; ParentProcessId = 2; CreationDate = $t0.AddSeconds(-1); CommandLine = 'C:\WINDOWS\System32\conhost.exe --headless node C:\Repo\Portly\server\src\supervisor.ts' }
    [pscustomobject]@{ ProcessId = 10; ParentProcessId = 5; Name = 'node.exe'; CreationDate = $t0; CommandLine = '"C:\Program Files\nodejs\node.exe" "C:\Repo\Portly\server\src\supervisor.ts"' }
    [pscustomobject]@{ ProcessId = 11; ParentProcessId = 10; CreationDate = $t0.AddSeconds(1); CommandLine = '"C:\Program Files\nodejs\node.exe" C:\Repo\Portly\server\src\index.ts' }
    [pscustomobject]@{ ProcessId = 12; ParentProcessId = 10; CreationDate = $t0.AddHours(-1); CommandLine = 'node unrelated.js' }
    [pscustomobject]@{ ProcessId = 20; ParentProcessId = 1; CreationDate = $t0; CommandLine = 'node C:/repo/portly/server/src/supervisor.ts' }
    [pscustomobject]@{ ProcessId = 30; ParentProcessId = 1; CreationDate = $t0; CommandLine = 'node C:\Other\Portly\server\src\supervisor.ts' }
    [pscustomobject]@{ ProcessId = 31; ParentProcessId = 1; CreationDate = $t0; CommandLine = $null }
)
$trees = @(Select-PtSupervisorProcesses -Processes $processes -RepoRoot $fakeRoot)
$supervisorIds = (@($trees | ForEach-Object { $_.SupervisorId }) -join ',')
Assert-That -Name 'Select-PtSupervisorProcesses finds this repo''s supervisors only (not their conhost hosts)' -Condition ($supervisorIds -eq '10,20') -Detail $supervisorIds
Assert-That -Name 'Select-PtSupervisorProcesses keeps real children, skips recycled PIDs' -Condition ((@($trees[0].ChildIds) -join ',') -eq '11' -and @($trees[1].ChildIds).Count -eq 0)
Assert-That -Name 'Select-PtSupervisorProcesses handles no processes' -Condition (@(Select-PtSupervisorProcesses -Processes @() -RepoRoot $fakeRoot).Count -eq 0)
Assert-That -Name 'Format-PtProcessList (program names where known)' -Condition (
    (Format-PtProcessList -Trees $trees) -eq 'supervisor node.exe PID 10 (server PID 11); supervisor PID 20' -and (Format-PtProcessList -Trees @()) -eq 'none') -Detail (Format-PtProcessList -Trees $trees)
Assert-That -Name 'Format-PtProcessNames lists each program with its PID' -Condition (
    (Format-PtProcessNames -Trees $trees) -eq 'node.exe (PID 10), server (PID 11), supervisor (PID 20)' -and (Format-PtProcessNames -Trees @()) -eq 'none') -Detail (Format-PtProcessNames -Trees $trees)
# The task running Portly's copies of node.exe: conhost -> portly-supervisor.exe -> portly-server.exe.
$copyDir = 'C:\Users\you\AppData\Local\Portly\node'
$namedProcesses = @(
    [pscustomobject]@{ ProcessId = 40; ParentProcessId = 2; Name = 'conhost.exe'; CreationDate = $t0.AddSeconds(-1); CommandLine = "`"C:\WINDOWS\System32\conhost.exe`" --headless `"$copyDir\portly-supervisor.exe`" `"C:\Repo\Portly\server\src\supervisor.ts`"" }
    [pscustomobject]@{ ProcessId = 41; ParentProcessId = 40; Name = 'portly-supervisor.exe'; CreationDate = $t0; CommandLine = "`"$copyDir\portly-supervisor.exe`" `"C:\Repo\Portly\server\src\supervisor.ts`"" }
    [pscustomobject]@{ ProcessId = 42; ParentProcessId = 41; Name = 'portly-server.exe'; CreationDate = $t0.AddSeconds(1); CommandLine = "$copyDir\portly-server.exe --no-warnings C:\Repo\Portly\server\src\index.ts" }
)
$namedTrees = @(Select-PtSupervisorProcesses -Processes $namedProcesses -RepoRoot $fakeRoot)
Assert-That -Name 'Select-PtSupervisorProcesses finds portly-supervisor.exe and its portly-server.exe (not conhost)' -Condition (
    $namedTrees.Count -eq 1 -and $namedTrees[0].SupervisorId -eq 41 -and (@($namedTrees[0].ChildIds) -join ',') -eq '42' -and
    (Format-PtProcessList -Trees $namedTrees) -eq 'supervisor portly-supervisor.exe PID 41 (server portly-server.exe PID 42)') -Detail (Format-PtProcessList -Trees $namedTrees)
Assert-That -Name 'Format-PtProcessNames shows portly-supervisor.exe and portly-server.exe with their PIDs' -Condition (
    (Format-PtProcessNames -Trees $namedTrees) -eq 'portly-supervisor.exe (PID 41), portly-server.exe (PID 42)') -Detail (Format-PtProcessNames -Trees $namedTrees)
# Stale servers: a listener running index.ts with no supervisor above it.
$staleProcesses = @($namedProcesses) + @(
    [pscustomobject]@{ ProcessId = 50; ParentProcessId = 3; Name = 'node.exe'; CommandLine = '"C:\nvm4w\nodejs\node.exe" server\src\index.ts' }
    [pscustomobject]@{ ProcessId = 51; ParentProcessId = 3; Name = 'svchost.exe'; CommandLine = 'C:\Windows\System32\svchost.exe -k netsvcs' }
    [pscustomobject]@{ ProcessId = 52; ParentProcessId = 999; Name = 'node.exe'; CommandLine = 'node C:\Other\Portly\server\src\index.ts' }
)
$staleListeners = @(
    [pscustomobject]@{ Address = '127.0.0.1'; ProcessId = 42 }
    [pscustomobject]@{ Address = '::1'; ProcessId = 50 }
    [pscustomobject]@{ Address = '::1'; ProcessId = 51 }
    [pscustomobject]@{ Address = '::1'; ProcessId = 52 }
)
$staleIds = (@(Select-PtStaleServers -Processes $staleProcesses -Listeners $staleListeners | ForEach-Object { $_.ProcessId }) -join ',')
Assert-That -Name 'Select-PtStaleServers picks listening index.ts processes without a supervisor, not the task''s server or other programs' -Condition ($staleIds -eq '50,52') -Detail $staleIds
Assert-That -Name 'Get-PtPagesSubfolder takes the one path segment of a <user>.github.io site, nothing for other repositories or URLs' -Condition (
    (Get-PtPagesSubfolder -PagesUrl 'https://me.github.io/portly/' -PublicRepoPath 'C:Codeme.github.io') -eq 'portly' -and
    (Get-PtPagesSubfolder -PagesUrl 'https://me.github.io/' -PublicRepoPath 'C:Codeme.github.io') -eq '' -and
    (Get-PtPagesSubfolder -PagesUrl 'https://me.github.io/portly/' -PublicRepoPath 'C:Codeportly-pages') -eq '' -and
    (Get-PtPagesSubfolder -PagesUrl 'https://me.github.io/a/b/' -PublicRepoPath 'C:Codeme.github.io') -eq '' -and
    (Get-PtPagesSubfolder -PagesUrl $null -PublicRepoPath 'C:Codeme.github.io') -eq '')
$previewProcesses = @(
    [pscustomobject]@{ ProcessId = 60; ParentProcessId = 3; Name = 'node.exe'; CommandLine = '"C:\nvm4w\nodejs\node.exe" "C:\Code\Portly\node_modules\vite\bin\vite.js" preview --mode static' }
    [pscustomobject]@{ ProcessId = 61; ParentProcessId = 3; Name = 'node.exe'; CommandLine = '"node.exe" "C:\Code\Other\node_modules\vite\bin\vite.js" preview --mode static' }
    [pscustomobject]@{ ProcessId = 62; ParentProcessId = 3; Name = 'node.exe'; CommandLine = '"node.exe" "C:\Code\Portly\node_modules\vite\bin\vite.js" --port 5175' }
    [pscustomobject]@{ ProcessId = 63; ParentProcessId = 3; Name = 'svchost.exe'; CommandLine = 'C:\Windows\System32\svchost.exe -k netsvcs' }
)
$previewListeners = @(60, 61, 62, 63) | ForEach-Object { [pscustomobject]@{ Address = '::1'; ProcessId = $_ } }
$previewIds = (@(Select-PtStaleViteServers -Processes $previewProcesses -Listeners $previewListeners | ForEach-Object { $_.ProcessId }) -join ',')
Assert-That -Name 'Select-PtStaleViteServers picks only Vite run from a Portly checkout' -Condition (
    $previewIds -eq '60,62' -and @(Select-PtStaleViteServers -Processes $previewProcesses -Listeners $null).Count -eq 0) -Detail $previewIds
$strayText = Format-PtStrayServers -Strays @(
    [pscustomobject]@{ ProcessId = 50; Name = 'node.exe'; Kind = 'server'; Ports = @(5790) }
    [pscustomobject]@{ ProcessId = 60; Name = 'node.exe'; Kind = 'vite'; Ports = @(5175, 5176) })
$portlyFound = Select-PtPortlyListeners -Processes (@($staleProcesses) + @($previewProcesses)) -Listeners @(
        [pscustomobject]@{ ProcessId = 42; Port = 5757 }, [pscustomobject]@{ ProcessId = 50; Port = 5790 },
        [pscustomobject]@{ ProcessId = 51; Port = 135 }, [pscustomobject]@{ ProcessId = 60; Port = 5175 },
        [pscustomobject]@{ ProcessId = 61; Port = 5200 })
$portlyText = (@($portlyFound | ForEach-Object { "$($_.ProcessId):$($_.Kind):$($_.SupervisorId):$($_.Ports -join '+')" }) -join ',')
Assert-That -Name 'Select-PtPortlyListeners sorts Portly listeners into task, server and vite, with the task server''s supervisor' -Condition (
    $portlyText -eq '42:task:41:5757,50:server::5790,60:vite::5175') -Detail $portlyText
$okHealth = [pscustomobject]@{ Ok = $true; Vault = 'ready'; Listeners = @() }
$overallTexts = @(
    (Get-PtOverallStatus -Health $okHealth -Strays @()),
    (Get-PtOverallStatus -Health $okHealth -Strays @([pscustomobject]@{ ProcessId = 1 })),
    (Get-PtOverallStatus -Health ([pscustomobject]@{ Ok = $true; Vault = 'locked'; Listeners = @() }) -Strays $null),
    (Get-PtOverallStatus -Health ([pscustomobject]@{ Ok = $false; Vault = $null; Listeners = @() }) -Strays @()),
    (Get-PtOverallStatus -Health ([pscustomobject]@{ Ok = $false; Vault = $null; Listeners = @([pscustomobject]@{ ProcessId = 9 }) }) -Strays @())
) | ForEach-Object { "$($_.State):$($_.Text):$($_.Detail)" }
Assert-That -Name 'Get-PtOverallStatus: Healthy, Warnings (other servers, vault), Not running, Errors' -Condition (
    ($overallTexts -join '|') -eq 'Ok:Healthy:|Warn:Warnings:1 other server|Warn:Warnings:vault locked|Bad:Not running:portly start starts it|Bad:Errors:the port is taken but Portly does not answer') -Detail ($overallTexts -join '|')
Assert-That -Name 'Format-PtStrayServers names each stray Portly process with its ports' -Condition (
    $strayText -eq 'Portly server node.exe PID 50 on port 5790; Vite node.exe PID 60 on ports 5175, 5176' -and
    (Format-PtStrayServers -Strays @()) -eq 'none' -and (Format-PtStrayServers -Strays $null) -eq 'unknown') -Detail $strayText
Assert-That -Name 'Select-PtStaleServers handles no listeners' -Condition (
    @(Select-PtStaleServers -Processes $staleProcesses -Listeners @()).Count -eq 0 -and @(Select-PtStaleServers -Processes $staleProcesses -Listeners $null).Count -eq 0)
Assert-That -Name 'Format-PtTaskResult 0x80070002 names the task''s program' -Condition ((Format-PtTaskResult 2147942402) -match 'portly-supervisor\.exe is missing')
$logLine = '{"t":"2026-10-11T09:00:00.000Z","lvl":"warn","msg":"feeds failing","area":"feeds","tags":["feeds"],"key":"feed:0123456789","code":"timeout","count":2}'
Assert-That -Name 'Format-PtLogLine shows a JSON record as time, level, area, message and its other fields' -Condition ((Format-PtLogLine -Line $logLine) -eq '2026-10-11T09:00:00.000Z WARN  [feeds] feeds failing {"key":"feed:0123456789","code":"timeout","count":2}') -Detail (Format-PtLogLine -Line $logLine)
Assert-That -Name 'Format-PtLogLine keeps text lines and broken JSON as they are' -Condition ((Format-PtLogLine -Line '2026-10-11 starting') -eq '2026-10-11 starting' -and (Format-PtLogLine -Line '{not json') -eq '{not json' -and (Format-PtLogLine -Line '') -eq '')

# Process-scope environment changes below are restored right away (nothing user- or
# machine-wide is ever written).
function Invoke-WithProcessEnv {
    param([Parameter(Mandatory)][hashtable]$Values, [Parameter(Mandatory)][scriptblock]$Action)
    $saved = @{}
    foreach ($name in $Values.Keys) { $saved[$name] = [System.Environment]::GetEnvironmentVariable($name, 'Process') }
    try {
        foreach ($name in $Values.Keys) { [System.Environment]::SetEnvironmentVariable($name, $Values[$name], 'Process') }
        return & $Action
    } finally {
        foreach ($name in $saved.Keys) { [System.Environment]::SetEnvironmentVariable($name, $saved[$name], 'Process') }
    }
}

$relativeDataDir = Invoke-WithProcessEnv @{ PORTLY_DATA_DIR = 'scratch\pt-data' } { Get-PtDataDir -Scope Process -RepoRoot $fakeRoot }
Assert-That -Name 'Get-PtDataDir resolves a relative PORTLY_DATA_DIR against the repository (like the server)' -Condition (
    $relativeDataDir -eq 'C:\Repo\Portly\scratch\pt-data') -Detail $relativeDataDir
$absoluteDataDir = Invoke-WithProcessEnv @{ PORTLY_DATA_DIR = 'D:\Portly Data' } { Get-PtDataDir -Scope Process -RepoRoot $fakeRoot }
Assert-That -Name 'Get-PtDataDir keeps an absolute PORTLY_DATA_DIR' -Condition ($absoluteDataDir -eq 'D:\Portly Data') -Detail $absoluteDataDir

$marker = "check-$([guid]::NewGuid().ToString('N'))"
$mismatches = @(Invoke-WithProcessEnv @{ PORTLY_VITE_PORT = $marker } { Get-PtEnvMismatches })
Assert-That -Name 'Get-PtEnvMismatches reports a variable set only in this window' -Condition (
    @($mismatches | Where-Object { $_.Name -eq 'PORTLY_VITE_PORT' -and $_.Process -eq $marker }).Count -eq 1)

$checkNode = (Resolve-PtNode).Path
# PowerShell 7's module folders never reach Windows PowerShell (Common.ps1).
$windowsModules = 'C:\Users\you\Documents\WindowsPowerShell\Modules;C:\Program Files\WindowsPowerShell\Modules;C:\Windows\system32\WindowsPowerShell\v1.0\Modules;D:\My Modules'
$mixedModules = 'C:\Users\you\Documents\PowerShell\Modules;C:\Program Files\PowerShell\Modules;c:\program files\powershell\7\Modules;C:\Program Files\PowerShell\7-preview\Modules\;c:\program files\windowsapps\microsoft.powershell_7.6.9.0_x64__8wekyb3d8bbwe\Modules;' + $windowsModules
Assert-That -Name 'Get-PtWindowsModulePath drops the folders of PowerShell 7 and keeps the others' -Condition ((Get-PtWindowsModulePath -Value $mixedModules) -eq $windowsModules) -Detail (Get-PtWindowsModulePath -Value $mixedModules)

# The portly command: cmd.exe starts Windows PowerShell, and portly.ps1 starts the temporary
# install.ps1 in a second one. The fake stands for PowerShell 7's Microsoft.PowerShell.Utility: it
# claims Get-FileHash and has none. cmd.exe stays in between because PowerShell 7 corrects the
# variable for a powershell.exe it starts itself.
$fakeUtility = Join-Path $workDir 'PowerShell\7\Modules\Microsoft.PowerShell.Utility'
$null = New-Item -ItemType Directory -Path $fakeUtility -Force
Set-Content -LiteralPath (Join-Path $fakeUtility 'Microsoft.PowerShell.Utility.psd1') -Encoding ASCII -Value "@{ GUID = '1da87e53-152b-403e-98dc-74d7b4d63d59'; ModuleVersion = '7.0.0.0'; PowerShellVersion = '3.0'; CmdletsToExport = @('Get-FileHash') }"
$hashProbe = Join-Path $workDir 'hash-probe.ps1'
Set-Content -LiteralPath $hashProbe -Encoding ASCII -Value @(
    'param([string]$Common, [int]$Depth = 0)'
    'if ($Common) { . $Common }'
    'if ($Depth -gt 0) { & (Get-Process -Id $PID).Path -NoProfile -ExecutionPolicy Bypass -File $PSCommandPath -Depth ($Depth - 1); exit $LASTEXITCODE }'
    '(Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash'
)
$hashCommand = Join-Path $workDir 'hash-probe.cmd'
$windowsPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
Set-Content -LiteralPath $hashCommand -Encoding ASCII -Value @('@echo off', """$windowsPowerShell"" -NoProfile -ExecutionPolicy Bypass -File ""$hashProbe"" %*")
function Invoke-HashProbe {
    param([string[]]$Arguments = @())
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        return Invoke-WithProcessEnv -Values @{ PSModulePath = "$(Split-Path -Parent $fakeUtility);$env:PSModulePath" } -Action {
            "$(& $hashCommand @Arguments 2>&1)"
        }
    } finally {
        $ErrorActionPreference = $previous
    }
}
$withoutFix = Invoke-HashProbe
Assert-That -Name 'Windows PowerShell started through a .cmd file with PowerShell 7 module folders has no Get-FileHash (the fake works)' -Condition ($withoutFix -notmatch '^[0-9A-F]{64}$') -Detail $withoutFix
$withFix = Invoke-HashProbe -Arguments @('-Common', (Join-Path $PSScriptRoot 'lib\Common.ps1'), '-Depth', '1')
Assert-That -Name 'after Common.ps1, a second Windows PowerShell finds Get-FileHash (portly --update from PowerShell 7)' -Condition ($withFix -match '^[0-9A-F]{64}$') -Detail $withFix

# Resolve-PtNode accepts the pinned major only (older and newer are refused alike). The fakes are
# .cmd files that answer "-p process.versions.node" with a version: a file named node.exe would
# have to be a real program to run, and Resolve-PtNode only asks the file for its version.
function New-CheckFakeNode {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Version)
    $path = Join-Path $workDir "fake-node\$Name\node.cmd"
    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force
    [System.IO.File]::WriteAllText($path, "@echo $Version`r`n", [System.Text.Encoding]::ASCII)
    return $path
}
$newerMajor = $PortlyNodeMajor + 2
$olderMajor = $PortlyNodeMajor - 2
Assert-Throws -Name "Resolve-PtNode refuses a fake node reporting v$newerMajor.0.0 (a newer major) and says what to install" -Action {
    Resolve-PtNode -NodePath (New-CheckFakeNode -Name 'newer' -Version "$newerMajor.0.0") } -Pattern (
    "^Portly needs Node\.js $PortlyNodeMajor, found v$newerMajor\.0\.0 \(.*\\fake-node\\newer\\node\.cmd\); install Node\.js $PortlyNodeMajor from https://nodejs\.org/ or with winget install OpenJS\.NodeJS\.$PortlyNodeMajor \(OpenJS\.NodeJS\.LTS while ")
Assert-Throws -Name "Resolve-PtNode still refuses an older major (a fake reporting v$olderMajor.12.0)" -Action {
    Resolve-PtNode -NodePath (New-CheckFakeNode -Name 'older' -Version "$olderMajor.12.0") } -Pattern "^Portly needs Node\.js $PortlyNodeMajor, found v$olderMajor\.12\.0 "
$fakeCurrent = Resolve-PtNode -NodePath (New-CheckFakeNode -Name 'current' -Version "$PortlyNodeMajor.99.1")
Assert-That -Name "Resolve-PtNode accepts any $PortlyNodeMajor.x (a fake reporting v$PortlyNodeMajor.99.1)" -Condition (
    $fakeCurrent.Version -eq "$PortlyNodeMajor.99.1" -and $fakeCurrent.Path -like '*\fake-node\current\node.cmd') -Detail "$($fakeCurrent.Version) $($fakeCurrent.Path)"
$badConfig = Test-PtServerConfig -NodeExe $checkNode -RepoRoot $repoRoot -Override @{ PORTLY_BIND = 'not-an-ip' }
Assert-That -Name 'Test-PtServerConfig reports a value the server rejects' -Condition (
    -not $badConfig.Ok -and $badConfig.Error -match 'PORTLY_BIND') -Detail "$($badConfig.Error)"
$badDev = Test-PtServerConfig -NodeExe $checkNode -RepoRoot $repoRoot -Override @{ PORTLY_DEV = 'on' }
Assert-That -Name 'Test-PtServerConfig reports PORTLY_DEV=on' -Condition (-not $badDev.Ok -and $badDev.Error -match 'PORTLY_DEV') -Detail "$($badDev.Error)"
$badPages = Test-PtServerConfig -NodeExe $checkNode -RepoRoot $repoRoot -Override @{ PORTLY_PAGES_URL = 'http://pages.example/' }
Assert-That -Name 'Test-PtServerConfig passes PORTLY_PAGES_URL on (plain http off loopback is refused)' -Condition (
    -not $badPages.Ok -and $badPages.Error -match 'PORTLY_PAGES_URL') -Detail "$($badPages.Error)"
$goodConfig = Test-PtServerConfig -NodeExe $checkNode -RepoRoot $repoRoot -Override @{
    PORTLY_PORT = '5999'; PORTLY_DATA_DIR = 'scratch\pt-data'; PORTLY_BIND = $null; PORTLY_ORIGIN = $null; PORTLY_DEV = $null
    PORTLY_PAGES_URL = 'https://pages.example/portly/'
}
$expectedDataDir = Invoke-WithProcessEnv @{ PORTLY_DATA_DIR = 'scratch\pt-data' } { Get-PtDataDir -Scope Process -RepoRoot $repoRoot }
Assert-That -Name 'Test-PtServerConfig returns the port and data folder the server would use' -Condition (
    $goodConfig.Ok -and $goodConfig.Port -eq 5999 -and $goodConfig.DataDir -eq $expectedDataDir) -Detail "$($goodConfig.Error) $($goodConfig.Port) $($goodConfig.DataDir) (expected $expectedDataDir)"
$missingNode = Test-PtServerConfig -NodeExe (Join-Path $repoRoot 'no-such-node.exe') -RepoRoot $repoRoot
Assert-That -Name 'Test-PtServerConfig reports a node.exe that cannot run' -Condition (-not $missingNode.Ok -and $missingNode.Error -match 'could not run') -Detail "$($missingNode.Error)"

# ---------------------------------------------------------------------------------------------
Write-Host ''
Write-Host "Portly's copies of Node.js (in a temporary folder; the real one is never written)" -ForegroundColor White
Assert-That -Name 'the copies'' default folder is %LOCALAPPDATA%\Portly\node' -Condition (
    (Get-PtRuntimeDir) -eq (Join-Path ([System.Environment]::GetFolderPath('LocalApplicationData')) 'Portly\node'))
$checkNodeVersion = Get-PtNodeVersion -NodeExe $checkNode
$copiesDir = Join-Path $workDir 'copies\node'
$copiesPlan = Get-PtRuntimePlan -NodeExe $checkNode -Destination $copiesDir
Assert-That -Name 'Get-PtRuntimePlan: missing before the first copy, with both program names in the folder' -Condition (
    $copiesPlan.State -eq 'missing' -and $copiesPlan.SupervisorExe -eq (Join-Path $copiesDir 'portly-supervisor.exe') -and
    $copiesPlan.ServerExe -eq (Join-Path $copiesDir 'portly-server.exe') -and (Format-PtRuntimePlan -Plan $copiesPlan) -match 'to be copied from')
$made = Update-PtRuntimeCopies -Plan $copiesPlan -NodeVersion $checkNodeVersion
$record = Read-PtRuntimeRecord -Destination $copiesDir
Assert-That -Name 'Update-PtRuntimeCopies copies node.exe (same build), checks that the copy runs and records its source' -Condition (
    $made.Ok -and $made.Usable -and $made.Changed -and $made.Version -eq $checkNodeVersion -and
    (Test-PtSameProgram -Path $copiesPlan.SupervisorExe -Source $checkNode) -and
    $null -ne $record -and $record.Source -eq $checkNode -and $record.NodeVersion -eq $checkNodeVersion) -Detail "$($made.Error)"
Assert-That -Name 'portly-server.exe is a hard link of portly-supervisor.exe (one file on disk)' -Condition (
    $made.Linked -and "$(Get-PtProperty (Get-Item -LiteralPath $copiesPlan.ServerExe) 'LinkType')" -eq 'HardLink' -and
    (Test-PtSameProgram -Path $copiesPlan.ServerExe -Source $checkNode))
$again = Update-PtRuntimeCopies -Plan (Get-PtRuntimePlan -NodeExe $checkNode -Destination $copiesDir) -NodeVersion $checkNodeVersion
Assert-That -Name 'Get-PtRuntimePlan: current after the copy; a second update changes nothing' -Condition (
    (Get-PtRuntimePlan -NodeExe $checkNode -Destination $copiesDir).State -eq 'current' -and $again.Ok -and -not $again.Changed) -Detail "$($again.Error)"
Assert-That -Name 'Update-PtRuntimeCopies refuses a copy that reports another Node.js version' -Condition (
    -not (Update-PtRuntimeCopies -Plan (Get-PtRuntimePlan -NodeExe $checkNode -Destination $copiesDir) -NodeVersion '0.0.1').Ok)
Assert-That -Name 'Test-PtRuntimeProgram: portly-supervisor.exe in that folder only' -Condition (
    (Test-PtRuntimeProgram -Path $copiesPlan.SupervisorExe -Destination $copiesDir) -and
    -not (Test-PtRuntimeProgram -Path $checkNode -Destination $copiesDir) -and -not (Test-PtRuntimeProgram -Path $null -Destination $copiesDir))

$copiesTask = [pscustomobject]@{ Actions = @([pscustomobject]@{ Execute = 'conhost.exe'; Arguments = ('--headless "{0}" "C:\Repo\Portly\server\src\supervisor.ts"' -f $copiesPlan.SupervisorExe) }) }
$nodeTask = [pscustomobject]@{ Actions = @([pscustomobject]@{ Execute = 'conhost.exe'; Arguments = ('--headless "{0}" "C:\Repo\Portly\server\src\supervisor.ts"' -f $checkNode) }) }
Assert-That -Name 'Get-PtTaskProgram reads the program after --headless (none without an action)' -Condition (
    (Get-PtTaskProgram -Task $copiesTask) -eq $copiesPlan.SupervisorExe -and $null -eq (Get-PtTaskProgram -Task ([pscustomobject]@{ Actions = @() })))
Assert-That -Name 'Sync-PtTaskRuntime is quiet when the copies are current or the task runs node.exe itself' -Condition (
    $null -eq (Sync-PtTaskRuntime -Task $copiesTask -Destination $copiesDir) -and $null -eq (Sync-PtTaskRuntime -Task $nodeTask -Destination $copiesDir) -and
    $null -eq (Sync-PtTaskRuntime -Task $null -Destination $copiesDir))
# Another build: the copies' modification time moves (a hard link: both names at once).
$olderBuild = [System.DateTime]::SpecifyKind((Get-Date '2020-01-01T00:00:00'), [System.DateTimeKind]::Utc)
Invoke-PtSharingRetry -Action { [System.IO.File]::SetLastWriteTimeUtc($copiesPlan.SupervisorExe, $olderBuild) }
$syncDry = Sync-PtTaskRuntime -Task $copiesTask -Destination $copiesDir -DryRun
Assert-That -Name 'Sync-PtTaskRuntime -DryRun says it would refresh out-of-date copies and changes nothing' -Condition (
    "$syncDry" -match '^Would bring portly-supervisor\.exe and portly-server\.exe up to date' -and
    (Get-PtRuntimePlan -NodeExe $checkNode -Destination $copiesDir).State -eq 'stale') -Detail "$syncDry"
$synced = Sync-PtTaskRuntime -Task $copiesTask -Destination $copiesDir
Assert-That -Name 'Sync-PtTaskRuntime refreshes them from the node.exe in runtime.json' -Condition (
    "$synced" -match '^Brought ' -and (Get-PtRuntimePlan -NodeExe $checkNode -Destination $copiesDir).State -eq 'current') -Detail "$synced"
# In use (a running program cannot be deleted): an older copy is kept and still usable.
Invoke-PtSharingRetry -Action { [System.IO.File]::SetLastWriteTimeUtc($copiesPlan.SupervisorExe, $olderBuild) }
$held =[System.IO.File]::Open($copiesPlan.SupervisorExe, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
try {
    $busy = Update-PtRuntimeCopies -Plan (Get-PtRuntimePlan -NodeExe $checkNode -Destination $copiesDir) -NodeVersion $checkNodeVersion
} finally {
    $held.Dispose()
}
Assert-That -Name 'Update-PtRuntimeCopies keeps a copy in use (not Ok, but usable) and leaves no .new file' -Condition (
    -not $busy.Ok -and $busy.Usable -and (Test-Path -LiteralPath $copiesPlan.SupervisorExe -PathType Leaf) -and
    -not (Test-Path -LiteralPath "$($copiesPlan.SupervisorExe).new")) -Detail "$($busy.Error)"
# Read for a moment by another program (a virus scanner: shared for reading only). Opening the file
# for writing, as Windows PowerShell 5.1 does to set its modification time, is a sharing violation
# in either engine until that program lets go.
$sharedFile = Join-Path $workDir 'shared\program.exe'
$null = New-Item -ItemType Directory -Path (Split-Path -Parent $sharedFile) -Force
[System.IO.File]::WriteAllText($sharedFile, 'read by a scanner')
$writeShared = {
    $script:sharingTries++
    [System.IO.File]::Open($sharedFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Write, [System.IO.FileShare]::ReadWrite).Dispose()
}
$holdScript = {
    param($Path, $Opened)
    $handle = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
    try { $null = $Opened.Set(); [System.Threading.Thread]::Sleep(300) } finally { $handle.Dispose() }
}
$opened = New-Object System.Threading.ManualResetEvent -ArgumentList $false
$holder = [powershell]::Create()
$null = $holder.AddScript($holdScript.ToString()).AddArgument($sharedFile).AddArgument($opened)
$holding = $holder.BeginInvoke()
$script:sharingTries = 0
$released = 'not tried'
try {
    if ($opened.WaitOne(10000)) {
        try { Invoke-PtSharingRetry -Action $writeShared; $released = 'ok' } catch { $released = $_.Exception.Message }
    } else {
        $released = 'the other thread did not open the file'
    }
} finally {
    try { $null = $holder.EndInvoke($holding) } catch { $released = "other thread: $($_.Exception.Message)" }
    $holder.Dispose()
    $opened.Dispose()
}
Assert-That -Name 'Invoke-PtSharingRetry: a file let go after 300 ms is tried again until the write succeeds' -Condition (
    $released -eq 'ok' -and $script:sharingTries -gt 1) -Detail "$released ($script:sharingTries tries)"
$scanner = [System.IO.File]::Open($sharedFile, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::Read)
$script:sharingTries = 0
$watch = [System.Diagnostics.Stopwatch]::StartNew()
$stillHeld = $null
try {
    try { Invoke-PtSharingRetry -Action $writeShared } catch { $stillHeld = $_ }
} finally {
    $scanner.Dispose()
}
Assert-That -Name 'Invoke-PtSharingRetry: a file held throughout -> its sharing violation after 5 tries (1.5 s), not more' -Condition (
    $null -ne $stillHeld -and (Test-PtSharingViolation $stillHeld) -and $script:sharingTries -eq 5 -and $watch.ElapsedMilliseconds -lt 5000) -Detail "$script:sharingTries tries in $($watch.ElapsedMilliseconds) ms: $stillHeld"
$script:sharingTries = 0
$notShared = $null
try {
    Invoke-PtSharingRetry -Action { $script:sharingTries++; [System.IO.File]::SetLastWriteTimeUtc((Join-Path $workDir 'shared\missing.exe'), $olderBuild) }
} catch {
    $notShared = $_
}
Assert-That -Name 'Invoke-PtSharingRetry: any other error (a missing file) is thrown at once' -Condition (
    $null -ne $notShared -and -not (Test-PtSharingViolation $notShared) -and $script:sharingTries -eq 1) -Detail "$script:sharingTries tries: $notShared"
# A node.exe that does not run (blocked, broken): not usable, so the task runs node.exe itself.
$brokenNode = Join-Path $workDir 'broken-node\node.exe'
$null = New-Item -ItemType Directory -Path (Split-Path -Parent $brokenNode) -Force
[System.IO.File]::WriteAllText($brokenNode, 'not a program')
$broken = Update-PtRuntimeCopies -Plan (Get-PtRuntimePlan -NodeExe $brokenNode -Destination (Join-Path $workDir 'broken-copies\node'))
Assert-That -Name 'Update-PtRuntimeCopies: a copy that does not run is neither Ok nor usable' -Condition (
    -not $broken.Ok -and -not $broken.Usable -and $broken.Error) -Detail "$($broken.Error)"
# runtime.json names a node.exe that is gone.
$goneDir = Join-Path $workDir 'gone-copies\node'
$null = New-Item -ItemType Directory -Path $goneDir -Force
[System.IO.File]::WriteAllText((Join-Path $goneDir 'runtime.json'), '{"version":1,"source":"C:\\Missing\\nodejs\\node.exe","nodeVersion":"24.0.0"}')
$goneTask = [pscustomobject]@{ Actions = @([pscustomobject]@{ Arguments = ('--headless "{0}" "C:\Repo\Portly\server\src\supervisor.ts"' -f (Join-Path $goneDir 'portly-supervisor.exe')) }) }
Assert-That -Name 'Sync-PtTaskRuntime: copies missing and their node.exe gone -> run install-autostart.ps1 again' -Condition (
    "$(Sync-PtTaskRuntime -Task $goneTask -Destination $goneDir)" -match 'is missing, and so is C:\\Missing\\nodejs\\node\.exe.*install-autostart\.ps1')
Assert-Throws -Name 'Remove-PtRuntimeFolder refuses any folder not named node' -Action { Remove-PtRuntimeFolder -Path (Split-Path -Parent $copiesDir) } -Pattern 'Refusing'
Assert-That -Name 'Remove-PtRuntimeFolder removes the copies folder (only that folder)' -Condition (
    (Remove-PtRuntimeFolder -Path $copiesDir) -and -not (Test-Path -LiteralPath $copiesDir) -and (Test-Path -LiteralPath (Split-Path -Parent $copiesDir)) -and
    (Test-Path -LiteralPath $checkNode -PathType Leaf))

if ((Test-PtWindows) -and (Test-PtScheduledTasksAvailable)) {
    $userId = Get-PtCurrentUserId
    $expectedSettings = {
        param($Settings)
        $Settings.ExecutionTimeLimit -eq 'PT0S' -and $Settings.DisallowStartIfOnBatteries -eq $false -and
        $Settings.StopIfGoingOnBatteries -eq $false -and "$($Settings.MultipleInstances)" -eq 'IgnoreNew' -and
        $Settings.StartWhenAvailable -eq $true -and $Settings.Priority -eq 4 -and $Settings.RestartCount -eq 3 -and
        $Settings.RestartInterval -eq 'PT1M' -and $Settings.AllowDemandStart -eq $true
    }

    $browserTask = New-PtTaskDefinition -RepoRoot $fakeRoot -NodeExe 'C:\Program Files\nodejs\node.exe' -UserId $userId
    $action = @($browserTask.Actions)[0]
    Assert-That -Name 'task action runs conhost --headless node supervisor.ts' -Condition (
        $action.Execute -eq "$env:SystemRoot\System32\conhost.exe" -and
        $action.Arguments -eq '--headless "C:\Program Files\nodejs\node.exe" "C:\Repo\Portly\server\src\supervisor.ts"' -and
        $action.WorkingDirectory -eq $fakeRoot) -Detail "$($action.Execute) $($action.Arguments) [$($action.WorkingDirectory)]"
    Assert-That -Name 'Browser mode (the default): the task has no trigger at all' -Condition (
        @(@($browserTask.Triggers) | Where-Object { $null -ne $_ }).Count -eq 0 -and (Get-PtTaskTriggerMode -Task $browserTask) -eq 'Browser')
    Assert-That -Name 'Browser mode: description and trigger text name the native host' -Condition (
        $browserTask.Description -match 'com\.portly\.launcher' -and (Format-PtTaskTrigger -Task $browserTask) -match '^none - Browser mode')
    Assert-That -Name 'task principal is the current user, Interactive, Limited' -Condition (
        $browserTask.Principal.UserId -eq $userId -and "$($browserTask.Principal.LogonType)" -eq 'Interactive' -and
        "$($browserTask.Principal.RunLevel)" -eq 'Limited')
    Assert-That -Name 'Browser mode: settings match ARCHITECTURE section 12 and allow on-demand runs' -Condition (
        [bool](& $expectedSettings $browserTask.Settings)) -Detail ($browserTask.Settings | Select-Object ExecutionTimeLimit, DisallowStartIfOnBatteries, StopIfGoingOnBatteries, MultipleInstances, StartWhenAvailable, Priority, RestartCount, RestartInterval, AllowDemandStart | Out-String)

    $logonTask = New-PtTaskDefinition -RepoRoot $fakeRoot -NodeExe 'C:\Program Files\nodejs\node.exe' -UserId $userId -Trigger Logon
    $logonTriggers = @(@($logonTask.Triggers) | Where-Object { $null -ne $_ })
    Assert-That -Name 'Logon mode: one trigger, at logon of the current user, no delay' -Condition (
        $logonTriggers.Count -eq 1 -and $logonTriggers[0].CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger' -and
        $logonTriggers[0].UserId -eq $userId -and -not $logonTriggers[0].Delay -and (Get-PtTaskTriggerMode -Task $logonTask) -eq 'Logon')
    Assert-That -Name 'Logon mode: same action, principal and settings' -Condition (
        @($logonTask.Actions)[0].Arguments -eq $action.Arguments -and $logonTask.Principal.UserId -eq $userId -and
        [bool](& $expectedSettings $logonTask.Settings) -and $logonTask.Description -match 'at logon')
    $delayed = New-PtTaskDefinition -RepoRoot $fakeRoot -NodeExe 'C:\Program Files\nodejs\node.exe' -UserId $userId -Trigger Logon -LogonDelaySeconds 90
    $delayedTrigger = @(@($delayed.Triggers) | Where-Object { $null -ne $_ })[0]
    Assert-That -Name 'Logon mode: -LogonDelaySeconds 90 becomes the trigger delay PT1M30S' -Condition (
        $delayedTrigger.Delay -eq 'PT1M30S' -and (Format-PtTaskTrigger -Task $delayed) -match 'delay PT1M30S') -Detail "$($delayedTrigger.Delay)"
}

# ---------------------------------------------------------------------------------------------
Write-Host ''
Write-Host 'The unattended update (install.ps1 and portly.ps1 functions)' -ForegroundColor White

# Both scripts run as soon as they are loaded, so only their functions are loaded here.
foreach ($scriptName in @('install.ps1', 'portly.ps1')) {
    $parseTokens = $null
    $parseErrors = $null
    $scriptAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot $scriptName), [ref]$parseTokens, [ref]$parseErrors)
    foreach ($definition in $scriptAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)) {
        . ([scriptblock]::Create($definition.Extent.Text))
    }
}

# The table shared/src/version.test.ts passes too, so the installer and the server agree.
$versionTable = [System.IO.File]::ReadAllText((Join-Path $repoRoot 'shared\src\__fixtures__\version-order.json')) | ConvertFrom-Json
$versionProblems = New-Object System.Collections.Generic.List[string]
$ascending = @($versionTable.ascending)
for ($i = 0; $i -lt $ascending.Count; $i++) {
    for ($j = 0; $j -lt $ascending.Count; $j++) {
        $order = Compare-InstVersion -One $ascending[$i] -Other $ascending[$j]
        if ($null -eq $order -or [System.Math]::Sign($order) -ne [System.Math]::Sign($i - $j)) { $versionProblems.Add("$($ascending[$i]) against $($ascending[$j]): $order") }
    }
}
foreach ($pair in @($versionTable.equal)) {
    if ((Compare-InstVersion -One $pair[0] -Other $pair[1]) -ne 0) { $versionProblems.Add("$($pair[0]) equals $($pair[1])") }
}
foreach ($bad in @($versionTable.invalid)) {
    if ($null -ne (Compare-InstVersion -One $bad -Other '1.2.3') -or $null -ne (Compare-InstVersion -One '1.2.3' -Other $bad)) { $versionProblems.Add("reads '$bad'") }
    if ((Test-InstNewer -Candidate $bad -Than '1.2.3') -or (Test-InstNewer -Candidate '1.2.3' -Than $bad)) { $versionProblems.Add("counts '$bad' as newer") }
}
Assert-That -Name 'Compare-InstVersion passes the table of shared/src/version.ts' -Condition ($versionProblems.Count -eq 0) -Detail ($versionProblems -join '; ')
Assert-That -Name 'Compare-InstVersion reads nothing longer than 40 characters, as shared/src/version.ts' -Condition (
    $null -ne (Compare-InstVersion -One "1.2.3-$('a' * 34)" -Other '1.2.3') -and $null -eq (Compare-InstVersion -One "1.2.3-$('a' * 35)" -Other '1.2.3'))
Assert-That -Name 'Test-InstNewer: only a certainly newer version' -Condition (
    (Test-InstNewer -Candidate '0.2.0-alpha.10' -Than '0.2.0-alpha.9') -and -not (Test-InstNewer -Candidate '0.2.0-alpha.9' -Than '0.2.0-alpha.10') -and
    -not (Test-InstNewer -Candidate '0.2.0-alpha.7' -Than '0.2.0-alpha.7'))

Assert-That -Name 'ConvertTo-PtMaskedLine masks a home folder anywhere, and any C:\Users path' -Condition (
    (ConvertTo-PtMaskedLine -Line 'Could not move D:\Profiles\You\x to y' -HomeDir 'd:\profiles\you') -ceq 'Could not move ~\x to y' -and
    (ConvertTo-PtMaskedLine -Line 'in C:\Users\Riley Hollis\AppData\Local\Portly' -HomeDir '') -ceq 'in C:\Users\~\AppData\Local\Portly' -and
    (ConvertTo-PtMaskedLine -Line 'plain text' -HomeDir '') -ceq 'plain text' -and (ConvertTo-PtMaskedLine -Line '' -HomeDir '') -ceq '')

$fakeInstaller = Join-Path $workDir 'fake-installer.ps1'
[System.IO.File]::WriteAllLines($fakeInstaller, [string[]]@(
        'Write-Host "Unpacking into $env:USERPROFILE\app.new"',
        'Write-Warning "From $env:USERPROFILE\warned"',
        '[Console]::Error.WriteLine("Error in $env:USERPROFILE\stderr")',
        'exit 7'))
$updateLog = Join-Path $workDir 'update-logs\update.log'
$loggedCode = Invoke-PtLoggedInstall -Powershell (Get-Process -Id $PID).Path -Installer $fakeInstaller -Arguments @() -LogFile $updateLog
$loggedText = [System.IO.File]::ReadAllText($updateLog)
Assert-That -Name 'Invoke-PtLoggedInstall passes the exit code on and keeps every kind of output, with the home folder masked' -Condition (
    $loggedCode -eq 7 -and $loggedText.Contains('Unpacking into ~\app.new') -and $loggedText.Contains('~\warned') -and $loggedText.Contains('~\stderr') -and
    $loggedText.IndexOf($env:USERPROFILE, [System.StringComparison]::OrdinalIgnoreCase) -lt 0) -Detail "exit $loggedCode`n$loggedText"
$null = Invoke-PtLoggedInstall -Powershell (Get-Process -Id $PID).Path -Installer $fakeInstaller -Arguments @() -LogFile $updateLog
Assert-That -Name 'Invoke-PtLoggedInstall replaces the log on each run' -Condition (
    ([regex]::Matches([System.IO.File]::ReadAllText($updateLog), 'Unpacking')).Count -eq 1)

# What --unattended hands the installer, without running one.
$realLoggedInstall = ${function:Invoke-PtLoggedInstall}
function Invoke-PtLoggedInstall {
    param($Powershell, $Installer, $Arguments, $LogFile)
    $script:loggedArguments = @($Arguments)
    $script:loggedFile = $LogFile
    return 7
}
$unattendedRoot = Join-Path $workDir 'unattended\app'
$null = New-Item -ItemType Directory -Path (Join-Path $unattendedRoot 'scripts') -Force
[System.IO.File]::WriteAllText((Join-Path $unattendedRoot 'scripts\install.ps1'), 'exit 0')
$unattendedCode = Invoke-PtReleaseUpdate -RepoRoot $unattendedRoot -Info ([pscustomobject]@{ releaseRepo = 'example/portly' }) -Options @('--unattended')
$statusIndex = [array]::IndexOf($script:loggedArguments, '-StatusFile')
Assert-That -Name 'portly --update --unattended: only a newer version, no browser, the status file and update.log in the data folder' -Condition (
    $unattendedCode -eq 7 -and $script:loggedArguments -contains '-OnlyNewer' -and $script:loggedArguments -contains '-NoBrowser' -and
    $statusIndex -ge 0 -and $script:loggedArguments[$statusIndex + 1] -like '*\update-status.json' -and
    $script:loggedFile -like '*\logs\update.log' -and $script:loggedArguments -notcontains '-Force' -and
    $script:loggedArguments[0] -eq '-InstallDir' -and $script:loggedArguments[1] -eq (Split-Path -Parent $unattendedRoot)) -Detail ($script:loggedArguments -join ' ')
${function:Invoke-PtLoggedInstall} = $realLoggedInstall
$releaseDirty = Invoke-PtReleaseUpdate -RepoRoot $unattendedRoot -Info ([pscustomobject]@{ releaseRepo = 'example/portly' }) -Options @('--allow-dirty')
Assert-That -Name 'portly update in a release install refuses a checkout-only option with 2' -Condition ($releaseDirty -eq 2)

# The look (Common.ps1, "Output"): plain here, since the output is captured.
Assert-That -Name 'the Harbor theme is off when output is redirected, and Format-PtStyle then returns the text unchanged' -Condition (
    -not (Test-PtFancyOutput) -and (Format-PtStyle Teal 'abc' -Bold) -ceq 'abc')
Assert-That -Name 'ConvertTo-PtProcessArgument quotes spaces, quotes, trailing backslashes and empty arguments' -Condition (
    (ConvertTo-PtProcessArgument 'plain') -ceq 'plain' -and (ConvertTo-PtProcessArgument 'C:\a b\c\') -ceq '"C:\a b\c\\"' -and
    (ConvertTo-PtProcessArgument 'say "hi"') -ceq '"say \"hi\""' -and (ConvertTo-PtProcessArgument '') -ceq '""')
# The spinner frame never wraps: a wrapped frame makes `r return only to its last row, and the
# frames of a long step pile up on screen instead of overwriting each other.
$ellipsis = [string][char]0x2026
$longLabel = 'Unpacking into C:\Users\you\AppData\Local\Programs\Portly\app.new'
$fitCut = Format-PtFitText -Text $longLabel -Width 20
Assert-That -Name 'Format-PtFitText keeps short text and cuts long text to the width with an ellipsis' -Condition (
    (Format-PtFitText -Text 'short' -Width 20) -ceq 'short' -and $fitCut.Length -eq 20 -and $fitCut.EndsWith($ellipsis) -and
    $fitCut.StartsWith('Unpacking into C:\U') -and (Format-PtFitText -Text 'abc' -Width 0) -ceq '') -Detail $fitCut
$styledSuffix = "$([char]27)[2m$([char]27)[38;2;1;2;3m12s$([char]27)[0m"
Assert-That -Name 'Measure-PtVisibleLength leaves ANSI escapes out' -Condition ((Measure-PtVisibleLength $styledSuffix) -eq 3)
$frames = @(foreach ($w in 20, 40, 60, 61, 80, 200) { Format-PtSpinnerLine -Frame 3 -Label $longLabel -Suffix $styledSuffix -Width $w })
$frameLengths = @($frames | ForEach-Object { Measure-PtVisibleLength $_ })
Assert-That -Name 'Format-PtSpinnerLine fits a long label in width - 1 columns at 20, 40, 60, 61, 80 and 200 columns' -Condition (
    $frameLengths[0] -le 19 -and $frameLengths[1] -le 39 -and $frameLengths[2] -le 59 -and $frameLengths[3] -le 60 -and
    $frameLengths[4] -le 79 -and $frameLengths[5] -le 199 -and $frames[2].EndsWith($styledSuffix) -and
    $frames[2].Contains($ellipsis) -and $frames[5].Contains($longLabel) -and -not $frames[5].Contains($ellipsis)) -Detail ($frameLengths -join ', ')
$narrowFrame = Format-PtSpinnerLine -Frame 0 -Label $longLabel -Suffix ('x' * 30) -Width 40
Assert-That -Name 'Format-PtSpinnerLine drops a suffix that leaves the label too little room' -Condition (
    -not $narrowFrame.Contains('xxx') -and (Measure-PtVisibleLength $narrowFrame) -eq 39) -Detail $narrowFrame
Assert-That -Name 'Format-PtSpinnerLine draws nothing when the width is unknown (0) or tiny' -Condition (
    (Format-PtSpinnerLine -Frame 0 -Label 'x' -Width 0) -ceq '' -and (Format-PtSpinnerLine -Frame 0 -Label 'x' -Width 10) -ceq '')
$fakeStreamed = Join-Path $workDir 'fake-streamed.ps1'
[System.IO.File]::WriteAllLines($fakeStreamed, [string[]]@('Write-Host "==> A step"', 'Write-Host "OK  done"', '[Console]::Error.WriteLine("on stderr")', 'exit 3'))
$streamedCode = Invoke-PtStreamedProcess -FilePath (Get-Process -Id $PID).Path -Arguments @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $fakeStreamed) | Select-Object -Last 1
Assert-That -Name 'Invoke-PtStreamedProcess reads stdout and stderr to the end and passes the exit code on' -Condition ($streamedCode -eq 3) -Detail "$streamedCode"

if ((Test-PtWindows) -and (Test-PtScheduledTasksAvailable)) {
    $updaterRoot = 'C:\Install\app'
    $updaterUser = Get-PtCurrentUserId
    $updater = New-PtUpdaterDefinition -RepoRoot $updaterRoot -UserId $updaterUser
    $updaterAction = @($updater.Actions)[0]
    Assert-That -Name 'the updater task runs conhost --headless powershell portly.ps1 --update --unattended, with nothing else on its command line' -Condition (
        $updaterAction.Execute -eq "$env:SystemRoot\System32\conhost.exe" -and
        $updaterAction.Arguments -eq ('--headless "{0}\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "C:\Install\app\scripts\portly.ps1" --update --unattended' -f $env:SystemRoot)) -Detail $updaterAction.Arguments
    Assert-That -Name 'the updater task never works inside the install, which could then not be renamed' -Condition (
        $updaterAction.WorkingDirectory -and -not $updaterAction.WorkingDirectory.StartsWith($updaterRoot, [System.StringComparison]::OrdinalIgnoreCase)) -Detail $updaterAction.WorkingDirectory
    Assert-That -Name 'the updater task has no trigger, and runs as the current user, Interactive, Limited' -Condition (
        @(@($updater.Triggers) | Where-Object { $null -ne $_ }).Count -eq 0 -and $updater.Principal.UserId -eq $updaterUser -and
        "$($updater.Principal.LogonType)" -eq 'Interactive' -and "$($updater.Principal.RunLevel)" -eq 'Limited')
    Assert-That -Name 'the updater task: 15 minutes at most, below the server''s 20, on battery too, one at a time, on demand, no restarts' -Condition (
        $updater.Settings.ExecutionTimeLimit -eq 'PT15M' -and $updater.Settings.DisallowStartIfOnBatteries -eq $false -and
        $updater.Settings.StopIfGoingOnBatteries -eq $false -and "$($updater.Settings.MultipleInstances)" -eq 'IgnoreNew' -and
        $updater.Settings.AllowDemandStart -eq $true -and $updater.Settings.RestartCount -eq 0) -Detail "$($updater.Settings.ExecutionTimeLimit) $($updater.Settings.RestartCount)"
    Assert-That -Name 'Test-PtUpdaterCurrent: the same definition is current, none or another install is not' -Condition (
        (Test-PtUpdaterCurrent -Task $updater -Definition $updater) -and -not (Test-PtUpdaterCurrent -Task $null -Definition $updater) -and
        -not (Test-PtUpdaterCurrent -Task (New-PtUpdaterDefinition -RepoRoot 'C:\Other\app' -UserId $updaterUser) -Definition $updater))
}

# ---------------------------------------------------------------------------------------------
Write-Host ''
Write-Host 'Extension ID and native host' -ForegroundColor White

# Observed values: Chromium's own vectors (components/crx_file/id_util_unittest.cc), where
# GenerateId hashes its input as GenerateIdFromPublicKey hashes the DER key. They pin the
# hash -> a-p mapping to the browser's implementation, not to ours.
foreach ($vector in @(@('test', 'jpignaibiiemhngfjkcpokkamffknabf'), @('_', 'ncocknphbhhlhkikpnnlmbcnbgdempcd'))) {
    $vectorHash = Get-PtSha256 -Bytes ([System.Text.Encoding]::ASCII.GetBytes($vector[0]))
    Assert-That -Name "ConvertTo-PtExtensionId matches Chromium's vector for '$($vector[0])'" -Condition (
        (ConvertTo-PtExtensionId -Hash $vectorHash) -ceq $vector[1]) -Detail (ConvertTo-PtExtensionId -Hash $vectorHash)
}
# The ID Chrome gives an extension folder loaded unpacked without a "key" (SHA-256 of the UTF-16LE
# path), for a placeholder path: computed, and the ID the docs may quote as the
# old ID.
$pathHash = Get-PtSha256 -Bytes ([System.Text.Encoding]::Unicode.GetBytes('C:\Users\you\Coding\Portly\extension'))
Assert-That -Name 'ConvertTo-PtExtensionId gives the path-derived ID the docs quote' -Condition (
    (ConvertTo-PtExtensionId -Hash $pathHash) -ceq 'nlcmhdhddjfnkoghpbkgbneedjlphmbl') -Detail (ConvertTo-PtExtensionId -Hash $pathHash)
# A fixed RSA-2048 public key and its ID, computed independently with Node's crypto.
$vectorKey = 'MIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIBCgKCAQEAwSv/UP1vJ8MyvwqBWm4lcTFePyJYPWixf8yHB9liQC7X0XyYLooDgSv2xh0VeWPLaoGwwg5AR4n4ngv0MAi5YtQzStMwY64ClckW+d490mOiQzZkz9dFPFELVhxqqcXg+AlYwmO2y1NnI0FGoCxdyyoZ/5LcBzeFWyArHOUI+hl6leGBcCJSgeF4qFpk2jliql05TCoEDvk54DgVzrE5UPIQtu+ZxPNj/ynpliG0kFGgB5RWp6c8S3OjOuYmMG95le14WLoDN8o5K43IkjBhucwyHoJ/uCjInoJtKEY9Co2V6ZwJGjO1EovHqYW7JO9YIa1dXd19GHeLSwPScWtknQIDAQAB'
$vectorId = 'fndafcppdecimanmjfaoopdcbomgldng'
Assert-That -Name 'Get-PtExtensionIdFromKey matches the fixed key vector' -Condition ((Get-PtExtensionIdFromKey -Key $vectorKey) -ceq $vectorId)
Assert-That -Name 'Get-PtExtensionIdFromKey ignores whitespace in the key' -Condition (
    (Get-PtExtensionIdFromKey -Key ($vectorKey.Substring(0, 100) + "`r`n  " + $vectorKey.Substring(100))) -ceq $vectorId)
Assert-That -Name 'Get-PtExtensionIdFromKey ignores PEM armour lines (as Chrome and extension-id.mjs do)' -Condition (
    (Get-PtExtensionIdFromKey -Key ("-----BEGIN PUBLIC KEY-----`n" + $vectorKey.Substring(0, 64) + "`n" + $vectorKey.Substring(64) + "`n-----END PUBLIC KEY-----`n")) -ceq $vectorId)
Assert-Throws -Name 'Get-PtExtensionIdFromKey rejects invalid base64' -Action { Get-PtExtensionIdFromKey -Key 'not base64!' } -Pattern 'base64'
Assert-Throws -Name 'Get-PtExtensionIdFromKey rejects an empty key' -Action { Get-PtExtensionIdFromKey -Key "-----BEGIN PUBLIC KEY-----`n-----END PUBLIC KEY-----" } -Pattern 'base64'
Assert-Throws -Name 'Get-PtExtensionIdFromKey rejects data that is not a public key' -Action { Get-PtExtensionIdFromKey -Key ([System.Convert]::ToBase64String((New-Object byte[] 300))) } -Pattern 'public key'

$manifestWithKey = Join-Path $workDir 'manifest-key.json'
[System.IO.File]::WriteAllText($manifestWithKey, ('{"manifest_version":3,"name":"x","key":"' + $vectorKey + '"}'))
$manifestNoKey = Join-Path $workDir 'manifest-nokey.json'
[System.IO.File]::WriteAllText($manifestNoKey, '{"manifest_version":3,"name":"x"}')
Assert-That -Name 'Get-PtExtensionIdFromManifest reads the "key"' -Condition ((Get-PtExtensionIdFromManifest -ManifestPath $manifestWithKey) -ceq $vectorId)
Assert-Throws -Name 'Get-PtExtensionIdFromManifest fails clearly without a "key"' -Action { Get-PtExtensionIdFromManifest -ManifestPath $manifestNoKey } -Pattern 'has no "key" entry.*-NoNativeHost'
Assert-Throws -Name 'Get-PtExtensionIdFromManifest fails clearly for a missing manifest' -Action { Get-PtExtensionIdFromManifest -ManifestPath (Join-Path $workDir 'none.json') } -Pattern 'missing'

# Cross-check the repository's own manifest against Node's crypto (same algorithm, other code).
$realManifest = Join-Path $repoRoot 'extension\manifest.json'
$realManifestKey = Get-PtProperty ([System.IO.File]::ReadAllText($realManifest) | ConvertFrom-Json) 'key'
$repoExtensionId = $null
if ($realManifestKey -is [string] -and $realManifestKey) {
    $repoExtensionId = Get-PtExtensionIdFromManifest -ManifestPath $realManifest
    $nodeScript = "const fs=require('fs'),c=require('crypto');const k=JSON.parse(fs.readFileSync(process.argv[1],'utf8')).key;" +
        "process.stdout.write([...c.createHash('sha256').update(Buffer.from(k,'base64')).digest('hex').slice(0,32)].map(x=>String.fromCharCode(97+parseInt(x,16))).join(''));"
    $nodeScript = $nodeScript.Replace('process.argv[1]', 'process.argv[2]')
    $scriptFile = Join-Path $workDir 'extension-id.cjs'
    [System.IO.File]::WriteAllText($scriptFile, $nodeScript)
    $nodeId = "$(& $checkNode $scriptFile $realManifest)".Trim()
    Assert-That -Name "extension\manifest.json: the PowerShell and Node IDs agree ($repoExtensionId)" -Condition ($repoExtensionId -ceq $nodeId) -Detail "PowerShell $repoExtensionId, Node $nodeId"

    # The extension's own constant and every ID quoted in the docs must be this one (the docs tell
    # users to check the ID shown on chrome://extensions). The extension's old, folder-derived ID
    # may be quoted as such.
    $launcherJs = Join-Path $repoRoot 'extension\lib\launcher.js'
    if (Test-Path -LiteralPath $launcherJs -PathType Leaf) {
        $pinned = [regex]::Match([System.IO.File]::ReadAllText($launcherJs), "PINNED_EXTENSION_ID\s*=\s*['""]([a-p]{32})['""]")
        Assert-That -Name 'extension\lib\launcher.js PINNED_EXTENSION_ID is the ID the installer allows' -Condition (
            $pinned.Success -and $pinned.Groups[1].Value -ceq $repoExtensionId) -Detail $(if ($pinned.Success) { $pinned.Groups[1].Value } else { 'PINNED_EXTENSION_ID not found' })
    }
    $oldPathId = 'nlcmhdhddjfnkoghpbkgbneedjlphmbl'
    $docFiles = @(
        @(Get-ChildItem -LiteralPath (Join-Path $repoRoot 'docs') -Filter '*.md' -Recurse -File) +
        @(foreach ($name in @('README.md', 'native-host\README.md', 'scripts\README.md', 'extension\README.md')) {
                $candidate = Join-Path $repoRoot $name
                if (Test-Path -LiteralPath $candidate -PathType Leaf) { Get-Item -LiteralPath $candidate }
            }))
    $staleIds = New-Object System.Collections.Generic.List[string]
    foreach ($doc in $docFiles) {
        foreach ($match in [regex]::Matches([System.IO.File]::ReadAllText($doc.FullName), '(?<![A-Za-z0-9+])[a-p]{32}(?![A-Za-z0-9+])')) {
            if ($match.Value -cne $repoExtensionId -and $match.Value -cne $oldPathId) {
                $staleIds.Add("$($doc.FullName.Substring($repoRoot.Length).TrimStart('\')): $($match.Value)")
            }
        }
    }
    Assert-That -Name "the docs quote no extension ID other than $repoExtensionId" -Condition ($staleIds.Count -eq 0) -Detail ($staleIds -join '; ')
} else {
    Write-Host '  note  extension\manifest.json has no "key" yet; the installer will refuse to register the native host' -ForegroundColor DarkYellow
}

Assert-That -Name 'ConvertTo-PtJsonString escapes quotes, backslashes, controls and non-ASCII' -Condition (
    (ConvertTo-PtJsonString ('a"b\c' + [char]0xE9 + "`t")) -ceq '"a\"b\\c\u00e9\u0009"' -and
    ((ConvertTo-PtJsonString ('C:\Users\Jos' + [char]0xE9)) | ConvertFrom-Json) -ceq ('C:\Users\Jos' + [char]0xE9))
$ibm437 = [System.Text.Encoding]::GetEncoding(437, [System.Text.EncoderFallback]::ExceptionFallback, [System.Text.DecoderFallback]::ExceptionFallback)
# (Functions that return an array with "return , $array" are assigned, never wrapped in @().)
$asciiBytes = ConvertTo-PtBatchBytes -Text 'abc'
$oemBytes = ConvertTo-PtBatchBytes -Text ('Jos' + [char]0xE9) -Encoding $ibm437
Assert-That -Name 'ConvertTo-PtBatchBytes: ASCII stays ASCII, other text uses the OEM code page' -Condition (
    ($asciiBytes -join ',') -eq '97,98,99' -and ($oemBytes -join ',') -eq '74,111,115,130') -Detail "$($asciiBytes -join ',') / $($oemBytes -join ',')"
Assert-Throws -Name 'ConvertTo-PtBatchBytes fails clearly for characters the code page lacks' -Action {
    ConvertTo-PtBatchBytes -Text ('C:\' + [char]0x4E2D + '\node.exe') -Encoding $ibm437 } -Pattern '-NodePath'

$hostId = 'abcdefghijklmnopabcdefghijklmnop'
$hostOrigin = "chrome-extension://$hostId/"
$hostDir = Join-Path $workDir 'profile with spaces\Portly\native-host'
$percentNode = 'C:\Tools 100%\node.exe'
$plan = New-PtNativeHostPlan -RepoRoot $repoRoot -NodeExe $percentNode -ExtensionId $hostId -Destination $hostDir
$planFiles = @{}
foreach ($file in @($plan.Files)) { $planFiles[$file.Name] = $file }
Assert-That -Name 'New-PtNativeHostPlan: launcher.cmd, launcher.mjs, host manifest and config.json in the folder' -Condition (
    @($plan.Files).Count -eq 4 -and $planFiles.ContainsKey('launcher.cmd') -and $planFiles.ContainsKey('launcher.mjs') -and
    $planFiles.ContainsKey('com.portly.launcher.json') -and $planFiles.ContainsKey('config.json') -and
    @(@($plan.Files) | Where-Object { (Split-Path -Parent $_.Path) -ne $hostDir }).Count -eq 0)
$cmdText = $planFiles['launcher.cmd'].Text
Assert-That -Name 'launcher.cmd: @echo off, absolute node.exe (percent doubled), %~dp0launcher.mjs %*, CRLF, no "start"' -Condition (
    $cmdText.StartsWith("@echo off`r`n") -and $cmdText.Contains('"C:\Tools 100%%\node.exe" "%~dp0launcher.mjs" %*' + "`r`n") -and
    ([regex]::Matches($cmdText, '(?<!\r)\n')).Count -eq 0 -and $cmdText -notmatch '(?im)^\s*start\b' -and -not $cmdText.Contains('{{')) -Detail $cmdText
Assert-That -Name 'launcher.mjs is copied byte for byte' -Condition (
    [System.Convert]::ToBase64String([byte[]]$planFiles['launcher.mjs'].Bytes) -ceq
    [System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes((Join-Path $repoRoot 'native-host\launcher.mjs'))))
$hostManifest = $planFiles['com.portly.launcher.json'].Text | ConvertFrom-Json
Assert-That -Name 'host manifest: name, non-empty description, absolute path to launcher.cmd, stdio, exact allowed origin' -Condition (
    $hostManifest.name -ceq 'com.portly.launcher' -and
    $hostManifest.description -ceq 'Portly launcher (starts the Portly Server scheduled task)' -and
    $hostManifest.path -ceq (Join-Path $hostDir 'launcher.cmd') -and $hostManifest.type -ceq 'stdio' -and
    (@($hostManifest.allowed_origins) -join '|') -ceq $hostOrigin -and $plan.ManifestPath -ceq (Join-Path $hostDir 'com.portly.launcher.json')) -Detail $planFiles['com.portly.launcher.json'].Text
$hostConfig = $planFiles['config.json'].Text | ConvertFrom-Json
Assert-That -Name 'config.json allows exactly the extension origin' -Condition ((@($hostConfig.allowedOrigins) -join '|') -ceq $hostOrigin -and $hostConfig.version -eq 1)
Assert-That -Name 'registry: HKCU Chrome and Edge NativeMessagingHosts keys -> the host manifest' -Condition (
    (@($plan.Registry | ForEach-Object { $_.SubKey }) -join '|') -ceq
    'Software\Google\Chrome\NativeMessagingHosts\com.portly.launcher|Software\Microsoft\Edge\NativeMessagingHosts\com.portly.launcher' -and
    @($plan.Registry | Where-Object { $_.Value -cne $plan.ManifestPath }).Count -eq 0)
Assert-That -Name 'the default folder is %LOCALAPPDATA%\Portly\native-host' -Condition (
    (Get-PtNativeHostDir) -eq (Join-Path ([System.Environment]::GetFolderPath('LocalApplicationData')) 'Portly\native-host'))
Assert-Throws -Name 'New-PtNativeHostPlan rejects an upper-case extension ID' -Action { New-PtNativeHostPlan -RepoRoot $repoRoot -NodeExe $percentNode -ExtensionId $hostId.ToUpperInvariant() -Destination $hostDir } -Pattern 'Not an extension ID'
Assert-Throws -Name 'New-PtNativeHostPlan rejects a short extension ID' -Action { New-PtNativeHostPlan -RepoRoot $repoRoot -NodeExe $percentNode -ExtensionId 'abc' -Destination $hostDir } -Pattern 'Not an extension ID'

# Install into the temporary folder with the real node.exe and a fake registry.
$livePlan = New-PtNativeHostPlan -RepoRoot $repoRoot -NodeExe $checkNode -ExtensionId $hostId -Destination $hostDir
$fakeRegistry = @{}
$writer = { param([string]$SubKey, [string]$Value) $fakeRegistry[$SubKey] = $Value }
Install-PtNativeHost -Plan $livePlan -RegistryWriter $writer
Install-PtNativeHost -Plan $livePlan -RegistryWriter $writer
$writtenOk = @(@($livePlan.Files) | Where-Object {
        -not (Test-Path -LiteralPath $_.Path -PathType Leaf) -or
        [System.Convert]::ToBase64String([System.IO.File]::ReadAllBytes($_.Path)) -cne [System.Convert]::ToBase64String([byte[]]$_.Bytes)
    }).Count -eq 0
Assert-That -Name 'Install-PtNativeHost writes every file (twice: idempotent) and both registry values' -Condition (
    $writtenOk -and $fakeRegistry.Count -eq 2 -and $fakeRegistry['Software\Google\Chrome\NativeMessagingHosts\com.portly.launcher'] -ceq $livePlan.ManifestPath -and
    $fakeRegistry['Software\Microsoft\Edge\NativeMessagingHosts\com.portly.launcher'] -ceq $livePlan.ManifestPath)
Assert-That -Name 'Get-PtLauncherNodePath reads node.exe back from launcher.cmd' -Condition ((Get-PtLauncherNodePath -LauncherCmd $livePlan.LauncherPath) -ceq $checkNode)
$freshCopy = Test-PtInstalledLauncherCurrent -InstalledDir $hostDir -RepoRoot $repoRoot
$staleCopyDir = Join-Path $workDir 'old-copy\native-host'
$null = New-Item -ItemType Directory -Path $staleCopyDir -Force
[System.IO.File]::WriteAllText((Join-Path $staleCopyDir 'launcher.mjs'), '// an older launcher')
$staleCopy = Test-PtInstalledLauncherCurrent -InstalledDir $staleCopyDir -RepoRoot $repoRoot
$noCopy = Test-PtInstalledLauncherCurrent -InstalledDir (Join-Path $workDir 'no-copy') -RepoRoot $repoRoot
Assert-That -Name 'Test-PtInstalledLauncherCurrent: true for a fresh copy, false for an older one, null without one' -Condition (
    $freshCopy -is [bool] -and $freshCopy -and $staleCopy -is [bool] -and -not $staleCopy -and $null -eq $noCopy) -Detail "$freshCopy / $staleCopy / $noCopy"

$reader = { param([string]$SubKey) if ($fakeRegistry.ContainsKey($SubKey)) { $fakeRegistry[$SubKey] } else { $null } }
$hostStatus = Get-PtNativeHostStatus -ExpectedId $hostId -RegistryReader $reader
Assert-That -Name 'Get-PtNativeHostStatus: both browsers registered, no problems' -Condition (
    @($hostStatus).Count -eq 2 -and @($hostStatus | Where-Object { $_.Registered -and @($_.Problems).Count -eq 0 }).Count -eq 2) -Detail (($hostStatus | ForEach-Object { "$($_.Browser): $(@($_.Problems) -join '; ')" }) -join ' / ')
$otherId = 'ponmlkjihgfedcbaponmlkjihgfedcba'
$wrongId = Get-PtNativeHostStatus -ExpectedId $otherId -RegistryReader $reader
Assert-That -Name 'Get-PtNativeHostStatus: reports allowed_origins and config.json not naming the current extension ID' -Condition (
    @($wrongId | Where-Object { (@($_.Problems) -join ' ') -match 'allowed_origins lists chrome-extension://abcdefghijklmnopabcdefghijklmnop/, not chrome-extension://ponm' -and (@($_.Problems) -join ' ') -match 'config\.json does not allow' }).Count -eq 2)
$partial = Get-PtNativeHostStatus -ExpectedId $hostId -RegistryReader {
    param([string]$SubKey)
    if ($SubKey -like '*Google*') { return $null }
    return ''
}
Assert-That -Name 'Get-PtNativeHostStatus: a missing key is "not registered", an empty one is a problem' -Condition (
    -not $partial[0].Registered -and @($partial[0].Problems).Count -eq 0 -and $partial[1].Registered -and (@($partial[1].Problems) -join ' ') -match 'no default value')
$missingManifest = Get-PtNativeHostStatus -ExpectedId $hostId -RegistryReader { param([string]$SubKey) Join-Path $workDir 'gone\com.portly.launcher.json' }
Assert-That -Name 'Get-PtNativeHostStatus: reports a registered manifest that does not exist' -Condition (
    @($missingManifest | Where-Object { (@($_.Problems) -join ' ') -match 'does not exist' }).Count -eq 2)
$staleDir = Join-Path $workDir 'stale\native-host'
$stalePlan = New-PtNativeHostPlan -RepoRoot $repoRoot -NodeExe (Join-Path $workDir 'old-node\node.exe') -ExtensionId $hostId -Destination $staleDir
Install-PtNativeHost -Plan $stalePlan -RegistryWriter { param($SubKey, $Value) }
$stale = Get-PtNativeHostStatus -ExpectedId $hostId -RegistryReader { param([string]$SubKey) $stalePlan.ManifestPath }
Assert-That -Name 'Get-PtNativeHostStatus: reports a launcher whose node.exe no longer exists' -Condition (
    @($stale | Where-Object { (@($_.Problems) -join ' ') -match 'node\.exe no longer exists' }).Count -eq 2)

# The generated launcher.cmd, run exactly as Chrome runs a native host. schtasks.exe is always
# replaced by scripts\tests\schtasks-stub.mjs (preloaded through NODE_OPTIONS, which reaches node
# through launcher.cmd like the browser's environment; it fails closed), so these checks can never
# run the real "Portly Server" task. The stub appends each call to $StubLog.
function Invoke-PtHostLikeChrome {
    param(
        [Parameter(Mandatory)][string]$LauncherCmd,
        [Parameter(Mandatory)][string]$Origin,
        [Parameter(Mandatory)][string]$RequestJson,
        [ValidateSet('success', 'missing', 'denied')][string]$Schtasks = 'success',
        [string]$StubLog = (Join-Path $workDir 'schtasks-stub.jsonl')
    )
    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = $(if ($env:ComSpec) { $env:ComSpec } else { "$env:SystemRoot\System32\cmd.exe" })
    $startInfo.Arguments = '/d /s /c ""{0}" {1} --parent-window=0"' -f $LauncherCmd, $Origin
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardInput = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $stubUrl = ([System.Uri](Join-Path $PSScriptRoot 'tests\schtasks-stub.mjs')).AbsoluteUri
    $startInfo.EnvironmentVariables['NODE_OPTIONS'] = "--import=$stubUrl"
    $startInfo.EnvironmentVariables['PORTLY_TEST_SCHTASKS'] = $Schtasks
    $startInfo.EnvironmentVariables['PORTLY_TEST_SCHTASKS_LOG'] = $StubLog
    if (Test-Path -LiteralPath $StubLog) { Remove-Item -LiteralPath $StubLog -Force }
    # Windows PowerShell 5.1 (.NET Framework) writes the console input encoding's preamble into a
    # redirected stdin when the process starts: with the UTF-8 code page (chcp 65001) that is a
    # byte-order mark in front of the length prefix, which no browser ever sends. Start the host
    # with a preamble-free encoding, then restore the console's.
    $savedInputEncoding = $null
    try {
        if ([Console]::InputEncoding.CodePage -eq 65001 -and [Console]::InputEncoding.GetPreamble().Length -gt 0) {
            $savedInputEncoding = [Console]::InputEncoding
            [Console]::InputEncoding = New-Object System.Text.UTF8Encoding -ArgumentList $false
        }
    } catch {
        $savedInputEncoding = $null
    }
    try {
        $process = [System.Diagnostics.Process]::Start($startInfo)
    } finally {
        if ($null -ne $savedInputEncoding) {
            try { [Console]::InputEncoding = $savedInputEncoding } catch { }
        }
    }
    try {
        $stdout = New-Object System.IO.MemoryStream
        $copy = $process.StandardOutput.BaseStream.CopyToAsync($stdout)
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $body = [System.Text.Encoding]::UTF8.GetBytes($RequestJson)
        $frame = New-Object byte[] (4 + $body.Length)
        [System.BitConverter]::GetBytes([uint32]$body.Length).CopyTo($frame, 0)
        $body.CopyTo($frame, 4)
        # Like the browser, keep stdin open: the host must answer and exit on its own.
        $process.StandardInput.BaseStream.Write($frame, 0, $frame.Length)
        $process.StandardInput.BaseStream.Flush()
        if (-not $process.WaitForExit(15000)) {
            try { $process.Kill() } catch { }
            return [pscustomobject]@{ ExitCode = $null; Frames = @(); Raw = 0; Error = 'the host did not exit within 15 s' }
        }
        $null = $copy.Wait(5000)
        $bytes = $stdout.ToArray()
        $frames = New-Object System.Collections.Generic.List[object]
        $offset = 0
        $errorText = $null
        while ($offset -lt $bytes.Length) {
            if ($bytes.Length - $offset -lt 4) { $errorText = 'truncated length prefix'; break }
            $length = [System.BitConverter]::ToUInt32($bytes, $offset)
            if ($bytes.Length - $offset - 4 -lt $length) { $errorText = 'truncated frame'; break }
            $frames.Add(([System.Text.Encoding]::UTF8.GetString($bytes, $offset + 4, [int]$length) | ConvertFrom-Json))
            $offset += 4 + [int]$length
        }
        $calls = @()
        if (Test-Path -LiteralPath $StubLog -PathType Leaf) {
            $calls = @(Get-Content -LiteralPath $StubLog | Where-Object { $_.Trim() } | ForEach-Object { $_ | ConvertFrom-Json })
        }
        return [pscustomobject]@{
            ExitCode      = $process.ExitCode
            Frames        = $frames.ToArray()
            Raw           = $bytes.Length
            Error         = $(if ($errorText) { $errorText } else { "$($stderrTask.GetAwaiter().GetResult())".Trim() })
            SchtasksCalls = $calls
        }
    } finally {
        $process.Dispose()
    }
}

$ping = Invoke-PtHostLikeChrome -LauncherCmd $livePlan.LauncherPath -Origin $hostOrigin -RequestJson '{"action":"ping"}'
Assert-That -Name 'launcher.cmd run like Chrome: ping -> exactly one pong frame, exit code 0' -Condition (
    $ping.ExitCode -eq 0 -and @($ping.Frames).Count -eq 1 -and $ping.Frames[0].ok -eq $true -and $ping.Frames[0].state -ceq 'pong' -and
    $ping.Frames[0].version -eq 1) -Detail "exit $($ping.ExitCode), $($ping.Raw) bytes, $($ping.Error)"
$foreign = Invoke-PtHostLikeChrome -LauncherCmd $livePlan.LauncherPath -Origin "chrome-extension://$otherId/" -RequestJson '{"action":"ping"}'
Assert-That -Name 'launcher.cmd run like Chrome: another extension gets bad_origin' -Condition (
    @($foreign.Frames).Count -eq 1 -and $foreign.Frames[0].ok -eq $false -and $foreign.Frames[0].error -ceq 'bad_origin') -Detail "$($foreign.Error)"
$launcherLog = Join-Path $hostDir 'launcher.log'
Assert-That -Name 'the launcher logs each request to launcher.log next to it' -Condition (
    (Test-Path -LiteralPath $launcherLog -PathType Leaf) -and ((Get-Content -LiteralPath $launcherLog -Raw) -match ' ping -> pong'))

# Nothing answers on a free port: the launcher asks Task Scheduler (here: the stub) to run the task.
$closedPort = Get-FreePort
$starting = Invoke-PtHostLikeChrome -LauncherCmd $livePlan.LauncherPath -Origin $hostOrigin -RequestJson ('{"action":"start","port":' + $closedPort + '}')
$startCall = @($starting.SchtasksCalls)
Assert-That -Name 'launcher.cmd run like Chrome: start with nothing answering -> starting, via schtasks.exe /run /tn "\Portly Server" (stubbed)' -Condition (
    @($starting.Frames).Count -eq 1 -and $starting.Frames[0].ok -eq $true -and $starting.Frames[0].state -ceq 'starting' -and
    $startCall.Count -eq 1 -and $startCall[0].file -eq "$env:SystemRoot\System32\schtasks.exe" -and
    (@($startCall[0].args) -join '|') -ceq '/run|/tn|\Portly Server') -Detail "$($starting.Error) calls: $(@($startCall | ForEach-Object { "$($_.file) $(@($_.args) -join ' ')" }) -join '; ')"
$missingTask = Invoke-PtHostLikeChrome -LauncherCmd $livePlan.LauncherPath -Origin $hostOrigin -RequestJson ('{"action":"start","port":' + $closedPort + '}') -Schtasks missing
Assert-That -Name 'launcher.cmd run like Chrome: start without the task -> task_missing' -Condition (
    @($missingTask.Frames).Count -eq 1 -and $missingTask.Frames[0].ok -eq $false -and $missingTask.Frames[0].error -ceq 'task_missing') -Detail "$($missingTask.Error)"

# A UTF-8 console (chcp 65001) must not make Windows PowerShell put a byte-order mark into the
# host's stdin (the helper above guards against it; this proves the guard works).
$utf8Console = $false
$consoleEncoding = $null
try {
    $consoleEncoding = [Console]::InputEncoding
    [Console]::InputEncoding = New-Object System.Text.UTF8Encoding -ArgumentList $true
    $utf8Console = $true
} catch {
    $utf8Console = $false
}
if ($utf8Console) {
    try {
        $utf8Ping = Invoke-PtHostLikeChrome -LauncherCmd $livePlan.LauncherPath -Origin $hostOrigin -RequestJson '{"action":"ping"}'
    } finally {
        try { [Console]::InputEncoding = $consoleEncoding } catch { }
    }
    Assert-That -Name 'launcher.cmd run like Chrome from a UTF-8 console (code page 65001): still pong' -Condition (
        @($utf8Ping.Frames).Count -eq 1 -and $utf8Ping.Frames[0].state -ceq 'pong') -Detail "$($utf8Ping.Error) $(@($utf8Ping.Frames | ForEach-Object { $_ | ConvertTo-Json -Compress }) -join ' ')"
} else {
    Write-Host '  note  no console to switch to code page 65001; the UTF-8 console check is skipped' -ForegroundColor DarkYellow
}

# Removal: fake registry, temporary folder - and never through a link.
$removedKeys = New-Object System.Collections.Generic.List[string]
$linkTarget = Join-Path $workDir 'link-target'
$null = New-Item -ItemType Directory -Path $linkTarget -Force
[System.IO.File]::WriteAllText((Join-Path $linkTarget 'keep.txt'), 'keep')
$null = New-Item -ItemType Junction -Path (Join-Path $hostDir 'junction') -Target $linkTarget
$removed = $false
$removeError = ''
try {
    $removed = Uninstall-PtNativeHost -Destination $hostDir -RegistryRemover { param([string]$SubKey) $removedKeys.Add($SubKey) }
} catch {
    $removeError = $_.Exception.Message
}
Assert-That -Name 'Uninstall-PtNativeHost removes both registry keys and the folder, not what a link inside points to' -Detail $removeError -Condition (
    $removed -and -not (Test-Path -LiteralPath $hostDir) -and (Test-Path -LiteralPath (Join-Path $linkTarget 'keep.txt')) -and
    ($removedKeys -join '|') -ceq 'Software\Google\Chrome\NativeMessagingHosts\com.portly.launcher|Software\Microsoft\Edge\NativeMessagingHosts\com.portly.launcher' -and
    (Test-Path -LiteralPath (Split-Path -Parent $hostDir)))
Assert-That -Name 'Uninstall-PtNativeHost is fine when nothing is installed' -Condition (-not (Uninstall-PtNativeHost -Destination $hostDir -RegistryRemover { param($SubKey) }))
Assert-Throws -Name 'Remove-PtNativeHostFolder refuses any folder not named native-host' -Action { Remove-PtNativeHostFolder -Path (Split-Path -Parent $hostDir) } -Pattern 'Refusing'

# ---------------------------------------------------------------------------------------------
Write-Host ''
Write-Host 'Browser-only build and publish-static.ps1' -ForegroundColor White
# publish-static.ps1 replaces a repository only when it holds nothing but names an earlier Portly
# publish has (Get-PtPublishedNames). A build that gains a top-level file not on that list is
# published once, and every later publish is then refused as "not part of a Portly build". That
# function, the helpers that work the clone (fetch and fast-forward, the .gitattributes, the
# replacement of the tracked files) and the lists they use are loaded from the script without
# running it.
$publishFunctionNames = @('Invoke-PtGit', 'Get-PtPublishedNames', 'Get-PtPublishSyncState', 'Invoke-PtPublishFastForward', 'Get-PtGitAttributesText', 'Update-PtPublishTree', 'Get-PtLegacyRootFiles')
$publishVariableNames = @('$PtPublishKeep', '$PtNoJekyll', '$PtGitAttributes', '$PtGitAttributesLines')
$publishTokens = $null
$publishErrors = $null
$publishAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'publish-static.ps1'), [ref]$publishTokens, [ref]$publishErrors)
$publishNodes = @($publishAst.FindAll({
            param($node)
            ($node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $publishFunctionNames -contains $node.Name) -or
            ($node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $publishVariableNames -contains "$($node.Left)")
        }, $false))
Assert-That -Name "publish-static.ps1 defines $($publishFunctionNames -join ', ') and $($publishVariableNames -join ', ')" -Condition (
    $publishNodes.Count -eq ($publishFunctionNames.Count + $publishVariableNames.Count)) -Detail "$($publishNodes.Count) found"
foreach ($node in $publishNodes) { . ([scriptblock]::Create($node.Extent.Text)) }
# install.ps1's rewrite of a saved Pages address after the site moved to /portly/: only the exact old root.
$installTokens = $null
$installErrors = $null
$installAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'install.ps1'), [ref]$installTokens, [ref]$installErrors)
$installMoved = @($installAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-InstMovedPagesUrl' }, $false))
Assert-That -Name 'install.ps1 defines Get-InstMovedPagesUrl' -Condition ($installMoved.Count -eq 1) -Detail "$($installMoved.Count) found"
$setupAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'setup.ps1'), [ref]$installTokens, [ref]$installErrors)
$setupMoved = @($setupAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-SetupMovedPagesUrl' }, $false))
Assert-That -Name 'setup.ps1 defines Get-SetupMovedPagesUrl, which changes only the exact old root' -Condition (
    $setupMoved.Count -eq 1 -and (& { . ([scriptblock]::Create($setupMoved[0].Extent.Text)); (Get-SetupMovedPagesUrl -Current 'https://davideaurum.github.io') -eq 'https://davideaurum.github.io/portly/' -and
        $null -eq (Get-SetupMovedPagesUrl -Current 'https://davideaurum.github.io/portly/') -and $null -eq (Get-SetupMovedPagesUrl -Current 'https://me.github.io/') -and $null -eq (Get-SetupMovedPagesUrl -Current $null) })) -Detail "$($setupMoved.Count) found"
if ($installMoved.Count -eq 1) {
    . ([scriptblock]::Create($installMoved[0].Extent.Text))
    $movedOk = (Get-InstMovedPagesUrl -Current 'https://davideaurum.github.io/') -eq 'https://davideaurum.github.io/portly/' -and
        (Get-InstMovedPagesUrl -Current ' HTTPS://DavidEAurum.github.io ') -eq 'https://davideaurum.github.io/portly/'
    $movedKept = $null -eq (Get-InstMovedPagesUrl -Current 'https://davideaurum.github.io/portly/') -and
        $null -eq (Get-InstMovedPagesUrl -Current 'https://davideaurum.github.io/portly-site/') -and
        $null -eq (Get-InstMovedPagesUrl -Current 'https://me.github.io/') -and
        $null -eq (Get-InstMovedPagesUrl -Current '') -and $null -eq (Get-InstMovedPagesUrl -Current $null)
    Assert-That -Name 'install.ps1 changes a saved Pages address only when it is exactly the old root (any case, trailing slash optional)' -Condition ($movedOk -and $movedKept) -Detail "changed=$movedOk kept=$movedKept"
}
# install.ps1 step 2: step 1's extension folder (<root>\extension) is refilled from the app, not loaded twice.
$syncNames = @('Get-InstProperty', 'Get-InstAttributes', 'Remove-InstLinks', 'Remove-InstAppFolder', 'Move-InstFolder', 'Sync-InstSharedExtension')
$syncNodes = @($installAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $syncNames -contains $node.Name }, $false))
Assert-That -Name "install.ps1 defines $($syncNames -join ', ')" -Condition ($syncNodes.Count -eq $syncNames.Count) -Detail "$($syncNodes.Count) found"
if ($syncNodes.Count -eq $syncNames.Count) {
    foreach ($node in $syncNodes) { . ([scriptblock]::Create($node.Extent.Text)) }
    $InstMoveAttempts = 3
    $syncRoot = Join-Path $workDir 'sync-root'
    $syncApp = Join-Path $syncRoot 'app'
    $null = New-Item -ItemType Directory -Path (Join-Path $syncApp 'extension') -Force
    [System.IO.File]::WriteAllText((Join-Path $syncApp 'extension\manifest.json'), '{"name":"Portly New Tab","version":"2.0.0"}')
    $syncNone = Sync-InstSharedExtension -Root $syncRoot -AppDir $syncApp
    $syncShared = Join-Path $syncRoot 'extension'
    $null = New-Item -ItemType Directory -Path $syncShared -Force
    [System.IO.File]::WriteAllText((Join-Path $syncShared 'manifest.json'), '{"name":"Something else","version":"1.0.0"}')
    $syncOther = Sync-InstSharedExtension -Root $syncRoot -AppDir $syncApp
    [System.IO.File]::WriteAllText((Join-Path $syncShared 'manifest.json'), '{"name":"Portly New Tab","version":"1.0.0"}')
    [System.IO.File]::WriteAllText((Join-Path $syncShared 'stale.txt'), 'old')
    $syncDone = Sync-InstSharedExtension -Root $syncRoot -AppDir $syncApp
    Assert-That -Name 'install.ps1 step 2 leaves a missing or foreign extension folder alone and refills the one from step 1 (stale files gone, no leftovers)' -Condition (
        $null -eq $syncNone -and $null -eq $syncOther -and $syncDone -eq $syncShared -and
        ([System.IO.File]::ReadAllText((Join-Path $syncShared 'manifest.json'))).Contains('2.0.0') -and
        -not (Test-Path -LiteralPath (Join-Path $syncShared 'stale.txt')) -and
        -not (Test-Path -LiteralPath "$syncShared.new") -and -not (Test-Path -LiteralPath "$syncShared.previous")) -Detail "none=$syncNone other=$syncOther done=$syncDone"
}
$distStatic = Join-Path $repoRoot 'web\dist-static'
if (Test-Path -LiteralPath (Join-Path $distStatic 'index.html') -PathType Leaf) {
    $publishedNames = Get-PtPublishedNames -RepoRoot $repoRoot
    $buildNames = @(Get-ChildItem -LiteralPath $distStatic -Force | ForEach-Object { $_.Name })
    $unknownNames = @($buildNames | Where-Object { $publishedNames -cnotcontains $_ })
    Assert-That -Name 'every top-level file of web\dist-static is one publish-static.ps1 knows from a Portly publish' -Condition (
        $unknownNames.Count -eq 0) -Detail "not on Get-PtPublishedNames: $($unknownNames -join ', ')"
    $missingNames = @(@('index.html', 'assets', 'install.ps1', 'setup.ps1', 'get-extension.ps1', 'portly-extension.zip', 'portly-extension.json') | Where-Object { $buildNames -cnotcontains $_ })
    Assert-That -Name 'web\dist-static holds the names Get-PtPublishedNames lists for the build (index.html, assets, install.ps1, setup.ps1, get-extension.ps1, the extension download)' -Condition (
        $missingNames.Count -eq 0) -Detail "missing: $($missingNames -join ', ')"
} else {
    Write-Host '  skip  web\dist-static is not built (npm run build:static; CI builds it before this check)' -ForegroundColor DarkYellow
}

# The publish helpers against throwaway repositories under $workDir: an "origin" and clones of it
# (local folders, so a fetch is offline; nothing is ever pushed).
$unitGit = Get-Command -Name 'git.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
if ($null -eq $unitGit) {
    Write-Host '  skip  git.exe is not on PATH; the publish helpers are not checked' -ForegroundColor DarkYellow
} else {
    $unitGitIn = {
        param([string]$Repo, [string[]]$Arguments)
        $previous = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try { return (@(& $unitGit.Source -C $Repo @Arguments 2>&1 | ForEach-Object { "$_" }) -join "`n") } finally { $ErrorActionPreference = $previous }
    }
    $unitCommit = {
        param([string]$Repo, [hashtable]$Files, [string]$Message)
        foreach ($path in $Files.Keys) {
            $full = Join-Path $Repo $path
            $null = New-Item -ItemType Directory -Path (Split-Path -Parent $full) -Force
            [System.IO.File]::WriteAllText($full, $Files[$path])
        }
        $null = & $unitGitIn $Repo @('add', '-A')
        $null = & $unitGitIn $Repo @('commit', '-q', '-m', $Message)
    }
    $unitRepo = {
        param([string]$Name, [hashtable]$Files)
        $repo = Join-Path $workDir $Name
        $null = New-Item -ItemType Directory -Path $repo -Force
        $null = & $unitGitIn $repo @('init', '-q', '-b', 'main')
        $null = & $unitGitIn $repo @('config', 'user.email', 'check@example.invalid')
        $null = & $unitGitIn $repo @('config', 'user.name', 'check-scripts')
        & $unitCommit $repo $Files 'existing content'
        return $repo
    }
    $unitClone = {
        param([string]$Origin, [string]$Name)
        $clone = Join-Path $workDir $Name
        $null = & $unitGitIn $workDir @('clone', '-q', $Origin, $clone)
        $null = & $unitGitIn $clone @('config', 'user.email', 'check@example.invalid')
        $null = & $unitGitIn $clone @('config', 'user.name', 'check-scripts')
        return $clone
    }
    $unitMarker = '<!doctype html><html><head><meta name="portly-build" content="static"></head></html>'

    # The .gitattributes text: Portly's lines once, after whatever else the clone's file holds.
    $ownAttributes = Get-PtGitAttributesText -Existing $null
    $mixedAttributes = Get-PtGitAttributesText -Existing "*.md text`r`n# Portly (an earlier publish): x`r`n*.ps1 -text`r`n`r`n"
    Assert-That -Name 'Get-PtGitAttributesText: Portly''s lines alone, or after the clone''s own lines (Portly''s earlier ones dropped); the same text when run on its output' -Condition (
        $ownAttributes -ceq (($PtGitAttributesLines -join "`n") + "`n") -and
        $mixedAttributes -ceq ("*.md text`n`n" + $ownAttributes) -and
        (Get-PtGitAttributesText -Existing $mixedAttributes) -ceq $mixedAttributes -and
        $PtGitAttributesLines -ccontains '*.ps1 -text') -Detail "$ownAttributes|$mixedAttributes"

    # A clone with core.autocrlf=true (the Git for Windows default): without the attributes git
    # stores install.ps1 with LF endings (the finding of roadmap item 1.3); with them, byte for
    # byte, CRLF endings included.
    $attrDist = Join-Path $workDir 'publish-attributes-dist'
    $null = New-Item -ItemType Directory -Path (Join-Path $attrDist 'assets') -Force
    [System.IO.File]::WriteAllText((Join-Path $attrDist 'index.html'), $unitMarker)
    [System.IO.File]::WriteAllText((Join-Path $attrDist 'assets\app.js'), 'app')
    [System.IO.File]::WriteAllText((Join-Path $attrDist 'install.ps1'), "# first`r`n# second`r`n")
    [System.IO.File]::WriteAllText((Join-Path $attrDist 'setup.ps1'), "# setup`r`n")
    $attrControl = & $unitRepo 'publish-attributes-control' @{ 'index.html' = 'old' }
    $null = & $unitGitIn $attrControl @('config', 'core.autocrlf', 'true')
    Copy-Item -LiteralPath (Join-Path $attrDist 'install.ps1') -Destination $attrControl
    $null = & $unitGitIn $attrControl @('add', 'install.ps1')
    $controlEol = & $unitGitIn $attrControl @('ls-files', '--eol', 'install.ps1')
    Assert-That -Name 'without a .gitattributes, a clone with core.autocrlf=true stages install.ps1 with LF endings' -Condition (
        $controlEol -match '^i/lf\s') -Detail $controlEol
    $attrClone = & $unitRepo 'publish-attributes' @{ '.gitattributes' = "*.md text`n"; 'index.html' = 'old' }
    $null = & $unitGitIn $attrClone @('config', 'core.autocrlf', 'true')
    $staged = Update-PtPublishTree -Git $unitGit.Source -TargetRoot $attrClone -DistStatic $attrDist -ToRemove @('.gitattributes', 'index.html')
    $null = & $unitGitIn $attrClone @('commit', '-q', '-m', 'publish')
    $attrEol = & $unitGitIn $attrClone @('ls-files', '--eol', 'install.ps1', 'setup.ps1')
    $attrTracked = & $unitGitIn $attrClone @('ls-files')
    $attrText = [System.IO.File]::ReadAllText((Join-Path $attrClone '.gitattributes'))
    Assert-That -Name 'Update-PtPublishTree writes and stages .gitattributes (the clone''s own line kept) with the build and .nojekyll; install.ps1 and setup.ps1 are committed with CRLF endings' -Condition (
        $staged.Count -eq 6 -and @(@('assets', 'index.html', 'install.ps1', 'setup.ps1', $PtNoJekyll, $PtGitAttributes) | Where-Object { $staged -cnotcontains $_ }).Count -eq 0 -and
        $attrEol -match '(?m)^i/crlf\s+w/crlf\s+attr/-text\s+install\.ps1$' -and $attrEol -match '(?m)^i/crlf\s+w/crlf\s+attr/-text\s+setup\.ps1$' -and
        $attrText -ceq ("*.md text`n`n" + $ownAttributes) -and
        $attrTracked -match '(?m)^\.gitattributes$' -and $attrTracked -match '(?m)^\.nojekyll$' -and $attrTracked -match '(?m)^assets/app\.js$' -and
        (& $unitGitIn $attrClone @('status', '--porcelain', '--untracked-files=all')) -eq '') -Detail "$($staged -join ',')`n$attrEol`n$attrTracked`n$attrText"
    $null = Update-PtPublishTree -Git $unitGit.Source -TargetRoot $attrClone -DistStatic $attrDist -ToRemove @('.gitattributes', '.nojekyll', 'assets/app.js', 'index.html', 'install.ps1', 'setup.ps1')
    $null = & $unitGitIn $attrClone @('diff', '--cached', '--quiet')
    $attrAgain = $LASTEXITCODE
    Assert-That -Name 'Update-PtPublishTree again with the same build stages no change (a publish then says nothing changed)' -Condition ($attrAgain -eq 0) -Detail "git diff --cached --quiet: $attrAgain"

    # A clone behind its origin (a publish from elsewhere): fetched, counted and fast-forwarded;
    # with a commit of its own as well it has diverged (the script then refuses).
    $syncOrigin = & $unitRepo 'publish-sync-origin' @{ 'index.html' = $unitMarker; '.nojekyll' = '' }
    $syncClone = & $unitClone $syncOrigin 'publish-sync-clone'
    $syncLevel = Get-PtPublishSyncState -Git $unitGit.Source -Directory $syncClone -Upstream 'origin/main'
    & $unitCommit $syncOrigin @{ 'assets/new.js' = 'new' } 'published elsewhere'
    $syncBehind = Get-PtPublishSyncState -Git $unitGit.Source -Directory $syncClone -Upstream 'origin/main'
    $forwarded = Invoke-PtPublishFastForward -Git $unitGit.Source -Directory $syncClone -Upstream 'origin/main'
    $syncAfter = Get-PtPublishSyncState -Git $unitGit.Source -Directory $syncClone -Upstream 'origin/main'
    Assert-That -Name 'Get-PtPublishSyncState fetches and counts (level, then 1 behind); Invoke-PtPublishFastForward brings the clone level with its origin' -Condition (
        $syncLevel.Upstream -ceq 'origin/main' -and $syncLevel.Ahead -eq 0 -and $syncLevel.Behind -eq 0 -and
        $syncBehind.Ahead -eq 0 -and $syncBehind.Behind -eq 1 -and
        $forwarded -ceq (& $unitGitIn $syncOrigin @('rev-parse', '--short', 'HEAD')) -and
        $syncAfter.Ahead -eq 0 -and $syncAfter.Behind -eq 0 -and (Test-Path -LiteralPath (Join-Path $syncClone 'assets\new.js') -PathType Leaf)) -Detail "level $($syncLevel.Ahead)/$($syncLevel.Behind), behind $($syncBehind.Ahead)/$($syncBehind.Behind), forwarded to $forwarded, after $($syncAfter.Ahead)/$($syncAfter.Behind)"
    & $unitCommit $syncClone @{ 'README.md' = 'mine' } 'local'
    $syncAhead = Get-PtPublishSyncState -Git $unitGit.Source -Directory $syncClone -Upstream 'origin/main'
    & $unitCommit $syncOrigin @{ 'assets/more.js' = 'more' } 'published elsewhere again'
    $syncDiverged = Get-PtPublishSyncState -Git $unitGit.Source -Directory $syncClone -Upstream 'origin/main'
    $syncNone = Get-PtPublishSyncState -Git $unitGit.Source -Directory $syncOrigin -Upstream $null
    Assert-That -Name 'Get-PtPublishSyncState: 1 ahead after a local commit; 1 ahead and 1 behind once the origin moved too (diverged); nothing without an upstream' -Condition (
        $syncAhead.Ahead -eq 1 -and $syncAhead.Behind -eq 0 -and $syncDiverged.Ahead -eq 1 -and $syncDiverged.Behind -eq 1 -and
        $null -eq $syncNone.Upstream -and $syncNone.Ahead -eq 0 -and $syncNone.Behind -eq 0) -Detail "ahead $($syncAhead.Ahead)/$($syncAhead.Behind), diverged $($syncDiverged.Ahead)/$($syncDiverged.Behind)"
    Assert-Throws -Name 'Invoke-PtPublishFastForward refuses a diverged clone (git: not possible to fast-forward)' -Action {
        Invoke-PtPublishFastForward -Git $unitGit.Source -Directory $syncClone -Upstream 'origin/main' } -Pattern 'fast-forward'
    # An origin that cannot be reached (offline, or gone): a real run stops at the fetch; the dry
    # run (-AllowFetchFailure) reports it in FetchError and counts nothing.
    $offlineClone = & $unitClone $syncOrigin 'publish-sync-offline'
    $null = & $unitGitIn $offlineClone @('remote', 'set-url', 'origin', (Join-Path $workDir 'publish-sync-missing'))
    Assert-Throws -Name 'Get-PtPublishSyncState throws when the fetch fails (a real run stops there, naming the upstream)' -Action {
        Get-PtPublishSyncState -Git $unitGit.Source -Directory $offlineClone -Upstream 'origin/main' } -Pattern 'git fetch failed .* origin/main'
    $syncOffline = Get-PtPublishSyncState -Git $unitGit.Source -Directory $offlineClone -Upstream 'origin/main' -AllowFetchFailure
    Assert-That -Name 'Get-PtPublishSyncState -AllowFetchFailure (the dry run) puts the failed fetch into FetchError and counts nothing; a fetch that works leaves it empty' -Condition (
        $syncOffline.Upstream -ceq 'origin/main' -and "$($syncOffline.FetchError)".StartsWith('git fetch failed (exit code ') -and
        $syncOffline.Ahead -eq 0 -and $syncOffline.Behind -eq 0 -and $null -eq $syncLevel.FetchError) -Detail "FetchError: $($syncOffline.FetchError)"
}

# ---------------------------------------------------------------------------------------------
Write-Host ''
Write-Host 'publish-release.ps1 notes from CHANGELOG.md' -ForegroundColor White
$releaseFunctionNames = @('Get-PublishChangelog', 'Get-PublishChangelogNotes')
$releaseTokens = $null
$releaseErrors = $null
$releaseAst = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $PSScriptRoot 'publish-release.ps1'), [ref]$releaseTokens, [ref]$releaseErrors)
$releaseNodes = @($releaseAst.FindAll({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $releaseFunctionNames -contains $node.Name
        }, $true))
Assert-That -Name "publish-release.ps1 defines $($releaseFunctionNames -join ', ')" -Condition ($releaseNodes.Count -eq $releaseFunctionNames.Count) -Detail "$($releaseNodes.Count) found"
foreach ($node in $releaseNodes) { . ([scriptblock]::Create($node.Extent.Text)) }
$notesCommit = 'abcdef0123456789abcdef0123456789abcdef01'
$notesFixture = (@(
        '# Changelog', '', 'Intro.', '',
        '## 0.3.0 (2026-11-02)', '', 'Later.', '',
        '## 0.2.0-alpha.1 (not released yet)', '', 'First alpha.', '',
        '### Known limits', '- See [SETUP](docs/SETUP.md#updating), [here](./README.md), [the site](https://example.com/a), [top](#changelog) and [mail](mailto:someone@example.invalid).', '',
        '## 0.1.0', '', 'Old.', '',
        '## 0.2.0', ''
    ) -join "`r`n")
$notesAlpha = Get-PublishChangelogNotes -Changelog $notesFixture -Version '0.2.0-alpha.1' -ReleaseRepo 'owner/repo' -Commit $notesCommit
$notesBase = "https://github.com/owner/repo/blob/$notesCommit/"
Assert-That -Name 'Get-PublishChangelogNotes takes the lines under "## <version>" up to the next "## " heading, keeping "###" headings' -Condition (
    $notesAlpha.Heading -ceq '## 0.2.0-alpha.1 (not released yet)' -and $notesAlpha.Text.StartsWith('First alpha.') -and
    $notesAlpha.Text.Contains("`n### Known limits`n") -and -not $notesAlpha.Text.Contains('Old.') -and -not $notesAlpha.Text.Contains('Later.') -and
    -not $notesAlpha.Text.Contains("`r")) -Detail $notesAlpha.Text
Assert-That -Name 'Get-PublishChangelogNotes points relative links at the commit on github.com and keeps absolute links and anchors' -Condition (
    $notesAlpha.Text.Contains("[SETUP]($($notesBase)docs/SETUP.md#updating)") -and
    $notesAlpha.Text.Contains("[here]($($notesBase)README.md)") -and $notesAlpha.Text.Contains('[the site](https://example.com/a)') -and
    $notesAlpha.Text.Contains('[top](#changelog)') -and $notesAlpha.Text.Contains('[mail](mailto:someone@example.invalid)')) -Detail $notesAlpha.Text
Assert-That -Name 'Get-PublishChangelogNotes stops at the next "## " heading of a later section' -Condition (
    (Get-PublishChangelogNotes -Changelog $notesFixture -Version '0.1.0' -ReleaseRepo 'owner/repo' -Commit $notesCommit).Text -ceq 'Old.')
Assert-Throws -Name 'Get-PublishChangelogNotes refuses a version without a section' -Action {
    Get-PublishChangelogNotes -Changelog $notesFixture -Version '0.4.0' -ReleaseRepo 'owner/repo' -Commit $notesCommit } -Pattern 'no section for 0\.4\.0'
Assert-Throws -Name 'Get-PublishChangelogNotes refuses an empty section ("## 0.2.0", not the "## 0.2.0-alpha.1" above it)' -Action {
    Get-PublishChangelogNotes -Changelog $notesFixture -Version '0.2.0' -ReleaseRepo 'owner/repo' -Commit $notesCommit } -Pattern 'is empty'
if ($null -eq $unitGit) {
    Write-Host '  skip  git.exe is not on PATH; the committed CHANGELOG.md is not checked' -ForegroundColor DarkYellow
} else {
    Assert-Throws -Name 'Get-PublishChangelog refuses a commit this checkout does not have' -Action {
        Get-PublishChangelog -RepoRoot $repoRoot -Commit ('0' * 40) } -Pattern 'Cannot read CHANGELOG\.md at commit 000000000000'
    $headCommit = (@(& $unitGit.Source -C $repoRoot rev-parse HEAD) -join '').Trim()
    $packageVersion = "$(([System.IO.File]::ReadAllText((Join-Path $repoRoot 'package.json')) | ConvertFrom-Json).version)"
    $headNotes = $null
    $headError = ''
    try {
        $headNotes = Get-PublishChangelogNotes -Changelog (Get-PublishChangelog -RepoRoot $repoRoot -Commit $headCommit) -Version $packageVersion -ReleaseRepo 'davideAurum/Portly' -Commit $headCommit
    } catch {
        $headError = $_.Exception.Message
    }
    Assert-That -Name "the committed CHANGELOG.md has release notes for $packageVersion (package.json), read as UTF-8, with no relative links left" -Condition (
        $null -ne $headNotes -and $headNotes.Text.Length -gt 0 -and -not $headNotes.Text.Contains([char]0xFFFD) -and
        $headNotes.Text -notmatch '\]\((?![A-Za-z][A-Za-z0-9+.-]*:|#)') -Detail $(if ($headError) { $headError } else { "$($headNotes.Text)" })
}

# ---------------------------------------------------------------------------------------------
Write-Host ''
Write-Host 'Native host launcher tests (node scripts\check-native-host.mjs)' -ForegroundColor White
$previousPreference = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
    $nodeTestOutput = & $checkNode (Join-Path $PSScriptRoot 'check-native-host.mjs') 2>&1 | ForEach-Object { "$_" }
    $nodeTestExit = $LASTEXITCODE
} finally {
    $ErrorActionPreference = $previousPreference
}
$summary = @($nodeTestOutput | Where-Object { $_ -match '^\S*\s*(tests|pass|fail) \d+' }) -join ', '
Assert-That -Name "node --test scripts\tests\*.test.mjs passes ($summary)" -Condition ($nodeTestExit -eq 0) -Detail (($nodeTestOutput | Select-Object -Last 40) -join "`n")

# ---------------------------------------------------------------------------------------------
# The loopback fixture (node scripts\tests\health-fixture.mjs) serves the health checks below
# and occupies ports for the child runs; it exits when its stdin closes.
$startInfo = New-Object System.Diagnostics.ProcessStartInfo
$startInfo.FileName = $checkNode
$startInfo.Arguments = '"' + (Join-Path $PSScriptRoot 'tests\health-fixture.mjs') + '"'
$startInfo.UseShellExecute = $false
$startInfo.RedirectStandardOutput = $true
$startInfo.RedirectStandardInput = $true
$startInfo.CreateNoWindow = $true
$fixture = [System.Diagnostics.Process]::Start($startInfo)
try {
    $ports = $fixture.StandardOutput.ReadLine() | ConvertFrom-Json

    Write-Host ''
    Write-Host 'Health checks' -ForegroundColor White
    $okHealth = Test-PtHealth -Port $ports.ok
    Assert-That -Name 'Test-PtHealth reads a Portly health answer' -Condition (
        $okHealth.Ok -and $okHealth.App -eq 'portly' -and $okHealth.Version -eq '9.9.9-fixture' -and $okHealth.Vault -eq 'locked') -Detail "$($okHealth.Error)"
    Assert-That -Name 'Format-PtHealth (ok)' -Condition (
        (Format-PtHealth $okHealth) -eq "running at http://localhost:$($ports.ok) (version 9.9.9-fixture, vault locked)")
    $notJson = Test-PtHealth -Port $ports.notJson
    Assert-That -Name 'Test-PtHealth rejects a non-Portly answer' -Condition (
        -not $notJson.Ok -and $notJson.Error -match 'not a Portly health check') -Detail "$($notJson.Error)"
    $error503 = Test-PtHealth -Port $ports.error
    Assert-That -Name 'Test-PtHealth reports HTTP errors' -Condition (
        -not $error503.Ok -and $error503.Error -match '^HTTP 503') -Detail "$($error503.Error)"
    $hang = Test-PtHealth -Port $ports.hang -TimeoutSeconds 1
    Assert-That -Name 'Test-PtHealth times out' -Condition (
        -not $hang.Ok -and $hang.Error -eq 'no answer within 1 s') -Detail "$($hang.Error)"
    $freePort = Get-FreePort
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $closed = Test-PtHealth -Port $freePort
    Assert-That -Name 'Test-PtHealth reports a closed port at once' -Condition (
        -not $closed.Ok -and $closed.Error -eq "nothing is listening on port $freePort" -and $watch.ElapsedMilliseconds -lt 1500) -Detail "$($closed.Error) ($($watch.ElapsedMilliseconds) ms)"
    # portly devices against the fixture's device routes (X-Portly, JSON Content-Type, the codes).
    Assert-That -Name 'ConvertTo-PtDeviceCode reads a typed code as letters and digits' -Condition (
        (ConvertTo-PtDeviceCode -Text ' k7q-4mp ') -eq 'K7Q4MP' -and (ConvertTo-PtDeviceCode -Text '') -eq '')
    $devicesList = @(Invoke-PtDevices -Options @('--port', "$($ports.devices)") *>&1 | ForEach-Object { "$_" })
    Assert-That -Name 'portly devices lists the waiting request with its code and the connected device' -Condition (
        ($devicesList -join "`n") -match 'K7Q-4MP' -and ($devicesList -join "`n") -match 'Fixture desktop' -and ($devicesList -join "`n") -match 'Fixture laptop') -Detail ($devicesList -join "`n")
    $devicesApprove = @(Invoke-PtDevices -Options @('approve', 'k7q4mp', '--port', "$($ports.devices)") *>&1 | ForEach-Object { "$_" })
    Assert-That -Name 'portly devices approve takes the code in any case, with or without the dash' -Condition (
        ($devicesApprove -join "`n") -match 'Approved Fixture desktop') -Detail ($devicesApprove -join "`n")
    Assert-That -Name 'portly devices deny works the same way' -Condition (
        (@(Invoke-PtDevices -Options @('deny', 'K7Q-4MP', '--port', "$($ports.devices)") *>&1 | ForEach-Object { "$_" }) -join "`n") -match 'Denied Fixture desktop')
    $devicesWrong = @(Invoke-PtDevices -Options @('approve', 'ZZZ-999', '--port', "$($ports.devices)") *>&1 | ForEach-Object { "$_" })
    Assert-That -Name 'portly devices approve with an unknown code fails and names the waiting ones' -Condition (
        ($devicesWrong -join "`n") -match "No waiting request has the code 'ZZZ999'" -and ($devicesWrong -join "`n") -match 'K7Q-4MP') -Detail ($devicesWrong -join "`n")
    $devicesNoCode = @(Invoke-PtDevices -Options @('approve') *>&1 | ForEach-Object { "$_" })
    Assert-That -Name 'portly devices approve without a code is refused' -Condition (($devicesNoCode -join "`n") -match 'Give the code')
    $devicesBadOption = @(Invoke-PtDevices -Options @('--nope') *>&1 | ForEach-Object { "$_" })
    Assert-That -Name 'portly devices refuses an unknown option' -Condition (($devicesBadOption -join "`n") -match "Unknown option '--nope'")
    $devicesDown = @(Invoke-PtDevices -Options @('--port', "$freePort") *>&1 | ForEach-Object { "$_" })
    Assert-That -Name 'portly devices says so when Portly does not answer' -Condition (($devicesDown -join "`n") -match 'does not answer on port')
    Assert-That -Name 'Format-PtPortOwners names the listening process' -Condition (
        (Format-PtPortOwners $notJson.Listeners) -eq "node (PID $($fixture.Id))") -Detail (Format-PtPortOwners $notJson.Listeners)
    # What Windows build 26300 answered for a running server: wrong states on the listeners.
    function global:Get-NetTCPConnection {
        [CmdletBinding()]
        param([int]$LocalPort)
        [pscustomobject]@{ LocalAddress = '127.0.0.1'; RemoteAddress = '0.0.0.0'; State = 'Closed'; OwningProcess = 11 }
        [pscustomobject]@{ LocalAddress = '::1'; RemoteAddress = '::'; State = ''; OwningProcess = 11 }
        [pscustomobject]@{ LocalAddress = '127.0.0.1'; RemoteAddress = '127.0.0.1'; State = 'Listen'; OwningProcess = 22 }
    }
    try {
        $wrongStates = Get-PtPortListeners -Port 5757
    } finally {
        Remove-Item -LiteralPath 'Function:\Get-NetTCPConnection'
    }
    Assert-That -Name 'Get-PtPortListeners finds the sockets with no remote end, whatever state Windows reports' -Condition (
        $wrongStates.Count -eq 2 -and @($wrongStates | Where-Object { $_.ProcessId -ne 11 }).Count -eq 0) -Detail "$($wrongStates.Count) listener(s)"

    # -----------------------------------------------------------------------------------------
    # portly on another PC (lib\Remote.ps1), against the fixture's stand-in for the main PC.
    Write-Host ''
    Write-Host 'portly on another PC' -ForegroundColor White
    . (Join-Path $PSScriptRoot 'lib\Remote.ps1')
    $remoteAddress = "http://localhost:$($ports.remote)"
    $fakeValue = 'not-a-real-cookie'

    $goodAddresses = @(
        @('https://pc.example.ts.net/', 'https://pc.example.ts.net'),
        @(' HTTPS://PC.example.ts.net:8443 ', 'https://pc.example.ts.net:8443'),
        @('https://pc.example.ts.net:443', 'https://pc.example.ts.net'),
        @('http://localhost:5758', 'http://localhost:5758'))
    $addressProblems = @($goodAddresses | Where-Object { (ConvertTo-PtRemoteAddress $_[0]) -cne $_[1] } | ForEach-Object { "$($_[0]) -> $(ConvertTo-PtRemoteAddress $_[0])" })
    Assert-That -Name 'ConvertTo-PtRemoteAddress takes https://<host>[:port], with or without a slash, and http://localhost' -Condition ($addressProblems.Count -eq 0) -Detail ($addressProblems -join '; ')
    $badAddresses = @('pc.example.ts.net', 'http://pc.example.ts.net', 'https://u:p@pc.example.ts.net', 'https://pc.example.ts.net/x', 'https://pc.example.ts.net?q=1', 'https://pc.example.ts.net#x', 'ftp://pc.example.ts.net', '')
    $addressProblems = @($badAddresses | Where-Object { $null -ne (ConvertTo-PtRemoteAddress $_) })
    Assert-That -Name 'ConvertTo-PtRemoteAddress refuses a missing https, a path, a query and credentials' -Condition ($addressProblems.Count -eq 0) -Detail ($addressProblems -join '; ')

    $connectionFile = Join-Path $workDir 'remote\connection.json'
    Assert-That -Name 'Read-PtConnection without a file is nothing' -Condition ($null -eq (Read-PtConnection -Path $connectionFile))
    Save-PtConnection -Path $connectionFile -Address $remoteAddress -Label 'Fixture command line' -Secret $fakeValue
    Save-PtConnection -Path $connectionFile -Address $remoteAddress -Label 'Fixture command line' -Secret $fakeValue
    $saved = Read-PtConnection -Path $connectionFile
    Assert-That -Name 'Save-PtConnection then Read-PtConnection gives the address, label and device value back' -Condition (
        $saved.Address -ceq $remoteAddress -and $saved.Label -ceq 'Fixture command line' -and $saved.Secret -ceq $fakeValue -and -not $saved.Problem) -Detail "$($saved.Problem)"
    Assert-That -Name 'the connection file holds the device value encrypted' -Condition (
        -not [System.IO.File]::ReadAllText($connectionFile).Contains($fakeValue))
    $brokenFile = Join-Path $workDir 'remote\broken.json'
    $brokenProblems = New-Object System.Collections.Generic.List[string]
    foreach ($content in @('{', "{`"address`":`"$remoteAddress`",`"label`":`"x`",`"secret`":`"00ff`"}", '{}')) {
        [System.IO.File]::WriteAllText($brokenFile, $content)
        $broken = Read-PtConnection -Path $brokenFile
        if ($null -eq $broken -or -not $broken.Problem -or $null -ne $broken.Secret -or -not (Test-Path -LiteralPath $brokenFile)) { $brokenProblems.Add($content) }
    }
    Assert-That -Name 'Read-PtConnection reports a file it cannot read (or another user wrote) and leaves it' -Condition ($brokenProblems.Count -eq 0) -Detail ($brokenProblems -join '; ')
    Remove-PtConnection -Path $brokenFile
    Assert-That -Name 'Remove-PtConnection removes the file' -Condition (-not (Test-Path -LiteralPath $brokenFile))

    $health = Invoke-PtRemoteApi -Address $remoteAddress -Method GET -Path '/api/health'
    Assert-That -Name 'Invoke-PtRemoteApi reads an answer' -Condition ($health.Status -eq 200 -and $health.Json.app -eq 'portly') -Detail "$($health.Status)"
    $nobody = Invoke-PtRemoteApi -Address "http://localhost:$freePort" -Method GET -Path '/api/health' -TimeoutSeconds 5
    $gateway = Invoke-PtRemoteApi -Address "http://localhost:$($ports.badGateway)" -Method GET -Path '/api/health'
    Assert-That -Name 'Invoke-PtRemoteApi gives status 0 when nothing answers and keeps an error status' -Condition (
        $nobody.Status -eq 0 -and $gateway.Status -eq 502) -Detail "$($nobody.Status) / $($gateway.Status)"
    Assert-That -Name 'Get-PtCookieValue reads one Set-Cookie header' -Condition (
        (Get-PtCookieValue -SetCookies @('a=1; Path=/', '__Host-portly_device=abc; Secure') -Name '__Host-portly_device') -ceq 'abc' -and
        $null -eq (Get-PtCookieValue -SetCookies @('__Host-portly_enroll=; Max-Age=0') -Name '__Host-portly_enroll'))

    # Both editions, whichever runs this script: DPAPI and System.Net.Http load differently in each.
    $remoteProbe = Join-Path $workDir 'remote-probe.ps1'
    [System.IO.File]::WriteAllLines($remoteProbe, [string[]]@(
            'param([string]$Scripts, [string]$Path, [string]$Address)',
            '$ErrorActionPreference = ''Stop''',
            '. (Join-Path $Scripts ''lib\Common.ps1'')',
            '. (Join-Path $Scripts ''lib\Remote.ps1'')',
            'Save-PtConnection -Path $Path -Address $Address -Label ''probe'' -Secret ''not-a-real-cookie''',
            '$saved = Read-PtConnection -Path $Path',
            '$answer = Invoke-PtRemoteApi -Address $saved.Address -Method GET -Path ''/api/device'' -Cookie "__Host-portly_device=$($saved.Secret)"',
            '"$($answer.Status) $($answer.Json.device.id)"'))
    foreach ($engine in @((Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'),
            "$((Get-Command -Name 'pwsh.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source)")) {
        if (-not $engine -or -not (Test-Path -LiteralPath $engine)) { continue }
        $previousPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $probed = "$(& $engine -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $remoteProbe -Scripts $PSScriptRoot -Path (Join-Path $workDir 'remote\probe.json') -Address $remoteAddress 2>&1)"
        $ErrorActionPreference = $previousPreference
        Assert-That -Name "a connection saved and used in $([System.IO.Path]::GetFileNameWithoutExtension($engine))" -Condition ($probed -ceq '200 dev-9') -Detail $probed
    }

    # A command's output (all streams) and its exit code, the last thing it returns.
    function Invoke-CheckRemote {
        param([Parameter(Mandatory)][scriptblock]$Command)
        $output = @(& $Command *>&1)
        return [pscustomobject]@{ Code = $output[-1]; Text = (@($output | ForEach-Object { "$_" }) -join "`n") }
    }
    $pairFile = Join-Path $workDir 'remote\pair.json'
    $connected = Invoke-CheckRemote { Invoke-PtConnect -Options @("$remoteAddress/") -Path $pairFile -PollSeconds 0 }
    $pair = Read-PtConnection -Path $pairFile
    Assert-That -Name 'portly connect shows the code, waits for approval and saves the connection' -Condition (
        $connected.Code -eq 0 -and $connected.Text.Contains('ABC-234') -and $connected.Text.Contains('portly devices approve ABC-234') -and
        $null -ne $pair -and $pair.Secret -ceq $fakeValue -and $pair.Address -ceq $remoteAddress -and
        $pair.Label -ceq "$env:COMPUTERNAME command line") -Detail $connected.Text
    Assert-That -Name 'portly connect never prints the device value' -Condition (-not $connected.Text.Contains($fakeValue))
    $again = Invoke-CheckRemote { Invoke-PtConnect -Options @($remoteAddress) -Path $pairFile -PollSeconds 0 }
    Assert-That -Name 'portly connect on a connected PC says to disconnect first' -Condition (
        $again.Code -eq 1 -and $again.Text.Contains('portly disconnect')) -Detail $again.Text
    Remove-PtConnection -Path $pairFile

    foreach ($case in @(
            @{ Name = 'denied'; Options = @($remoteAddress, '--name', 'deny me'); Code = 1; Text = 'denied'; HasTask = $false },
            @{ Name = 'expired'; Options = @($remoteAddress, '--name', 'expire me'); Code = 1; Text = 'expired'; HasTask = $false },
            @{ Name = 'on a PC with the Portly Server task'; Options = @($remoteAddress); Code = 1; Text = 'runs Portly itself'; HasTask = $true },
            @{ Name = 'reaching the main port'; Options = @("http://localhost:$($ports.mainPort)"); Code = 1; Text = 'tailscale serve --bg 5758'; HasTask = $false },
            @{ Name = 'behind a proxy whose Portly is down'; Options = @("http://localhost:$($ports.badGateway)"); Code = 1; Text = 'HTTP 502'; HasTask = $false },
            @{ Name = 'refused by the gate (a proxy pointed at the main port)'; Options = @("http://localhost:$($ports.gateRefused)"); Code = 1; Text = 'tailscale serve --bg 5758'; HasTask = $false },
            @{ Name = 'without an address'; Options = @(); Code = 2; Text = 'portly connect https://'; HasTask = $false },
            @{ Name = 'with two addresses'; Options = @($remoteAddress, $remoteAddress); Code = 2; Text = 'portly connect https://'; HasTask = $false },
            @{ Name = 'with an unknown option'; Options = @($remoteAddress, '--nope'); Code = 2; Text = "Unknown option '--nope'"; HasTask = $false },
            @{ Name = 'with an address without https'; Options = @('pc.example.ts.net'); Code = 2; Text = 'https://'; HasTask = $false })) {
        $result = Invoke-CheckRemote { Invoke-PtConnect -Options $case.Options -Path $pairFile -PollSeconds 0 -HasTask:$case.HasTask }
        Assert-That -Name "portly connect $($case.Name) stops with exit $($case.Code) and saves nothing" -Condition (
            $result.Code -eq $case.Code -and $result.Text.Contains($case.Text) -and -not (Test-Path -LiteralPath $pairFile)) -Detail $result.Text
    }

    $notConnected = Invoke-CheckRemote { Invoke-PtDisconnect -Options @() -Path $pairFile }
    Assert-That -Name 'portly disconnect without a connection says so' -Condition (
        $notConnected.Code -eq 0 -and $notConnected.Text.Contains('not connected')) -Detail $notConnected.Text
    Save-PtConnection -Path $pairFile -Address $remoteAddress -Label 'Fixture command line' -Secret $fakeValue
    $left = Invoke-CheckRemote { Invoke-PtDisconnect -Options @() -Path $pairFile }
    Assert-That -Name 'portly disconnect removes the connection' -Condition (
        $left.Code -eq 0 -and $left.Text.Contains('Disconnected') -and -not $left.Text.Contains('Settings') -and -not (Test-Path -LiteralPath $pairFile)) -Detail $left.Text
    Save-PtConnection -Path $pairFile -Address "http://localhost:$freePort" -Label 'Fixture command line' -Secret $fakeValue
    $unreachable = Invoke-CheckRemote { Invoke-PtDisconnect -Options @() -Path $pairFile }
    Assert-That -Name 'portly disconnect removes the file when the main PC does not answer, and says to remove the device there' -Condition (
        $unreachable.Code -eq 0 -and $unreachable.Text.Contains('Settings > Devices') -and -not (Test-Path -LiteralPath $pairFile)) -Detail $unreachable.Text
    [System.IO.File]::WriteAllText($pairFile, '{')
    $damaged = Invoke-CheckRemote { Invoke-PtDisconnect -Options @() -Path $pairFile }
    Assert-That -Name 'portly disconnect removes a damaged connection file' -Condition (
        $damaged.Code -eq 0 -and $damaged.Text.Contains('Settings > Devices') -and -not (Test-Path -LiteralPath $pairFile)) -Detail $damaged.Text
    $extra = Invoke-CheckRemote { Invoke-PtDisconnect -Options @('now') -Path $pairFile }
    Assert-That -Name 'portly disconnect takes no options' -Condition ($extra.Code -eq 2) -Detail $extra.Text

    Save-PtConnection -Path $pairFile -Address $remoteAddress -Label 'Fixture command line' -Secret $fakeValue
    $pair = Read-PtConnection -Path $pairFile
    $banner = { param($State, $Text) Write-Host "BANNER $State $Text" }
    $status = Invoke-CheckRemote { Invoke-PtRemoteStatus -Connection $pair -Options @() -Banner $banner }
    $thisPc = $status.Text.IndexOf('This PC')
    $hubAt = $status.Text.IndexOf("`nHub`n")
    Assert-That -Name 'portly status on a connected PC puts the state above, then this PC, then the hub' -Condition (
        $status.Code -eq 0 -and $status.Text.StartsWith('BANNER Ok Healthy') -and $thisPc -gt 0 -and $hubAt -gt $thisPc -and
        $status.Text.Substring($thisPc, $hubAt - $thisPc) -match "Name\s*: $env:COMPUTERNAME[\s\S]*Role\s*: Client[\s\S]*Connection\s*: Connected to hub" -and
        $status.Text.Substring($hubAt) -match 'Name\s*: localhost[\s\S]*Address[\s\S]*9\.9\.9-fixture[\s\S]*ready[\s\S]*1\.1\.0[\s\S]*1 waiting' -and
        -not $status.Text.Contains($fakeValue)) -Detail $status.Text
    Assert-That -Name 'the hub is named after the first part of its address' -Condition (
        (Get-PtHubName -Address 'https://pc.example.ts.net') -ceq 'pc' -and (Get-PtHubName -Address 'http://127.0.0.1:5758') -ceq '127.0.0.1')
    $locked = [pscustomobject]@{ Address = "http://localhost:$($ports.lockedVault)"; Label = 'x'; Secret = $fakeValue; Problem = $null }
    $lockedStatus = Invoke-CheckRemote { Invoke-PtRemoteStatus -Connection $locked -Options @() -Banner $banner }
    Assert-That -Name 'portly status shows Errors when the hub''s vault is locked' -Condition (
        $lockedStatus.Code -eq 1 -and $lockedStatus.Text.StartsWith('BANNER Bad Errors') -and $lockedStatus.Text.Contains('vault is locked')) -Detail $lockedStatus.Text
    $statusOption = Invoke-CheckRemote { Invoke-PtRemoteStatus -Connection $pair -Options @('--full') }
    Assert-That -Name 'portly status --full is refused for the main PC' -Condition ($statusOption.Code -eq 2) -Detail $statusOption.Text
    $gone = [pscustomobject]@{ Address = "http://localhost:$freePort"; Label = 'x'; Secret = $fakeValue; Problem = $null }
    $down = Invoke-CheckRemote { Invoke-PtRemoteStatus -Connection $gone -Options @() -Banner $banner }
    Assert-That -Name 'portly status shows Not detected when the hub does not answer' -Condition (
        $down.Code -eq 1 -and $down.Text.StartsWith('BANNER Bad Not detected') -and $down.Text.Contains('Cannot reach hub') -and $down.Text.Contains('not reachable')) -Detail $down.Text
    $stoppedPc = [pscustomobject]@{ Address = "http://localhost:$($ports.badGateway)"; Label = 'x'; Secret = $fakeValue; Problem = $null }
    $stopped = Invoke-CheckRemote { Invoke-PtRemoteStatus -Connection $stoppedPc -Options @() -Banner $banner }
    Assert-That -Name 'portly status behind a proxy whose Portly is down says to start it on the main PC' -Condition (
        $stopped.Code -eq 1 -and $stopped.Text.StartsWith('BANNER Bad Not detected') -and $stopped.Text.Contains('not running') -and $stopped.Text.Contains('portly start')) -Detail $stopped.Text
    # Portly's own 502 (it cannot reach GitHub) carries an error code; a proxy's does not.
    $ownRefusal = [pscustomobject]@{ Status = 502; Json = ('{"error":{"code":"provider_error","message":"x"}}' | ConvertFrom-Json); SetCookies = @() }
    $ownText = @(Write-PtRemoteFailure -Response $ownRefusal -Address 'https://pc.example.ts.net' *>&1 | ForEach-Object { "$_" }) -join "`n"
    Assert-That -Name 'a 502 that Portly itself sent is not reported as Portly not running' -Condition (
        $ownText.Contains('HTTP 502') -and -not $ownText.Contains('not running')) -Detail $ownText
    $forgotten = [pscustomobject]@{ Address = $remoteAddress; Label = 'x'; Secret = 'not-a-real-other'; Problem = $null }
    $dropped = Invoke-CheckRemote { Invoke-PtRemoteStatus -Connection $forgotten -Options @() -Banner $banner }
    Assert-That -Name 'portly status on a removed device says to disconnect and connect again, and keeps the file' -Condition (
        $dropped.Code -eq 1 -and $dropped.Text.StartsWith('BANNER Bad Errors') -and $dropped.Text.Contains('Not recognised by the hub') -and $dropped.Text.Contains('portly disconnect') -and $dropped.Text.Contains('portly connect') -and (Test-Path -LiteralPath $pairFile)) -Detail $dropped.Text
    $damagedPair = [pscustomobject]@{ Address = $null; Label = $null; Secret = $null; Problem = 'The connection file cannot be read.' }
    $unread = Invoke-CheckRemote { Invoke-PtRemoteStatus -Connection $damagedPair -Options @() }
    Assert-That -Name 'portly status with a damaged connection file says to connect again' -Condition (
        $unread.Code -eq 1 -and $unread.Text.Contains('cannot be read') -and $unread.Text.Contains('portly connect')) -Detail $unread.Text

    $listed = Invoke-CheckRemote { Invoke-PtDevices -Options @() -Connection $pair }
    Assert-That -Name 'portly devices on a connected PC lists the main PC''s requests' -Condition ($listed.Code -eq 0 -and $listed.Text.Contains('K7Q-4MP')) -Detail $listed.Text
    $approved = Invoke-CheckRemote { Invoke-PtDevices -Options @('approve', 'k7q4mp') -Connection $pair }
    Assert-That -Name 'portly devices approve works from a connected PC' -Condition ($approved.Code -eq 0 -and $approved.Text.Contains('Approved Fixture desktop')) -Detail $approved.Text
    $ported = Invoke-CheckRemote { Invoke-PtDevices -Options @('--port', '5757') -Connection $pair }
    Assert-That -Name 'portly devices --port is refused on a connected PC' -Condition ($ported.Code -eq 2) -Detail $ported.Text
    $signedIn = [pscustomobject]@{ Address = $remoteAddress; Label = 'x'; Secret = 'not-a-real-sign-in'; Problem = $null }
    $notAllowed = Invoke-CheckRemote { Invoke-PtDevices -Options @('deny', 'K7Q-4MP') -Connection $signedIn }
    Assert-That -Name 'portly devices says who may decide when the main PC refuses' -Condition (
        $notAllowed.Code -eq 1 -and $notAllowed.Text.Contains('approved on')) -Detail $notAllowed.Text
    $removedList = Invoke-CheckRemote { Invoke-PtDevices -Options @() -Connection $forgotten }
    Assert-That -Name 'portly devices on a removed device says to disconnect' -Condition ($removedList.Code -eq 1 -and $removedList.Text.Contains('portly disconnect')) -Detail $removedList.Text

    $planned = Invoke-CheckRemote { Invoke-PtRemoteUpdate -Connection $pair -Options @('--dry-run') -PollSeconds 0 }
    $untouched = Invoke-PtRemoteApi -Address $remoteAddress -Method GET -Path '/api/update' -Cookie "__Host-portly_device=$fakeValue"
    Assert-That -Name 'portly update --dry-run names the new version and starts nothing' -Condition (
        $planned.Code -eq 0 -and $planned.Text.Contains('1.1.0') -and $null -eq $untouched.Json.run) -Detail $planned.Text
    $unasked = Invoke-CheckRemote { Invoke-PtRemoteUpdate -Connection $pair -Options @() -CanPrompt $false -PollSeconds 0 }
    Assert-That -Name 'portly update with nobody to ask stops and names --yes' -Condition ($unasked.Code -eq 1 -and $unasked.Text.Contains('--yes')) -Detail $unasked.Text
    $versioned = Invoke-CheckRemote { Invoke-PtRemoteUpdate -Connection $pair -Options @('--version', '1.0.0') -PollSeconds 0 }
    Assert-That -Name 'portly update --version is refused for the main PC' -Condition ($versioned.Code -eq 2) -Detail $versioned.Text
    $updated = Invoke-CheckRemote { Invoke-PtRemoteUpdate -Connection $pair -Options @('--yes') -PollSeconds 0 -TimeoutSeconds 30 }
    Assert-That -Name 'portly update follows the run across the restart''s dropped connection to done' -Condition (
        $updated.Code -eq 0 -and $updated.Text.Contains('Portly on the main PC is now 1.1.0')) -Detail $updated.Text
    $unlucky = [pscustomobject]@{ Address = $remoteAddress; Label = 'x'; Secret = 'not-a-real-rollback'; Problem = $null }
    $rolled = Invoke-CheckRemote { Invoke-PtRemoteUpdate -Connection $unlucky -Options @('--yes') -PollSeconds 0 -TimeoutSeconds 30 }
    Assert-That -Name 'portly update reports a rolled-back run with its code' -Condition (
        $rolled.Code -eq 1 -and $rolled.Text.Contains('rolled-back') -and $rolled.Text.Contains('did_not_start')) -Detail $rolled.Text
    $results = @{}
    foreach ($kind in 'busy', 'offline', 'flaky', 'revoked') {
        $device = [pscustomobject]@{ Address = $remoteAddress; Label = 'x'; Secret = "not-a-real-$kind"; Problem = $null }
        $results[$kind] = Invoke-CheckRemote { Invoke-PtRemoteUpdate -Connection $device -Options @('--yes') -PollSeconds 0 -TimeoutSeconds 30 -RevokeSeconds 0 }
    }
    Assert-That -Name 'portly update passes on why the main PC would not start it' -Condition (
        $results.busy.Code -eq 1 -and $results.busy.Text.Contains('would not start the Portly Updater task')) -Detail $results.busy.Text
    Assert-That -Name 'portly update says when the main PC cannot reach GitHub' -Condition (
        $results.offline.Code -eq 1 -and $results.offline.Text.Contains('Could not reach GitHub')) -Detail $results.offline.Text
    Assert-That -Name 'portly update carries on past one refusal while the main PC restarts' -Condition (
        $results.flaky.Code -eq 0 -and $results.flaky.Text.Contains('is now 1.1.0')) -Detail $results.flaky.Text
    Assert-That -Name 'portly update stops when the main PC keeps refusing this PC' -Condition (
        $results.revoked.Code -eq 1 -and $results.revoked.Text.Contains('portly disconnect')) -Detail $results.revoked.Text
    Remove-PtConnection -Path $pairFile

    # The task lookup runs on every status: it must not load the slow ScheduledTasks module.
    $lookup = & {
        function Get-PtTask { throw 'slow lookup' }
        try {
            return @((Test-PtServerTaskInstalled -TaskName '\Microsoft\Windows\Defrag\ScheduledDefrag'), (Test-PtServerTaskInstalled -TaskName '\Portly check no such task')) -join ','
        } catch { return $_.Exception.Message }
    }
    Assert-That -Name 'the server task lookup says whether a task exists without the slow module' -Condition ($lookup -ceq 'True,False') -Detail "$lookup"

    # Invoke-PtCli itself. Everything that would act on this PC is replaced, so it only returns 77.
    $wiringData = Join-Path $workDir 'wiring'
    $wired = & {
        function Get-PtRepoRoot { param($ScriptRoot) return $repoRoot }
        function Invoke-PtCliScript { param($Script, $Parameters) return 77 }
        function Invoke-PtCheckoutUpdate { param($Options) return 77 }
        function Invoke-PtReleaseUpdate { param($RepoRoot, $Info, $Options) return 77 }
        function Invoke-PtStart { param($Options) return 77 }
        function Write-PtCliBanner { param($RepoRoot, $Subtitle, $State, $StateText, $Detail) Write-Host "BANNER $Subtitle|$State|$StateText|$Detail" }
        $script:checkHasTask = $false
        function Test-PtServerTaskInstalled { return $script:checkHasTask }
        function Invoke-CheckCli {
            param([string[]]$Line)
            try { return Invoke-CheckRemote { Invoke-PtCli -CliArgs $Line } }
            catch { return [pscustomobject]@{ Code = -1; Text = $_.Exception.Message } }
        }
        $previousAppData = $env:LOCALAPPDATA
        $env:LOCALAPPDATA = $wiringData
        try {
            $seen = @{}
            $seen.bare = Invoke-CheckCli -Line 'update'
            Save-PtConnection -Path (Get-PtConnectionPath) -Address $remoteAddress -Label 'x' -Secret $fakeValue
            $seen.status = Invoke-CheckCli -Line 'status'
            $seen.devices = Invoke-CheckCli -Line 'devices'
            $seen.planned = Invoke-CheckCli -Line 'update', '--dry-run'
            $seen.start = Invoke-CheckCli -Line 'start'
            $script:checkHasTask = $true
            $seen.host = Invoke-CheckCli -Line 'devices', '--port', "$freePort"
            $script:checkHasTask = $false
            function Read-PtConnection { param($Path) return $null }
            $seen.vanished = Invoke-CheckCli -Line 'update'
            Remove-Item -LiteralPath (Get-PtConnectionPath) -Force
            $null = New-Item -ItemType Directory -Path (Get-PtConnectionPath)
            $seen.folder = Invoke-CheckCli -Line 'update'
            function Get-PtConnectionPath { throw 'the updater must not look for a connection' }
            $seen.unattended = Invoke-CheckCli -Line 'update', '--unattended'
            return $seen
        } finally { $env:LOCALAPPDATA = $previousAppData }
    }
    Assert-That -Name 'Invoke-PtCli sends a connected PC''s status, devices and update to the main PC' -Condition (
        $wired.status.Code -eq 0 -and $wired.status.Text.Contains('Connected to hub') -and
        @($wired.status.Text -split "`n" | Where-Object { $_ -like 'BANNER*' }).Count -eq 1 -and $wired.status.Text.Contains('BANNER status|Ok|Healthy|') -and
        $wired.devices.Code -eq 0 -and $wired.devices.Text.Contains('K7Q-4MP') -and
        $wired.planned.Code -eq 0 -and $wired.planned.Text.Contains('Dry run')) -Detail "$($wired.status.Text) $($wired.devices.Text) $($wired.planned.Text)"
    Assert-That -Name 'portly devices and update never print the device value' -Condition (
        -not "$($wired.devices.Text) $($wired.planned.Text) $($results.flaky.Text)".Contains($fakeValue))
    Assert-That -Name 'Invoke-PtCli refuses start on a connected PC and update on a PC with neither' -Condition (
        $wired.start.Code -eq 1 -and $wired.start.Text.Contains('on the main PC') -and
        $wired.bare.Code -eq 1 -and $wired.bare.Text.Contains('portly connect')) -Detail "$($wired.start.Text) $($wired.bare.Text)"
    Assert-That -Name 'Invoke-PtCli keeps a PC with the server task local' -Condition (
        $wired.host.Code -eq 1 -and -not $wired.host.Text.Contains('connected PC')) -Detail $wired.host.Text
    Assert-That -Name 'Invoke-PtCli treats a connection file that vanishes, or a folder, as not connected' -Condition (
        $wired.vanished.Code -eq 1 -and $wired.vanished.Text.Contains('portly connect') -and
        $wired.folder.Code -eq 1 -and $wired.folder.Text.Contains('portly connect')) -Detail "$($wired.vanished.Text) | $($wired.folder.Text)"
    Assert-That -Name 'portly update --unattended never looks for a connection' -Condition ($wired.unattended.Code -eq 77) -Detail $wired.unattended.Text

    # Which PC each command talks to. Connected = a connection file and no Portly Server task.
    $dispatchProblems = New-Object System.Collections.Generic.List[string]
    function Test-CheckTarget {
        param([string[]]$Commands, [bool]$HasFile, [bool]$HasTask, [bool[]]$Checkouts, [string]$Expected, [switch]$Unattended)
        foreach ($command in $Commands) {
            foreach ($checkout in $Checkouts) {
                $got = Resolve-PtCliTarget -Command $command -HasFile $HasFile -HasTask $HasTask -IsCheckout $checkout -Unattended:$Unattended
                if ($got -cne $Expected) { $dispatchProblems.Add("$command file=$HasFile task=$HasTask checkout=$checkout`: $got, not $Expected") }
            }
        }
    }
    $either = @($true, $false)
    Test-CheckTarget -Commands 'status', 'devices', 'update' -HasFile $true -HasTask $false -Checkouts $either -Expected 'remote'
    Test-CheckTarget -Commands 'status', 'devices', 'update' -HasFile $true -HasTask $true -Checkouts $either -Expected 'local'
    Test-CheckTarget -Commands 'start' -HasFile $true -HasTask $false -Checkouts $either -Expected 'refuse-start'
    Test-CheckTarget -Commands 'stop', 'rebuild', 'settings', 'dev', 'release', 'help', 'version' -HasFile $true -HasTask $false -Checkouts $true -Expected 'local'
    Test-CheckTarget -Commands 'update' -HasFile $false -HasTask $false -Checkouts $true -Expected 'refuse-update'
    Test-CheckTarget -Commands 'update' -HasFile $false -HasTask $false -Checkouts $false -Expected 'local'
    Test-CheckTarget -Commands 'update' -HasFile $false -HasTask $true -Checkouts $true -Expected 'local'
    foreach ($hasFile in $either) {
        foreach ($hasTask in $either) { Test-CheckTarget -Commands 'update' -HasFile $hasFile -HasTask $hasTask -Checkouts $either -Expected 'local' -Unattended }
    }
    Assert-That -Name 'Resolve-PtCliTarget sends each command to this PC or the main PC as the design says' -Condition ($dispatchProblems.Count -eq 0) -Detail ($dispatchProblems -join '; ')

    # The installed-like launcher answers "running" for a port where Portly answers.
    $runningDir = Join-Path $workDir 'running\native-host'
    $runningPlan = New-PtNativeHostPlan -RepoRoot $repoRoot -NodeExe $checkNode -ExtensionId $hostId -Destination $runningDir
    Install-PtNativeHost -Plan $runningPlan -RegistryWriter { param($SubKey, $Value) }
    $alreadyUp = Invoke-PtHostLikeChrome -LauncherCmd $runningPlan.LauncherPath -Origin $hostOrigin -RequestJson ('{"action":"start","port":' + $ports.ok + '}')
    Assert-That -Name 'launcher.cmd run like Chrome: start on a port where Portly answers -> running (task not touched)' -Condition (
        @($alreadyUp.Frames).Count -eq 1 -and $alreadyUp.Frames[0].ok -eq $true -and $alreadyUp.Frames[0].state -ceq 'running' -and
        @($alreadyUp.SchtasksCalls).Count -eq 0) -Detail "$($alreadyUp.Error)"

    # -----------------------------------------------------------------------------------------
    if (-not $SkipChildRuns) {
        $engines = @()
        $windowsPowerShell = "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe"
        if (Test-Path -LiteralPath $windowsPowerShell) { $engines += $windowsPowerShell }
        $pwsh = Get-Command -Name 'pwsh.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $pwsh) { $engines += $pwsh.Source }

        # Snapshot of everything a real install/uninstall would change.
        $snapshot = {
            $task = Get-PtTask
            $taskState = if ($null -ne $task) { "$($task.State)/$(Get-PtTaskTriggerMode -Task $task)" } else { 'absent' }
            $keys = foreach ($entry in $PortlyNativeHostRegistry) {
                $value = Get-PtRegistryDefaultValue -SubKey $entry.SubKey
                "$($entry.Browser)=$(if ($null -eq $value) { '<absent>' } else { $value })"
            }
            $folder = Get-PtNativeHostDir
            # (launcher.log* is left out: a real browser may use an installed launcher meanwhile.)
            $files = if (Test-Path -LiteralPath $folder) {
                (@(Get-ChildItem -LiteralPath $folder -Force | Where-Object { $_.Name -notlike 'launcher.log*' } |
                        ForEach-Object { "$($_.Name):$($_.Length):$($_.LastWriteTimeUtc.Ticks)" }) -join ',')
            } else { '<absent>' }
            $copiesFolder = Get-PtRuntimeDir
            $copies = if (Test-Path -LiteralPath $copiesFolder) {
                (@(Get-ChildItem -LiteralPath $copiesFolder -Force | ForEach-Object { "$($_.Name):$($_.Length):$($_.LastWriteTimeUtc.Ticks)" }) -join ',')
            } else { '<absent>' }
            "task=$taskState; $($keys -join '; '); folder=$files; copies=$copies"
        }
        $before = & $snapshot

        # get-extension.ps1: the extension zip the Pages build ships (web\build\extensionPackage.ts,
        # made here with Node.js into $workDir), and the key the script checks against the manifest's.
        $extZipDir = Join-Path $workDir 'extension-package'
        $null = New-Item -ItemType Directory -Path $extZipDir -Force
        $extMaker = Join-Path $workDir 'make-extension-package.mjs'
        $extModule = ([System.Uri](Join-Path $repoRoot 'web\build\extensionPackage.ts')).AbsoluteUri
        [System.IO.File]::WriteAllText($extMaker, (@(
                    "import { writeFileSync } from 'node:fs';",
                    "import { buildExtensionPackage } from '$extModule';",
                    "const { zip, info } = buildExtensionPackage($(ConvertTo-Json -Compress (Join-Path $repoRoot 'extension')));",
                    "writeFileSync($(ConvertTo-Json -Compress (Join-Path $extZipDir 'portly-extension.zip')), zip);",
                    "writeFileSync($(ConvertTo-Json -Compress (Join-Path $extZipDir 'portly-extension.json')), JSON.stringify(info));"
                ) -join "`n"))
        $previousPreference = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        $extMade = @(& $checkNode $extMaker 2>&1 | ForEach-Object { "$_" })
        $extMadeExit = $LASTEXITCODE
        $ErrorActionPreference = $previousPreference
        $extZip = Join-Path $extZipDir 'portly-extension.zip'
        Assert-That -Name 'web\build\extensionPackage.ts makes portly-extension.zip and portly-extension.json' -Condition (
            $extMadeExit -eq 0 -and (Test-Path -LiteralPath $extZip -PathType Leaf)) -Detail ($extMade -join ' ')
        $extManifest = Get-Content -LiteralPath (Join-Path $repoRoot 'extension\manifest.json') -Raw | ConvertFrom-Json
        $extScriptKey = [regex]::Match((Get-Content -LiteralPath (Join-Path $PSScriptRoot 'get-extension.ps1') -Raw), "\`$ExtKey = '([^']+)'").Groups[1].Value
        Assert-That -Name 'get-extension.ps1 checks for the key in extension\manifest.json' -Condition (
            "$($extManifest.key)" -ne '' -and $extScriptKey -ceq "$($extManifest.key)")
        $extVersion = "$($extManifest.version)"

        $fixedId = 'abcdefghijklmnopabcdefghijklmnop'
        foreach ($engine in $engines) {
            $label = [System.IO.Path]::GetFileNameWithoutExtension($engine)
            Write-Host ''
            Write-Host "Child runs with $label" -ForegroundColor White

            $run = {
                # $Script: a name under scripts\, or a full path (a copy of a script elsewhere).
                param([string]$Script, [string[]]$Arguments)
                $previous = $ErrorActionPreference
                $ErrorActionPreference = 'Continue'
                $scriptPath = $Script
                if (-not [System.IO.Path]::IsPathRooted($Script)) { $scriptPath = Join-Path $PSScriptRoot $Script }
                # portly.ps1 reads the connection file from %LOCALAPPDATA%: not this PC's own.
                $previousAppData = $env:LOCALAPPDATA
                if ((Split-Path -Leaf $scriptPath) -eq 'portly.ps1') { $env:LOCALAPPDATA = Join-Path $workDir 'no-connection' }
                try {
                    $output = & $engine -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $scriptPath @Arguments 2>&1 |
                        ForEach-Object { "$_" }
                    return [pscustomobject]@{ ExitCode = $LASTEXITCODE; Text = ($output -join "`n") }
                } finally {
                    $env:LOCALAPPDATA = $previousAppData
                    $ErrorActionPreference = $previous
                }
            }

            $supervisorCopy = Join-Path (Get-PtRuntimeDir) $PortlySupervisorProgram
            $common = @(
                'Scheduled task definition (dry run - not registered)',
                "$env:SystemRoot\System32\conhost.exe",
                ('--headless "{0}" "{1}"' -f $supervisorCopy, (Join-Path $repoRoot 'server\src\supervisor.ts')),
                "If $PortlySupervisorProgram cannot be made or does not run, the task runs $checkNode instead.",
                "$PortlySupervisorProgram and $PortlyServerProgram in $(Get-PtRuntimeDir)",
                "- check that $PortlySupervisorProgram runs and reports Node.js v$checkNodeVersion",
                'LogonType Interactive, RunLevel Limited',
                'IgnoreNew',
                'PT0S',
                'AllowDemandStart True',
                'RestartCount 3, RestartInterval PT1M',
                'supervisor.log',
                'valid (checked with server\src\config.ts)',
                'Dry run complete: nothing was registered, written, built, stopped or started.'
            )
            $hostLines = @(
                'Native messaging host (dry run - nothing written)',
                (Join-Path (Get-PtNativeHostDir) 'launcher.cmd'),
                (Join-Path (Get-PtNativeHostDir) 'launcher.mjs'),
                (Join-Path (Get-PtNativeHostDir) 'com.portly.launcher.json'),
                (Join-Path (Get-PtNativeHostDir) 'config.json'),
                '| @echo off',
                '"%~dp0launcher.mjs" %*',
                '|   "description": "Portly launcher (starts the Portly Server scheduled task)",',
                '|   "type": "stdio",',
                'HKEY_CURRENT_USER\Software\Google\Chrome\NativeMessagingHosts\com.portly.launcher',
                'HKEY_CURRENT_USER\Software\Microsoft\Edge\NativeMessagingHosts\com.portly.launcher',
                ('(default) REG_SZ = ' + (Join-Path (Get-PtNativeHostDir) 'com.portly.launcher.json'))
            )

            # Browser mode (the default), with the ID from extension\manifest.json. The dry run says
            # "register the task" on a PC without it and "replace the existing task" where it is
            # installed: expect the wording that fits this PC.
            if ($null -ne $repoExtensionId) {
                $install = & $run 'install-autostart.ps1' @('-DryRun')
                $installTaskStep = "- register the task '$PortlyTaskName' for $(Get-PtCurrentUserId) (Browser mode)"
                if ($null -ne (Get-PtTask)) { $installTaskStep = "- replace the existing task '$PortlyTaskName' (state: " }
                $expected = $common + $hostLines + @(
                    'none - Browser mode: runs on demand only',
                    "chrome-extension://$repoExtensionId/",
                    'from the "key" in extension\manifest.json',
                    $installTaskStep,
                    'Browser mode'
                )
                $missing = @($expected | Where-Object { -not $install.Text.Contains($_) })
                Assert-That -Name 'install-autostart.ps1 -DryRun (Browser mode, the default) exits 0' -Condition ($install.ExitCode -eq 0) -Detail $install.Text
                Assert-That -Name 'install-autostart.ps1 -DryRun prints the task (no trigger), every host file and both registry values' -Condition ($missing.Count -eq 0) -Detail (
                    'missing: ' + ($missing -join ' | ') + "`n" + $install.Text)
                Assert-That -Name 'install-autostart.ps1 -DryRun (Browser mode) has no logon trigger' -Condition (-not $install.Text.Contains('Logon mode: at log on'))
                Assert-That -Name 'install-autostart.ps1 -DryRun in a Git checkout has no updater task' -Condition (-not $install.Text.Contains($PortlyUpdaterTaskName)) -Detail $install.Text
            } else {
                $noKey = & $run 'install-autostart.ps1' @('-DryRun')
                Assert-That -Name 'install-autostart.ps1 -DryRun refuses the native host while the manifest has no "key"' -Condition (
                    $noKey.ExitCode -eq 1 -and $noKey.Text.Contains('has no "key" entry')) -Detail $noKey.Text
            }

            $logon = & $run 'install-autostart.ps1' @('-DryRun', '-Trigger', 'Logon', '-LogonDelaySeconds', '30', '-ExtensionId', $fixedId)
            $expected = $common + $hostLines + @("Logon mode: at log on of $(Get-PtCurrentUserId), delay PT30S", "chrome-extension://$fixedId/", '(-ExtensionId)', 'after 30 s (-Trigger Logon)')
            $missing = @($expected | Where-Object { -not $logon.Text.Contains($_) })
            Assert-That -Name 'install-autostart.ps1 -DryRun -Trigger Logon -LogonDelaySeconds 30 -ExtensionId exits 0 and prints it all' -Condition (
                $logon.ExitCode -eq 0 -and $missing.Count -eq 0) -Detail ('missing: ' + ($missing -join ' | ') + "`n" + $logon.Text)

            $noHost = & $run 'install-autostart.ps1' @('-DryRun', '-NoNativeHost')
            Assert-That -Name 'install-autostart.ps1 -DryRun -NoNativeHost skips the host and warns that nothing starts Portly' -Condition (
                $noHost.ExitCode -eq 0 -and -not $noHost.Text.Contains('Native messaging host (dry run') -and
                $noHost.Text.Contains('not registered (-NoNativeHost)') -and
                # Windows PowerShell wraps warnings at the console width.
                ($noHost.Text -replace '\s+', ' ').Contains('nothing starts Portly by itself')) -Detail $noHost.Text

            $delayWithoutLogon = & $run 'install-autostart.ps1' @('-DryRun', '-LogonDelaySeconds', '5')
            Assert-That -Name 'install-autostart.ps1 rejects -LogonDelaySeconds without -Trigger Logon' -Condition (
                $delayWithoutLogon.ExitCode -eq 1 -and $delayWithoutLogon.Text.Contains('only applies with -Trigger Logon')) -Detail $delayWithoutLogon.Text
            $badId = & $run 'install-autostart.ps1' @('-DryRun', '-ExtensionId', $fixedId.ToUpperInvariant())
            Assert-That -Name 'install-autostart.ps1 validates -ExtensionId (32 letters a-p)' -Condition ($badId.ExitCode -ne 0) -Detail $badId.Text
            $badTrigger = & $run 'install-autostart.ps1' @('-DryRun', '-Trigger', 'Boot')
            Assert-That -Name 'install-autostart.ps1 validates -Trigger' -Condition ($badTrigger.ExitCode -ne 0) -Detail $badTrigger.Text

            $uninstall = & $run 'uninstall-autostart.ps1' @('-DryRun')
            $hostStep = $uninstall.Text.IndexOf('registry key to delete')
            if ($hostStep -lt 0) { $hostStep = $uninstall.Text.IndexOf('- delete the registry key') }
            $taskStep = $uninstall.Text.IndexOf('task to unregister')
            if ($taskStep -lt 0) { $taskStep = $uninstall.Text.IndexOf('- unregister the task') }
            Assert-That -Name 'uninstall-autostart.ps1 -DryRun exits 0, lists the host keys and folder, changes nothing' -Condition (
                $uninstall.ExitCode -eq 0 -and $uninstall.Text.Contains('Dry run complete: nothing was stopped or removed.') -and
                $uninstall.Text.Contains('Software\Google\Chrome\NativeMessagingHosts\com.portly.launcher') -and
                $uninstall.Text.Contains('Software\Microsoft\Edge\NativeMessagingHosts\com.portly.launcher') -and
                $uninstall.Text.Contains((Get-PtNativeHostDir)) -and $uninstall.Text.Contains((Get-PtRuntimeDir))) -Detail $uninstall.Text
            Assert-That -Name 'uninstall-autostart.ps1 -DryRun names the updater task ("no updater task to unregister" when there is none, or the task to stop and unregister)' -Condition (
                $uninstall.Text.Contains('Updater task') -and ($uninstall.Text.Contains('updater task') -or $uninstall.Text.Contains("the task 'Portly Updater'"))) -Detail $uninstall.Text
            Assert-That -Name 'uninstall-autostart.ps1 removes the native host before it stops and unregisters the task' -Condition (
                $hostStep -ge 0 -and $taskStep -gt $hostStep) -Detail $uninstall.Text

            $status = & $run 'status.ps1' @('-Port', "$(Get-FreePort)")
            Assert-That -Name 'status.ps1 exits 1 when nothing answers and reports both native host registrations' -Condition (
                $status.ExitCode -eq 1 -and $status.Text.Contains('nothing is listening') -and $status.Text.Contains('Supervisor log') -and
                $status.Text.Contains('Host (Chrome)') -and $status.Text.Contains('Host (Edge)') -and $status.Text.Contains('Extension ID')) -Detail $status.Text

            if ($null -eq (Get-PtTask)) {
                # Without the task, status checks the configuration this window would start with.
                $statusBadConfig = Invoke-WithProcessEnv @{ PORTLY_BIND = 'not-an-ip' } { & $run 'status.ps1' @('-Port', "$(Get-FreePort)") }
                Assert-That -Name 'status.ps1 reports an invalid PORTLY_* configuration' -Condition (
                    $statusBadConfig.ExitCode -eq 1 -and $statusBadConfig.Text -match 'INVALID - PORTLY_BIND') -Detail $statusBadConfig.Text
            }

            $statusOk = & $run 'status.ps1' @('-Port', "$($ports.ok)")
            Assert-That -Name 'status.ps1 exits 0 when Portly answers' -Condition (
                $statusOk.ExitCode -eq 0 -and $statusOk.Text.Contains('Portly answers at') -and $statusOk.Text.Contains('credentials are locked')) -Detail $statusOk.Text

            $statusView = & $run 'status.ps1' @('-Port', "$($ports.ok)", '-View', 'Status')
            $healthAt = $statusView.Text.IndexOf('Health')
            Assert-That -Name 'status.ps1 -View Status starts with Health and leaves out the settings' -Condition (
                $statusView.ExitCode -eq 0 -and $healthAt -ge 0 -and $healthAt -lt $statusView.Text.IndexOf('Processes') -and
                -not $statusView.Text.Contains('Data folder') -and -not $statusView.Text.Contains('Portly settings')) -Detail $statusView.Text

            $statusOther = & $run 'status.ps1' @('-Port', "$($ports.notJson)")
            Assert-That -Name 'status.ps1 names another program on the port' -Condition (
                $statusOther.ExitCode -eq 1 -and $statusOther.Text.Contains("node (PID $($fixture.Id))")) -Detail $statusOther.Text

            $badPort = & $run 'status.ps1' @('-Port', '80')
            Assert-That -Name 'status.ps1 validates -Port' -Condition ($badPort.ExitCode -ne 0) -Detail $badPort.Text

            $startConflict = & $run 'start.ps1' @('-Rebuild', '-NoBuild')
            Assert-That -Name 'start.ps1 rejects -Rebuild with -NoBuild' -Condition (
                $startConflict.ExitCode -eq 1 -and $startConflict.Text.Contains('cannot be used together')) -Detail $startConflict.Text

            # These two expect start.ps1 to refuse a port the fixture holds. Were the fixture gone,
            # start.ps1 would start a real Portly on that port (with the real data folder), so
            # they only run while it is alive.
            if ($fixture.HasExited) {
                Assert-That -Name 'start.ps1 port checks: the health fixture is still running' -Condition $false -Detail (
                    "the fixture exited (code $($fixture.ExitCode)); start.ps1 was not run, so no real Portly was started")
            } else {
                $startRunning = & $run 'start.ps1' @('-Port', "$($ports.ok)", '-NoBuild')
                Assert-That -Name 'start.ps1 refuses to start a second Portly' -Condition (
                    $startRunning.ExitCode -eq 3 -and $startRunning.Text.Contains('Portly is already running')) -Detail $startRunning.Text

                $startBusy = & $run 'start.ps1' @('-Port', "$($ports.notJson)", '-NoBuild')
                Assert-That -Name 'start.ps1 refuses a port used by another program' -Condition (
                    $startBusy.ExitCode -eq 3 -and $startBusy.Text.Contains("already in use by node (PID $($fixture.Id))")) -Detail $startBusy.Text
            }

            # setup.ps1 -DryRun from this checkout: -PagesUrl is checked and only printed (the user
            # environment variable is compared before and after).
            $setupDryArgs = @('-DryRun', '-NoBrowser', '-SkipAutostart', '-SkipCli', '-PagesUrl')
            $pagesBefore = [System.Environment]::GetEnvironmentVariable('PORTLY_PAGES_URL', 'User')
            $setupDry = & $run 'setup.ps1' ($setupDryArgs + @('https://Me.GitHub.io/portly'))
            Assert-That -Name 'setup.ps1 -DryRun -PagesUrl prints the normalised address and changes nothing' -Condition (
                $setupDry.ExitCode -eq 0 -and $setupDry.Text.Contains('PORTLY_PAGES_URL = https://me.github.io/portly/') -and
                $setupDry.Text.Contains('Dry run finished; nothing was changed.')) -Detail $setupDry.Text
            $setupOff = & $run 'setup.ps1' ($setupDryArgs + @('off'))
            Assert-That -Name 'setup.ps1 -DryRun -PagesUrl off says it removes the variable' -Condition (
                $setupOff.ExitCode -eq 0 -and $setupOff.Text.Contains('removing the user environment variable PORTLY_PAGES_URL')) -Detail $setupOff.Text
            foreach ($badPages in @('http://me.github.io/', 'me.github.io', 'https://me.github.io/?x=1', 'https://user:pw@me.github.io/')) {
                $setupBad = & $run 'setup.ps1' ($setupDryArgs + @($badPages))
                Assert-That -Name "setup.ps1 refuses -PagesUrl '$badPages' before installing anything" -Condition (
                    $setupBad.ExitCode -eq 1 -and $setupBad.Text.Contains('-PagesUrl must be') -and
                    -not $setupBad.Text.Contains('Installing dependencies')) -Detail $setupBad.Text
            }
            Assert-That -Name 'setup.ps1 -DryRun left the user environment variable PORTLY_PAGES_URL alone' -Condition (
                [System.Environment]::GetEnvironmentVariable('PORTLY_PAGES_URL', 'User') -ceq $pagesBefore)

            # setup.ps1 -DryRun -RemoteOrigin (other PCs): checked and only printed, like -PagesUrl.
            $remoteArgs = @('-DryRun', '-NoBrowser', '-SkipAutostart', '-SkipCli', '-RemoteOrigin')
            $remoteBefore = [System.Environment]::GetEnvironmentVariable('PORTLY_REMOTE_ORIGIN', 'User')
            $remoteDry = & $run 'setup.ps1' ($remoteArgs + @('https://PC.Tailnet.ts.net/'))
            Assert-That -Name 'setup.ps1 -DryRun -RemoteOrigin prints the normalised address and changes nothing' -Condition (
                $remoteDry.ExitCode -eq 0 -and $remoteDry.Text.Contains('PORTLY_REMOTE_ORIGIN = https://pc.tailnet.ts.net') -and
                $remoteDry.Text.Contains('tailscale serve --bg 5758') -and
                $remoteDry.Text.Contains('Dry run finished; nothing was changed.')) -Detail $remoteDry.Text
            $remoteOff = & $run 'setup.ps1' ($remoteArgs + @('off'))
            Assert-That -Name 'setup.ps1 -DryRun -RemoteOrigin off says it removes the three variables' -Condition (
                $remoteOff.ExitCode -eq 0 -and $remoteOff.Text.Contains('removing the user environment variables PORTLY_REMOTE_ORIGIN, PORTLY_REMOTE_PORT and PORTLY_REMOTE_LOGIN')) -Detail $remoteOff.Text
            foreach ($badRemote in @('http://pc.tailnet.ts.net', 'pc.tailnet.ts.net', 'https://pc.tailnet.ts.net/portly', 'https://pc.tailnet.ts.net/?x=1', 'https://user:pw@pc.tailnet.ts.net')) {
                $remoteBad = & $run 'setup.ps1' ($remoteArgs + @($badRemote))
                Assert-That -Name "setup.ps1 refuses -RemoteOrigin '$badRemote' before installing anything" -Condition (
                    $remoteBad.ExitCode -eq 1 -and $remoteBad.Text.Contains('-RemoteOrigin must be') -and
                    -not $remoteBad.Text.Contains('Installing dependencies')) -Detail $remoteBad.Text
            }
            Assert-That -Name 'setup.ps1 -DryRun left the user environment variable PORTLY_REMOTE_ORIGIN alone' -Condition (
                [System.Environment]::GetEnvironmentVariable('PORTLY_REMOTE_ORIGIN', 'User') -ceq $remoteBefore)

            # setup.ps1 -DryRun -RemoteLogin (Tailscale sign-in): checked, never echoed, only printed.
            $loginArgs = @('-DryRun', '-NoBrowser', '-SkipAutostart', '-SkipCli', '-RemoteOrigin', 'https://pc.tailnet.ts.net', '-RemoteLogin')
            $loginBefore = [System.Environment]::GetEnvironmentVariable('PORTLY_REMOTE_LOGIN', 'User')
            $loginDry = & $run 'setup.ps1' ($loginArgs + @('Someone@Example.test'))
            Assert-That -Name 'setup.ps1 -DryRun -RemoteLogin says it sets the variable, without the login, and changes nothing' -Condition (
                $loginDry.ExitCode -eq 0 -and $loginDry.Text.Contains('PORTLY_REMOTE_LOGIN to your Tailscale login') -and
                -not $loginDry.Text.ToLowerInvariant().Contains('someone@example.test') -and
                $loginDry.Text.Contains('Dry run finished; nothing was changed.')) -Detail $loginDry.Text
            $loginOff = & $run 'setup.ps1' ($loginArgs + @('off'))
            Assert-That -Name 'setup.ps1 -DryRun -RemoteLogin off says it removes the variable' -Condition (
                $loginOff.ExitCode -eq 0 -and $loginOff.Text.Contains('Tailscale sign-in off: removing the user environment variable PORTLY_REMOTE_LOGIN')) -Detail $loginOff.Text
            foreach ($badLogin in @('someone', 'someone@a@b', 'some one@example.test', '@example.test')) {
                $loginBad = & $run 'setup.ps1' ($loginArgs + @($badLogin))
                Assert-That -Name "setup.ps1 refuses -RemoteLogin '$badLogin' before installing anything" -Condition (
                    $loginBad.ExitCode -eq 1 -and $loginBad.Text.Contains('-RemoteLogin must be') -and
                    -not $loginBad.Text.Contains('Installing dependencies')) -Detail $loginBad.Text
            }
            $loginNoOrigin = & $run 'setup.ps1' @('-DryRun', '-NoBrowser', '-SkipAutostart', '-SkipCli', '-RemoteOrigin', 'off', '-RemoteLogin', 'someone@example.test')
            Assert-That -Name 'setup.ps1 refuses -RemoteLogin without the address other PCs use' -Condition (
                $loginNoOrigin.ExitCode -eq 1 -and $loginNoOrigin.Text.Contains('-RemoteLogin needs the address other PCs use') -and
                -not $loginNoOrigin.Text.Contains('removing the user environment variables')) -Detail $loginNoOrigin.Text
            Assert-That -Name 'setup.ps1 -DryRun left the user environment variable PORTLY_REMOTE_LOGIN alone' -Condition (
                [System.Environment]::GetEnvironmentVariable('PORTLY_REMOTE_LOGIN', 'User') -ceq $loginBefore)

            # A copy of setup.ps1 (as irm | iex runs it) pointed at an existing checkout says it
            # does not update that checkout, and how to.
            $setupCopyDir = Join-Path $workDir "setup-copy-$label"
            $null = New-Item -ItemType Directory -Path $setupCopyDir -Force
            Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'setup.ps1') -Destination $setupCopyDir
            $setupReuse = & $run (Join-Path $setupCopyDir 'setup.ps1') @('-InstallDir', $repoRoot, '-DryRun', '-NoBrowser', '-SkipAutostart', '-SkipCli')
            Assert-That -Name 'setup.ps1 run on its own with an existing checkout says it uses that code without updating it, and how to update' -Condition (
                $setupReuse.ExitCode -eq 0 -and $setupReuse.Text.Contains("Found an existing checkout in $repoRoot. Setup uses its code as it is and does not update it.") -and
                $setupReuse.Text -match 'Its code: \S+ at [0-9a-f]{7,} from \d{4}-\d{2}-\d{2}' -and
                $setupReuse.Text.Contains("instead: git -C ""$repoRoot"" pull, then run setup again") -and
                $setupReuse.Text.Contains('Dry run finished; nothing was changed.')) -Detail $setupReuse.Text

            # PATH without the folders that hold any of the named programs, to hide them from a
            # child. ([System.IO.File]::Exists answers False for a malformed entry, such as one in
            # quotes, where Join-Path throws and would abort this whole section.)
            $pathWithout = {
                param([string[]]$Programs)
                $kept = foreach ($entry in @($env:Path -split ';')) {
                    if (-not $entry) { continue }
                    $dir = $entry.Trim('"')
                    $hit = $false
                    foreach ($program in $Programs) {
                        if ([System.IO.File]::Exists("$dir\$program")) { $hit = $true }
                    }
                    if (-not $hit) { $entry }
                }
                return (@($kept) -join ';')
            }
            # setup.ps1 -DryRun on a PC without Node.js: node.exe is hidden from the child's PATH,
            # and winget.exe with it, so the plan is printed without asking winget anything (no
            # network) and names the package for the pinned major.
            $hiddenPath = & $pathWithout @('node.exe', 'winget.exe')
            $setupNoNode = Invoke-WithProcessEnv @{ Path = $hiddenPath } { & $run 'setup.ps1' @('-DryRun', '-NoBrowser', '-SkipAutostart', '-SkipCli') }
            Assert-That -Name "setup.ps1 -DryRun without node.exe on PATH plans the Node.js $PortlyNodeMajor install and names $PortlyNodeWingetId (OpenJS.NodeJS.LTS as the fallback)" -Condition (
                $setupNoNode.ExitCode -eq 0 -and $setupNoNode.Text.Contains("Node.js is not installed; installing Node.js $PortlyNodeMajor with winget") -and
                $setupNoNode.Text.Contains("winget install --id $PortlyNodeWingetId --exact --source winget") -and
                $setupNoNode.Text.Contains("(or OpenJS.NodeJS.LTS while winget's LTS is still Node.js $PortlyNodeMajor") -and
                $setupNoNode.Text.Contains('winget is not available on this PC') -and
                $setupNoNode.Text.Contains('Dry run finished; nothing was changed.')) -Detail $setupNoNode.Text
            # Node.js of another major on PATH: the real node.exe, told through a NODE_OPTIONS
            # preload to report v<major+2>.0.0 (setup.ps1 only asks it for process.versions.node).
            # setup.ps1 stops before installing anything, with the same message as Resolve-PtNode.
            # winget.exe is hidden from that child's PATH: with it at hand the message would also
            # name the id that carries the pinned major today, a lookup this check keeps off the
            # network.
            $otherMajor = $PortlyNodeMajor + 2
            $otherMajorPreload = Join-Path $workDir 'fake-node\report-other-major.mjs'
            $null = New-Item -ItemType Directory -Path (Split-Path -Parent $otherMajorPreload) -Force
            [System.IO.File]::WriteAllText($otherMajorPreload, (@(
                'const real = globalThis.process;',
                "const versions = Object.assign({}, real.versions, { node: '$otherMajor.0.0' });",
                'Object.defineProperty(globalThis, ''process'', { configurable: true, writable: true, value: new Proxy(real, {',
                '  get(target, key) { return key === ''versions'' ? versions : Reflect.get(target, key); }',
                '}) });') -join "`n"), [System.Text.Encoding]::ASCII)
            $otherMajorUrl = ([System.Uri]$otherMajorPreload).AbsoluteUri
            $noWingetPath = & $pathWithout @('winget.exe')
            $setupOtherMajor = Invoke-WithProcessEnv @{ NODE_OPTIONS = "--import=$otherMajorUrl"; Path = $noWingetPath } { & $run 'setup.ps1' @('-DryRun', '-NoBrowser', '-SkipAutostart', '-SkipCli') }
            Assert-That -Name "setup.ps1 stops when the node.exe on PATH is another major (v$otherMajor.0.0), before installing anything, with what to do" -Condition (
                $setupOtherMajor.ExitCode -eq 1 -and
                $setupOtherMajor.Text.Contains("ERROR: Portly needs Node.js $PortlyNodeMajor, found v$otherMajor.0.0; install Node.js $PortlyNodeMajor from https://nodejs.org/ or with winget install $PortlyNodeWingetId (OpenJS.NodeJS.LTS while winget's LTS is still $PortlyNodeMajor)") -and
                $setupOtherMajor.Text.Contains(', open a new PowerShell window and run this again.') -and
                -not $setupOtherMajor.Text.Contains('Today winget lists') -and
                -not $setupOtherMajor.Text.Contains('Installing dependencies') -and -not $setupOtherMajor.Text.Contains('winget install --id')) -Detail $setupOtherMajor.Text

            # get-extension.ps1 -ZipPath into folders under $workDir (-NoBrowser: no clipboard, no browser).
            $extDest = Join-Path $workDir "get-extension-$label\extension"
            $extArgs = @('-ZipPath', $extZip, '-Destination', $extDest, '-NoBrowser')
            $extDry = & $run 'get-extension.ps1' ($extArgs + @('-DryRun'))
            Assert-That -Name 'get-extension.ps1 -DryRun names the version and changes nothing' -Condition (
                $extDry.ExitCode -eq 0 -and $extDry.Text.Contains("Would put Portly New Tab $extVersion in $extDest") -and
                $extDry.Text.Contains('Tailscale (how this PC reaches the main PC)') -and
                $extDry.Text.Contains('Dry run finished; nothing was changed.') -and -not (Test-Path -LiteralPath $extDest)) -Detail $extDry.Text
            $extFirst = & $run 'get-extension.ps1' $extArgs
            Assert-That -Name 'get-extension.ps1 -ZipPath checks the SHA-256, unpacks the extension (no tests or tools) and shows the Load unpacked steps' -Condition (
                $extFirst.ExitCode -eq 0 -and $extFirst.Text.Contains('SHA-256 checked') -and
                $extFirst.Text.Contains("Portly New Tab $extVersion is in $extDest") -and $extFirst.Text.Contains("Load unpacked -> select $extDest") -and
                (Test-Path -LiteralPath (Join-Path $extDest 'manifest.json') -PathType Leaf) -and
                (Test-Path -LiteralPath (Join-Path $extDest 'icons\icon-128.png') -PathType Leaf) -and
                -not (Test-Path -LiteralPath (Join-Path $extDest 'test')) -and -not (Test-Path -LiteralPath "$extDest.new")) -Detail $extFirst.Text
            $extSame = & $run 'get-extension.ps1' $extArgs
            Assert-That -Name 'get-extension.ps1 leaves the same version alone' -Condition (
                $extSame.ExitCode -eq 0 -and $extSame.Text.Contains("Portly New Tab $extVersion is already in $extDest")) -Detail $extSame.Text
            $extMarker = Join-Path $extDest 'left-from-before.txt'
            [System.IO.File]::WriteAllText($extMarker, 'old')
            $extForce = & $run 'get-extension.ps1' ($extArgs + @('-Force'))
            Assert-That -Name 'get-extension.ps1 -Force replaces the folder and says to click Reload' -Condition (
                $extForce.ExitCode -eq 0 -and $extForce.Text.Contains("Updated Portly New Tab $extVersion -> $extVersion") -and
                $extForce.Text.Contains('Click Reload') -and -not (Test-Path -LiteralPath $extMarker) -and
                -not (Test-Path -LiteralPath "$extDest.previous") -and (Test-Path -LiteralPath (Join-Path $extDest 'manifest.json') -PathType Leaf)) -Detail $extForce.Text
            $extBadHash = & $run 'get-extension.ps1' ($extArgs + @('-Force', '-Sha256', ('0' * 64)))
            Assert-That -Name 'get-extension.ps1 refuses a zip whose SHA-256 does not match and changes nothing' -Condition (
                $extBadHash.ExitCode -eq 1 -and $extBadHash.Text.Contains("The zip's SHA-256 is") -and
                (Test-Path -LiteralPath (Join-Path $extDest 'manifest.json') -PathType Leaf)) -Detail $extBadHash.Text
            $extForeign = Join-Path $workDir "get-extension-foreign-$label"
            $null = New-Item -ItemType Directory -Path $extForeign -Force
            [System.IO.File]::WriteAllText((Join-Path $extForeign 'notes.txt'), 'mine')
            $extForeignRun = & $run 'get-extension.ps1' @('-ZipPath', $extZip, '-Destination', $extForeign, '-NoBrowser')
            Assert-That -Name 'get-extension.ps1 refuses a folder that holds something else' -Condition (
                $extForeignRun.ExitCode -eq 1 -and $extForeignRun.Text.Contains('holds no Portly New Tab') -and
                (Test-Path -LiteralPath (Join-Path $extForeign 'notes.txt') -PathType Leaf) -and
                -not (Test-Path -LiteralPath (Join-Path $extForeign 'manifest.json'))) -Detail $extForeignRun.Text
            $extBadSite = & $run 'get-extension.ps1' @('-SiteUrl', 'http://example.invalid/', '-Destination', (Join-Path $workDir "get-extension-site-$label"), '-NoBrowser', '-DryRun')
            Assert-That -Name 'get-extension.ps1 refuses an http -SiteUrl before downloading anything' -Condition (
                $extBadSite.ExitCode -eq 1 -and $extBadSite.Text.Contains('-SiteUrl must be') -and $extBadSite.Text.Contains('It must use https')) -Detail $extBadSite.Text

            # publish-static.ps1: argument checks and the dry run, against folders under $workDir only
            # (-DryRun never builds, commits or pushes).
            $notRepo = Join-Path $workDir "publish-not-a-repo-$label"
            $null = New-Item -ItemType Directory -Path $notRepo -Force
            $publishNotRepo = & $run 'publish-static.ps1' @('-PublicRepoPath', $notRepo, '-DryRun')
            Assert-That -Name 'publish-static.ps1 refuses a target that is not a git repository' -Condition (
                $publishNotRepo.ExitCode -eq 1 -and $publishNotRepo.Text.Contains('is not a git repository')) -Detail $publishNotRepo.Text
            $publishSelf = & $run 'publish-static.ps1' @('-PublicRepoPath', $repoRoot, '-DryRun')
            Assert-That -Name 'publish-static.ps1 refuses the Portly repository itself' -Condition (
                $publishSelf.ExitCode -eq 1 -and $publishSelf.Text.Contains('Portly repository itself')) -Detail $publishSelf.Text
            $publishBadBase = & $run 'publish-static.ps1' @('-PublicRepoPath', $notRepo, '-Base', 'pages', '-DryRun')
            Assert-That -Name 'publish-static.ps1 validates -Base (must start and end with /)' -Condition (
                $publishBadBase.ExitCode -eq 1 -and $publishBadBase.Text.Contains('must start and end with')) -Detail $publishBadBase.Text
            $checkGit = Get-Command -Name 'git.exe' -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($null -ne $checkGit) {
                $gitIn = {
                    param([string]$Repo, [string[]]$Arguments)
                    $previous = $ErrorActionPreference
                    $ErrorActionPreference = 'Continue'
                    try { return (@(& $checkGit.Source -C $Repo @Arguments 2>&1 | ForEach-Object { "$_" }) -join "`n") } finally { $ErrorActionPreference = $previous }
                }
                $gitStatus = { param([string]$Repo) & $gitIn $Repo @('status', '--porcelain', '--untracked-files=all') }
                # A throwaway repository under $workDir with these files committed (none: just `git init`)
                # stands in for the public Pages clone.
                $newPagesRepo = {
                    param([string]$Name, [hashtable]$Files)
                    $repo = Join-Path $workDir "$Name-$label"
                    $null = New-Item -ItemType Directory -Path $repo -Force
                    $null = & $gitIn $repo @('init', '-q', '-b', 'main')
                    $null = & $gitIn $repo @('config', 'user.email', 'check@example.invalid')
                    $null = & $gitIn $repo @('config', 'user.name', 'check-scripts')
                    if ($Files.Count -gt 0) {
                        foreach ($path in $Files.Keys) {
                            $full = Join-Path $repo $path
                            $null = New-Item -ItemType Directory -Path (Split-Path -Parent $full) -Force
                            [System.IO.File]::WriteAllText($full, $Files[$path])
                        }
                        $null = & $gitIn $repo @('add', '-A')
                        $null = & $gitIn $repo @('commit', '-q', '-m', 'existing content')
                    }
                    return $repo
                }
                # (Windows PowerShell may wrap long lines; compare with whitespace collapsed.)
                $flat = { param([string]$Text) $Text -replace '\s+', ' ' }

                # An earlier Portly publish (index.html with the build marker, assets\, .nojekyll) plus a CNAME.
                $markerIndex = '<!doctype html><html><head><meta name="portly-build" content="static"><script type="module" src="/pages/assets/app.js"></script></head></html>'
                $pagesRepo = & $newPagesRepo 'publish-pages' @{ 'index.html' = $markerIndex; 'assets/app.js' = 'app'; '.nojekyll' = ''; 'CNAME' = 'portly.example.invalid' }
                $pagesStatusBefore = & $gitStatus $pagesRepo
                $publishDry = & $run 'publish-static.ps1' @('-PublicRepoPath', $pagesRepo, '-Base', '/pages/', '-DryRun', '-NoPush')
                $pagesStatusAfter = & $gitStatus $pagesRepo
                Assert-That -Name 'publish-static.ps1 -DryRun on an earlier Portly publish exits 0, prints the plan (base, files to remove, kept CNAME, commit, no push) and changes nothing' -Condition (
                    $publishDry.ExitCode -eq 0 -and $publishDry.Text.Contains('PORTLY_STATIC_BASE=/pages/') -and
                    $publishDry.Text.Contains('- index.html') -and $publishDry.Text.Contains('- assets/app.js') -and $publishDry.Text.Contains('- .nojekyll') -and
                    $publishDry.Text.Contains('3 tracked file(s); kept: CNAME') -and
                    $publishDry.Text.Contains('Publish Portly ') -and $publishDry.Text.Contains('skipped (-NoPush)') -and
                    $publishDry.Text.Contains('Dry run complete: nothing was built, copied, committed or pushed.') -and
                    $pagesStatusBefore -eq '' -and $pagesStatusAfter -eq '' -and (Test-Path -LiteralPath (Join-Path $pagesRepo 'index.html') -PathType Leaf)) -Detail $publishDry.Text
                $hubBefore = [System.Environment]::GetEnvironmentVariable('PORTLY_PUBLISH_HUB', 'User')
                $publishHub = & $run 'publish-static.ps1' @('-PublicRepoPath', $pagesRepo, '-Base', '/pages/', '-Hub', 'https://desk.tail1234.ts.net/', '-DryRun', '-NoPush')
                $publishBadHub = & $run 'publish-static.ps1' @('-PublicRepoPath', $pagesRepo, '-Base', '/pages/', '-Hub', 'https://example.com', '-DryRun', '-NoPush')
                Assert-That -Name 'publish-static.ps1 -Hub shows the main PC in the dry run without remembering it, and refuses an address that is not on ts.net' -Condition (
                    $publishHub.ExitCode -eq 0 -and $publishHub.Text.Contains('https://desk.tail1234.ts.net (the published site names it)') -and
                    $publishBadHub.ExitCode -eq 1 -and $publishBadHub.Text.Contains('-Hub must be') -and
                    [System.Environment]::GetEnvironmentVariable('PORTLY_PUBLISH_HUB', 'User') -ceq $hubBefore) -Detail ($publishHub.Text + $publishBadHub.Text)
                $publishNoRemote = & $run 'publish-static.ps1' @('-PublicRepoPath', $pagesRepo, '-DryRun')
                Assert-That -Name 'publish-static.ps1 refuses to plan a push when the target has no remote' -Condition (
                    $publishNoRemote.ExitCode -eq 1 -and $publishNoRemote.Text.Contains('nothing to push to')) -Detail $publishNoRemote.Text

                # Another site's repository (portly-site, <user>.github.io): never emptied without -ReplaceEverything.
                $foreignRepo = & $newPagesRepo 'publish-foreign' @{ 'index.html' = '<html>my site</html>'; 'privacy.html' = 'privacy'; 'README.md' = 'readme' }
                $publishForeign = & $run 'publish-static.ps1' @('-PublicRepoPath', $foreignRepo, '-DryRun', '-NoPush')
                $foreignText = & $flat $publishForeign.Text
                Assert-That -Name 'publish-static.ps1 refuses a repository holding files that are not a Portly publish (privacy.html), also in -DryRun' -Condition (
                    $publishForeign.ExitCode -eq 1 -and $foreignText.Contains('neither empty nor an earlier Portly publish') -and
                    $foreignText.Contains('privacy.html') -and $foreignText.Contains('-ReplaceEverything') -and -not $foreignText.Contains('Dry run complete')) -Detail $publishForeign.Text
                $publishReplace = & $run 'publish-static.ps1' @('-PublicRepoPath', $foreignRepo, '-DryRun', '-NoPush', '-ReplaceEverything')
                Assert-That -Name 'publish-static.ps1 -ReplaceEverything accepts it and lists every file it would delete (README.md kept)' -Condition (
                    $publishReplace.ExitCode -eq 0 -and $publishReplace.Text.Contains('- privacy.html') -and $publishReplace.Text.Contains('- index.html') -and
                    $publishReplace.Text.Contains('2 tracked file(s); kept: README.md') -and (& $gitStatus $foreignRepo) -eq '' -and
                    (Test-Path -LiteralPath (Join-Path $foreignRepo 'privacy.html') -PathType Leaf)) -Detail $publishReplace.Text
                $otherBuild = & $newPagesRepo 'publish-other-build' @{ 'index.html' = '<html><script src="/assets/app.js"></script></html>'; 'assets/app.js' = 'app' }
                $publishOther = & $run 'publish-static.ps1' @('-PublicRepoPath', $otherBuild, '-DryRun', '-NoPush')
                Assert-That -Name 'publish-static.ps1 refuses index.html + assets\ without the portly-build marker' -Condition (
                    $publishOther.ExitCode -eq 1 -and (& $flat $publishOther.Text).Contains('is not a Portly build')) -Detail $publishOther.Text

                # A new, empty repository (no commit yet) is fine.
                $emptyRepo = & $newPagesRepo 'publish-empty' @{}
                $publishEmpty = & $run 'publish-static.ps1' @('-PublicRepoPath', $emptyRepo, '-DryRun', '-NoPush')
                Assert-That -Name 'publish-static.ps1 -DryRun accepts a new, empty repository (unborn branch)' -Condition (
                    $publishEmpty.ExitCode -eq 0 -and $publishEmpty.Text.Contains('branch main') -and $publishEmpty.Text.Contains('0 tracked file(s)')) -Detail $publishEmpty.Text

                # -Base must match the github.com repository: /<repo>/ for a project site, / for <user>.github.io.
                $null = & $gitIn $emptyRepo @('remote', 'add', 'origin', 'https://github.com/example/portly-pages.git')
                $publishRootBase = & $run 'publish-static.ps1' @('-PublicRepoPath', $emptyRepo, '-Base', '/', '-DryRun')
                Assert-That -Name 'publish-static.ps1 refuses -Base / for the project repository example/portly-pages' -Condition (
                    $publishRootBase.ExitCode -eq 1 -and (& $flat $publishRootBase.Text).Contains('-Base must be /portly-pages/ (got /)')) -Detail $publishRootBase.Text
                $publishProjectBase = & $run 'publish-static.ps1' @('-PublicRepoPath', $emptyRepo, '-Base', '/portly-pages/', '-DryRun')
                Assert-That -Name 'publish-static.ps1 accepts -Base /portly-pages/ there and plans the push and the site URL' -Condition (
                    $publishProjectBase.ExitCode -eq 0 -and $publishProjectBase.Text.Contains('git push -u origin main') -and
                    $publishProjectBase.Text.Contains('https://example.github.io/portly-pages/')) -Detail $publishProjectBase.Text
                $null = & $gitIn $emptyRepo @('remote', 'set-url', 'origin', 'git@github.com:Example/Example.github.io.git')
                $publishUserSite = & $run 'publish-static.ps1' @('-PublicRepoPath', $emptyRepo, '-Base', '/pages/', '-DryRun')
                $publishUserRoot = & $run 'publish-static.ps1' @('-PublicRepoPath', $emptyRepo, '-Base', '/', '-DryRun')
                Assert-That -Name 'publish-static.ps1 wants -Base / for a <user>.github.io repository' -Condition (
                    $publishUserSite.ExitCode -eq 1 -and (& $flat $publishUserSite.Text).Contains('-Base must be / (got /pages/)') -and
                    $publishUserRoot.ExitCode -eq 0) -Detail "$($publishUserSite.Text)`n$($publishUserRoot.Text)"
                $null = & $gitIn $pagesRepo @('remote', 'add', 'origin', 'https://github.com/example/portly-pages.git')
                $publishCustomDomain = & $run 'publish-static.ps1' @('-PublicRepoPath', $pagesRepo, '-Base', '/', '-DryRun')
                Assert-That -Name 'publish-static.ps1 accepts -Base / for a repository with a CNAME file (custom domain)' -Condition (
                    $publishCustomDomain.ExitCode -eq 0) -Detail $publishCustomDomain.Text

                # -Subfolder portly: only portly/ is replaced; the old Portly root files go once; other files stay.
                $subRepo = & $newPagesRepo 'publish-sub' @{ 'index.html' = $markerIndex; 'assets/app.js' = 'app'; '.nojekyll' = ''; 'CNAME' = 'portly.example.invalid'; 'other.html' = 'mine' }
                $subBefore = & $gitStatus $subRepo
                $publishSub = & $run 'publish-static.ps1' @('-PublicRepoPath', $subRepo, '-Subfolder', 'portly', '-DryRun', '-NoPush')
                $subText = & $flat $publishSub.Text
                Assert-That -Name 'publish-static.ps1 -Subfolder portly -DryRun builds for /portly/, lists the old Portly root files, keeps other.html and CNAME, and changes nothing' -Condition (
                    $publishSub.ExitCode -eq 0 -and $publishSub.Text.Contains('PORTLY_STATIC_BASE=/portly/') -and
                    $publishSub.Text.Contains('- index.html') -and $publishSub.Text.Contains('- assets/app.js') -and
                    -not $publishSub.Text.Contains('- other.html') -and -not $publishSub.Text.Contains('- CNAME') -and
                    $subText.Contains('Dry run complete') -and $subBefore -eq '' -and (& $gitStatus $subRepo) -eq '') -Detail $publishSub.Text
                $publishSubBad = & $run 'publish-static.ps1' @('-PublicRepoPath', $subRepo, '-Subfolder', '../x', '-DryRun', '-NoPush')
                Assert-That -Name 'publish-static.ps1 refuses a -Subfolder that is not a plain folder name' -Condition ($publishSubBad.ExitCode -ne 0) -Detail $publishSubBad.Text

                # -DryRun before the first build: a copy of the script in a scratch checkout without web\dist-static.
                $unbuilt = Join-Path $workDir "publish-unbuilt-$label"
                $null = New-Item -ItemType Directory -Path (Join-Path $unbuilt 'scripts\lib') -Force
                $null = New-Item -ItemType Directory -Path (Join-Path $unbuilt 'web') -Force
                Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'publish-static.ps1') -Destination (Join-Path $unbuilt 'scripts')
                Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'lib\Common.ps1') -Destination (Join-Path $unbuilt 'scripts\lib')
                [System.IO.File]::WriteAllText((Join-Path $unbuilt 'web\vite.config.ts'), '// stub')
                [System.IO.File]::WriteAllText((Join-Path $unbuilt 'package.json'), '{"version":"0.0.0-check"}')
                $publishUnbuilt = & $run (Join-Path $unbuilt 'scripts\publish-static.ps1') @('-PublicRepoPath', $pagesRepo, '-Base', '/pages/', '-DryRun', '-NoPush')
                Assert-That -Name 'publish-static.ps1 -DryRun works before the first build (no web\dist-static yet)' -Condition (
                    $publishUnbuilt.ExitCode -eq 0 -and $publishUnbuilt.Text.Contains('not built yet; the build creates it') -and
                    $publishUnbuilt.Text.Contains('Publish Portly 0.0.0-check')) -Detail $publishUnbuilt.Text

                [System.IO.File]::WriteAllText((Join-Path $pagesRepo 'untracked.txt'), 'x')
                $publishDirty = & $run 'publish-static.ps1' @('-PublicRepoPath', $pagesRepo, '-DryRun', '-NoPush')
                Assert-That -Name 'publish-static.ps1 refuses a target with untracked or uncommitted files' -Condition (
                    $publishDirty.ExitCode -eq 1 -and $publishDirty.Text.Contains('uncommitted changes or untracked files')) -Detail $publishDirty.Text

                # Clones of a local "origin" (nothing leaves this PC: a dry run fetches, but never
                # pushes). Level: reported as such. Only behind: a real run fast-forwards first, so
                # the plan lists the origin's files. Diverged: refused with the commands to merge,
                # never merged here. Ahead only: fine, the push carries the local commits. A
                # .gitattributes from an earlier publish counts as Portly's own file.
                $commitIn = {
                    param([string]$Repo, [string]$Path, [string]$Text)
                    $full = Join-Path $Repo $Path
                    $null = New-Item -ItemType Directory -Path (Split-Path -Parent $full) -Force
                    [System.IO.File]::WriteAllText($full, $Text)
                    $null = & $gitIn $Repo @('add', '-A')
                    $null = & $gitIn $Repo @('commit', '-q', '-m', "add $Path")
                }
                $cloneOf = {
                    param([string]$Origin, [string]$Name)
                    $clone = Join-Path $workDir "$Name-$label"
                    $null = & $gitIn $workDir @('clone', '-q', $Origin, $clone)
                    $null = & $gitIn $clone @('config', 'user.email', 'check@example.invalid')
                    $null = & $gitIn $clone @('config', 'user.name', 'check-scripts')
                    return $clone
                }
                $pagesOrigin = & $newPagesRepo 'publish-origin' @{ 'index.html' = $markerIndex; 'assets/app.js' = 'app'; '.nojekyll' = ''; '.gitattributes' = "*.ps1 -text`n" }
                $behindClone = & $cloneOf $pagesOrigin 'publish-behind'
                $publishLevel = & $run 'publish-static.ps1' @('-PublicRepoPath', $behindClone, '-Base', '/pages/', '-DryRun')
                Assert-That -Name 'publish-static.ps1 -DryRun fetches and reports a clone level with origin/main, plans git push and .gitattributes, and accepts an earlier publish that has one' -Condition (
                    $publishLevel.ExitCode -eq 0 -and (& $flat $publishLevel.Text).Contains('origin/main, fetched: level with this clone') -and
                    $publishLevel.Text.Contains('- .gitattributes') -and $publishLevel.Text.Contains('+ .nojekyll + .gitattributes') -and
                    $publishLevel.Text.Contains('git push') -and $publishLevel.Text.Contains('Dry run complete')) -Detail $publishLevel.Text
                & $commitIn $pagesOrigin 'assets/new.js' 'new'
                $behindHead = & $gitIn $behindClone @('rev-parse', 'HEAD')
                $publishBehind = & $run 'publish-static.ps1' @('-PublicRepoPath', $behindClone, '-Base', '/pages/', '-DryRun')
                Assert-That -Name 'publish-static.ps1 -DryRun on a clone behind origin/main says a real run fast-forwards it first, lists the origin''s files, and changes nothing' -Condition (
                    $publishBehind.ExitCode -eq 0 -and (& $flat $publishBehind.Text).Contains('1 commit(s) behind it and has no local commits, so it is fast-forwarded first') -and
                    $publishBehind.Text.Contains('- assets/new.js') -and $publishBehind.Text.Contains('Dry run complete') -and
                    (& $gitIn $behindClone @('rev-parse', 'HEAD')) -ceq $behindHead -and (& $gitStatus $behindClone) -eq '' -and
                    -not (Test-Path -LiteralPath (Join-Path $behindClone 'assets\new.js'))) -Detail $publishBehind.Text
                & $commitIn $behindClone 'README.md' 'mine'
                $divergedHead = & $gitIn $behindClone @('rev-parse', 'HEAD')
                $publishDiverged = & $run 'publish-static.ps1' @('-PublicRepoPath', $behindClone, '-Base', '/pages/', '-DryRun')
                $divergedText = & $flat $publishDiverged.Text
                Assert-That -Name 'publish-static.ps1 refuses a diverged clone, also in -DryRun, with the merge (and the reset) command for it, and merges nothing' -Condition (
                    $publishDiverged.ExitCode -eq 1 -and
                    $divergedText.Contains('has diverged from origin/main (fetched): 1 local commit(s) are not on origin/main, and 1 commit(s) of origin/main are not here') -and
                    $divergedText.Contains("git -C ""$behindClone"" merge -X ours --no-edit origin/main") -and
                    $divergedText.Contains("git -C ""$behindClone"" reset --hard origin/main") -and
                    -not $divergedText.Contains('Dry run complete') -and
                    (& $gitIn $behindClone @('rev-parse', 'HEAD')) -ceq $divergedHead -and (& $gitStatus $behindClone) -eq '') -Detail $publishDiverged.Text
                $aheadClone = & $cloneOf $pagesOrigin 'publish-ahead'
                & $commitIn $aheadClone 'README.md' 'mine'
                $publishAhead = & $run 'publish-static.ps1' @('-PublicRepoPath', $aheadClone, '-Base', '/pages/', '-DryRun')
                Assert-That -Name 'publish-static.ps1 -DryRun accepts a clone ahead of origin/main (its commits go out with the push)' -Condition (
                    $publishAhead.ExitCode -eq 0 -and (& $flat $publishAhead.Text).Contains('1 local commit(s) not on it yet go out with the next push') -and
                    $publishAhead.Text.Contains('kept: README.md')) -Detail $publishAhead.Text
                # An origin that cannot be fetched (offline): a real run stops there; the dry run
                # says so, warns that it cannot tell behind from diverged, and plans with the
                # clone's own files.
                $offlineClone = & $cloneOf $pagesOrigin 'publish-offline'
                $null = & $gitIn $offlineClone @('remote', 'set-url', 'origin', (Join-Path $workDir "publish-missing-$label"))
                $offlineHead = & $gitIn $offlineClone @('rev-parse', 'HEAD')
                $publishOffline = & $run 'publish-static.ps1' @('-PublicRepoPath', $offlineClone, '-Base', '/pages/', '-DryRun')
                $offlineText = & $flat $publishOffline.Text
                Assert-That -Name 'publish-static.ps1 -DryRun goes on when the fetch fails (offline): says so, warns, lists the clone''s own files and changes nothing' -Condition (
                    $publishOffline.ExitCode -eq 0 -and $offlineText.Contains('origin/main, not fetched: git fetch failed (exit code ') -and
                    $offlineText.Contains('a real run stops at the fetch') -and $publishOffline.Text.Contains('- assets/app.js') -and
                    $publishOffline.Text.Contains('Dry run complete') -and
                    (& $gitIn $offlineClone @('rev-parse', 'HEAD')) -ceq $offlineHead -and (& $gitStatus $offlineClone) -eq '') -Detail $publishOffline.Text
            }

            # update.ps1: copies in scratch checkouts, -DryRun only.
            $updateCopies = @{ plain = (Join-Path $workDir "update-$label"); worktree = (Join-Path $workDir "update-$label\.claude\worktrees\wt") }
            foreach ($copy in $updateCopies.Values) {
                $null = New-Item -ItemType Directory -Path (Join-Path $copy 'scripts\lib') -Force
                Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'update.ps1') -Destination (Join-Path $copy 'scripts')
                Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'lib\Common.ps1') -Destination (Join-Path $copy 'scripts\lib')
                [System.IO.File]::WriteAllText((Join-Path $copy 'package-lock.json'), '{}')
            }
            $updateWorktree = & $run (Join-Path $updateCopies.worktree 'scripts\update.ps1') @('-DryRun', '-SkipPublish')
            Assert-That -Name 'update.ps1 refuses to run from a .claude\worktrees checkout' -Condition (
                $updateWorktree.ExitCode -eq 1 -and $updateWorktree.Text.Contains('temporary worktree')) -Detail $updateWorktree.Text
            $updateDry = & $run (Join-Path $updateCopies.plain 'scripts\update.ps1') @('-DryRun', '-SkipPublish', '-SkipServer')
            Assert-That -Name 'update.ps1 -DryRun plans npm ci and the web build and runs nothing' -Condition (
                $updateDry.ExitCode -eq 0 -and $updateDry.Text.Contains('[dry run] Installing dependencies') -and
                $updateDry.Text.Contains('[dry run] Building the local page') -and
                -not (Test-Path -LiteralPath (Join-Path $updateCopies.plain 'node_modules'))) -Detail $updateDry.Text
            $updateSkipDeps = & $run (Join-Path $updateCopies.plain 'scripts\update.ps1') @('-DryRun', '-SkipPublish', '-SkipServer', '-SkipDependencies')
            Assert-That -Name 'update.ps1 -SkipDependencies warns about outdated dependencies and plans no npm ci' -Condition (
                $updateSkipDeps.ExitCode -eq 0 -and $updateSkipDeps.Text.Contains('Skipping npm ci') -and
                -not $updateSkipDeps.Text.Contains('Installing dependencies') -and
                $updateSkipDeps.Text.Contains('[dry run] Building the local page')) -Detail $updateSkipDeps.Text

            # try-branch.ps1 -DryRun: only reads (the snapshot below checks the task was not disabled).
            # Without a data folder (a CI runner) it stops at that check, before anything else.
            $tryDry = & $run 'try-branch.ps1' @('-DryRun', '-PagesPort', "$(Get-FreePort)")
            $tryPlanned = $tryDry.ExitCode -eq 0 -and $tryDry.Text.Contains('Dry run complete: nothing was built, stopped, copied or started.') -and
                $tryDry.Text.Contains("without backups, logs and $(Get-PtRuntimeDir)") -and $tryDry.Text.Contains('- build: npm run build')
            $tryNoData = $tryDry.ExitCode -eq 1 -and $tryDry.Text.Contains('No data folder at')
            Assert-That -Name 'try-branch.ps1 -DryRun prints the plan (or finds no data folder) and runs nothing' -Condition (
                ($tryPlanned -or $tryNoData) -and -not $tryDry.Text.Contains('Building the page')) -Detail $tryDry.Text

            # The portly command and its installer (-DryRun only; the PATH is never written here).
            foreach ($copy in $updateCopies.Values) {
                foreach ($name in @('portly.ps1', 'install-cli.ps1', 'status.ps1')) {
                    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $copy 'scripts')
                }
                Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'lib\Remote.ps1') -Destination (Join-Path $copy 'scripts\lib')
            }
            $cliHelp = & $run (Join-Path $updateCopies.plain 'scripts\portly.ps1') @('--help')
            Assert-That -Name 'portly --help prints the usage and exits 0' -Condition (
                $cliHelp.ExitCode -eq 0 -and $cliHelp.Text.Contains('Usage: portly') -and $cliHelp.Text.Contains('  update ') -and
                $cliHelp.Text.Contains('--no-publish') -and $cliHelp.Text.IndexOf([char]27) -lt 0) -Detail $cliHelp.Text
            $cliPairHelp = $cliHelp.Text.Contains('--port <n>') -and $cliHelp.Text.Contains('  connect ') -and $cliHelp.Text.Contains('  disconnect')
            $cliBadAddress = & $run (Join-Path $updateCopies.plain 'scripts\portly.ps1') @('connect', 'pc.example.ts.net')
            $cliNotConnected = & $run (Join-Path $updateCopies.plain 'scripts\portly.ps1') @('disconnect')
            Assert-That -Name 'portly --help lists connect and disconnect, and both reach their code (bad address: 2; nothing to disconnect: 0)' -Condition (
                $cliPairHelp -and $cliBadAddress.ExitCode -eq 2 -and $cliNotConnected.ExitCode -eq 0 -and $cliNotConnected.Text.Contains('not connected')) -Detail "$($cliBadAddress.Text)`n$($cliNotConnected.Text)"
            $cliUnknown = & $run (Join-Path $updateCopies.plain 'scripts\portly.ps1') @('--bogus')
            $cliBadOption = & $run (Join-Path $updateCopies.plain 'scripts\portly.ps1') @('--rebuild', '--nope')
            Assert-That -Name 'portly rejects an unknown command or option with exit code 2' -Condition (
                $cliUnknown.ExitCode -eq 2 -and $cliBadOption.ExitCode -eq 2 -and $cliBadOption.Text.Contains("Unknown option '--nope'")) -Detail "$($cliUnknown.Text)`n$($cliBadOption.Text)"
            $cliSettings = & $run (Join-Path $updateCopies.plain 'scripts\portly.ps1') @('--settings')
            Assert-That -Name 'portly --settings shows only the settings section and exits 0' -Condition (
                $cliSettings.ExitCode -eq 0 -and $cliSettings.Text.Contains('Portly settings') -and $cliSettings.Text.Contains('Data folder') -and
                $cliSettings.Text.Contains('Pages repo') -and -not $cliSettings.Text.Contains('Health')) -Detail $cliSettings.Text
            $cliRebuild = & $run (Join-Path $updateCopies.plain 'scripts\portly.ps1') @('--rebuild', '--dry-run', '--skip-publish', '--skip-server')
            Assert-That -Name 'portly --rebuild --dry-run passes its options to update.ps1' -Condition (
                $cliRebuild.ExitCode -eq 0 -and $cliRebuild.Text.Contains('[dry run] Building the local page')) -Detail $cliRebuild.Text
            $cliRebuildWorktree = & $run (Join-Path $updateCopies.worktree 'scripts\portly.ps1') @('--rebuild', '--dry-run')
            Assert-That -Name 'portly --rebuild passes update.ps1 exit code through (worktree refused: 1)' -Condition (
                $cliRebuildWorktree.ExitCode -eq 1 -and $cliRebuildWorktree.Text.Contains('temporary worktree')) -Detail $cliRebuildWorktree.Text
            $cliDevOption = & $run (Join-Path $updateCopies.plain 'scripts\portly.ps1') @('--dev', '--nope')
            $cliDevFolder = & $run (Join-Path $updateCopies.plain 'scripts\portly.ps1') @('--dev', $workDir)
            Assert-That -Name 'portly --dev rejects an unknown option (2) and a folder that is not a checkout (1), and --help lists it' -Condition (
                $cliDevOption.ExitCode -eq 2 -and $cliDevOption.Text.Contains("Unknown option '--nope'") -and
                $cliDevFolder.ExitCode -eq 1 -and $cliDevFolder.Text.Contains('is not a Portly checkout') -and $cliHelp.Text.Contains('  dev    [folder]')) -Detail "$($cliDevOption.Text)`n$($cliDevFolder.Text)"
            $cliNewStatus = & $run (Join-Path $updateCopies.plain 'scripts\portly.ps1') @('status', '--nope')
            $cliCheckoutVersion = & $run (Join-Path $updateCopies.plain 'scripts\portly.ps1') @('update', '--version', '1.0.0')
            $cliNewDev = & $run (Join-Path $updateCopies.plain 'scripts\portly.ps1') @('dev', '--nope')
            Assert-That -Name 'portly status/update/dev (no dashes) reject a bad option with 2; --version is refused in a checkout' -Condition (
                $cliNewStatus.ExitCode -eq 2 -and $cliNewStatus.Text.Contains("Unknown option '--nope'") -and $cliNewDev.ExitCode -eq 2 -and
                $cliCheckoutVersion.ExitCode -eq 2 -and $cliCheckoutVersion.Text.Contains('is for a release install')) -Detail "$($cliNewStatus.Text)`n$($cliCheckoutVersion.Text)`n$($cliNewDev.Text)"
            Assert-That -Name 'portly --help lists --allow-dirty under update' -Condition ($cliHelp.Text.Contains('--allow-dirty')) -Detail $cliHelp.Text
            if ($null -ne $checkGit) {
                # update.ps1 on a checkout (a scratch git repository) with uncommitted changes:
                # refused, also in -DryRun, unless -AllowDirty; the portly command passes
                # --allow-dirty through, for --update too.
                $updateRepo = Join-Path $workDir "update-git-$label"
                $null = New-Item -ItemType Directory -Path (Join-Path $updateRepo 'scripts\lib') -Force
                foreach ($name in @('update.ps1', 'portly.ps1', 'install-cli.ps1', 'status.ps1')) {
                    Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $updateRepo 'scripts')
                }
                Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'lib\Common.ps1') -Destination (Join-Path $updateRepo 'scripts\lib')
                Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'lib\Remote.ps1') -Destination (Join-Path $updateRepo 'scripts\lib')
                [System.IO.File]::WriteAllText((Join-Path $updateRepo 'package-lock.json'), '{}')
                $null = & $gitIn $updateRepo @('init', '-q', '-b', 'main')
                $null = & $gitIn $updateRepo @('config', 'user.email', 'check@example.invalid')
                $null = & $gitIn $updateRepo @('config', 'user.name', 'check-scripts')
                $null = & $gitIn $updateRepo @('add', '-A')
                $null = & $gitIn $updateRepo @('commit', '-q', '-m', 'checkout')
                $updateArgs = @('-DryRun', '-SkipPublish', '-SkipServer')
                $updateClean = & $run (Join-Path $updateRepo 'scripts\update.ps1') $updateArgs
                Assert-That -Name 'update.ps1 -DryRun on a clean checkout of main plans the build with no warning' -Condition (
                    $updateClean.ExitCode -eq 0 -and $updateClean.Text.Contains('[dry run] Building the local page') -and
                    -not $updateClean.Text.Contains('uncommitted') -and -not $updateClean.Text.Contains('not main')) -Detail $updateClean.Text
                [System.IO.File]::WriteAllText((Join-Path $updateRepo 'notes.txt'), 'x')
                [System.IO.File]::WriteAllText((Join-Path $updateRepo 'package-lock.json'), '{"changed":1}')
                $updateDirty = & $run (Join-Path $updateRepo 'scripts\update.ps1') $updateArgs
                $updateDirtyText = & $flat $updateDirty.Text
                Assert-That -Name 'update.ps1 refuses a checkout with uncommitted changes (their count, -AllowDirty named), before npm ci or the build, also in -DryRun' -Condition (
                    $updateDirty.ExitCode -eq 1 -and $updateDirtyText.Contains('2 uncommitted change(s)') -and
                    $updateDirtyText.Contains('-AllowDirty (portly update --allow-dirty)') -and
                    -not $updateDirty.Text.Contains('Installing dependencies') -and -not $updateDirty.Text.Contains('Building the local page')) -Detail $updateDirty.Text
                $updateAllow = & $run (Join-Path $updateRepo 'scripts\update.ps1') ($updateArgs + @('-AllowDirty'))
                Assert-That -Name 'update.ps1 -AllowDirty goes on, with a warning that names the count' -Condition (
                    $updateAllow.ExitCode -eq 0 -and (& $flat $updateAllow.Text).Contains('2 uncommitted change(s) as they are (-AllowDirty)') -and
                    $updateAllow.Text.Contains('[dry run] Building the local page')) -Detail $updateAllow.Text
                $cliAllow = & $run (Join-Path $updateRepo 'scripts\portly.ps1') @('--rebuild', '--dry-run', '--allow-dirty', '--skip-publish', '--skip-server')
                $cliRefused = & $run (Join-Path $updateRepo 'scripts\portly.ps1') @('--rebuild', '--dry-run', '--skip-publish', '--skip-server')
                Assert-That -Name 'portly --rebuild --allow-dirty passes it to update.ps1 in a checkout; without it the refusal (exit 1) comes through' -Condition (
                    $cliAllow.ExitCode -eq 0 -and $cliAllow.Text.Contains('(-AllowDirty)') -and $cliAllow.Text.Contains('[dry run] Building the local page') -and
                    $cliRefused.ExitCode -eq 1 -and (& $flat $cliRefused.Text).Contains('2 uncommitted change(s)')) -Detail "$($cliAllow.Text)`n$($cliRefused.Text)"
            }
            $cliInstallWorktree = & $run (Join-Path $updateCopies.worktree 'scripts\install-cli.ps1') @('-DryRun')
            Assert-That -Name 'install-cli.ps1 refuses to point the command into a .claude\worktrees checkout' -Condition (
                $cliInstallWorktree.ExitCode -eq 1 -and $cliInstallWorktree.Text.Contains('temporary worktree')) -Detail $cliInstallWorktree.Text
            $cliInstallDry = & $run (Join-Path $updateCopies.plain 'scripts\install-cli.ps1') @('-DryRun')
            $cliLauncher = Join-Path $updateCopies.plain 'scripts\portly.ps1'
            Assert-That -Name 'install-cli.ps1 -DryRun shows both launchers pointing at this checkout and writes nothing' -Condition (
                $cliInstallDry.ExitCode -eq 0 -and $cliInstallDry.Text.Contains("-File `"$cliLauncher`" %*") -and
                $cliInstallDry.Text.Contains("-File '$cliLauncher' `"`$@`"") -and $cliInstallDry.Text.Contains('[dry run] Writing')) -Detail $cliInstallDry.Text
            $cliUninstallDry = & $run (Join-Path $updateCopies.plain 'scripts\install-cli.ps1') @('-Uninstall', '-DryRun')
            Assert-That -Name 'install-cli.ps1 -Uninstall -DryRun exits 0' -Condition ($cliUninstallDry.ExitCode -eq 0) -Detail $cliUninstallDry.Text
        }

        $after = & $snapshot
        Assert-That -Name 'the scheduled task, the native host registry keys, the native host folder and the copies of node.exe are unchanged' -Condition ($before -ceq $after) -Detail "$before`n-> $after"
    }
} finally {
    $fixture.StandardInput.Close()
    if (-not $fixture.WaitForExit(5000)) { $fixture.Kill() }
    try { Remove-PtFolderTree -Path $workDir } catch { Write-Warning "Could not remove $workDir : $($_.Exception.Message)" }
}

Write-Host ''
if ($script:failures.Count -gt 0) {
    Write-Host "$($script:failures.Count) check(s) failed, $script:passed passed." -ForegroundColor Red
    exit 1
}
Write-Host "All $script:passed checks passed." -ForegroundColor Green
exit 0
