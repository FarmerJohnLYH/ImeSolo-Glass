# Additional production editors on the same disposable desktop as observe.ps1.
# Run after vendor.ps1 in the current pwsh host, serially with the other UI tests.
param(
    [string]$Expected='立法机关采纳了第二种意见。',
    [string]$PortableDir="$PWD\pack\ImeSolo",
    [string]$Wav="$PWD\speech.wav",
    [string]$ReportDir="$PWD\observations",
    [ValidateSet('VSCodium','Insiders')][string[]]$Editors=@('VSCodium','Insiders'),
    [switch]$FailOnError
)
$ErrorActionPreference='Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:OS -ne 'Windows_NT' -or ![Environment]::UserInteractive) {
    throw 'Requires an interactive Windows hosted runner'
}
if ($env:CHECK_ORB -ne '1' -or $env:USE_VENDOR -ne '1' -or !('VendorProbe' -as [type])) {
    throw 'Run vendor.ps1 and enable CHECK_ORB=1 and USE_VENDOR=1 first'
}
$ReportDir=(New-Item -ItemType Directory -Force -Path $ReportDir).FullName

function Get-EditorArchive([string]$Editor) {
    $options=@{TimeoutSec=25;MaximumRetryCount=1;RetryIntervalSec=2}
    if ($Editor -eq 'Insiders') {
        $meta=Invoke-RestMethod @options -Uri 'https://update.code.visualstudio.com/api/update/win32-x64-archive/insider/latest'
        if ($meta.url -notmatch '^https://vscode\.download\.prss\.microsoft\.com/dbazure/download/insider/[0-9a-f]{40}/VSCode-win32-x64-[\w.-]+\.zip$') {
            throw 'Unexpected Microsoft Insiders archive URL'
        }
        return @{url=$meta.url;sha256=$meta.sha256hash;exe='Code - Insiders.exe'}
    }

    # The GitHub API may be rate-limited on hosted runners. VSCodium also
    # publishes SHA-256 and the archive URL in its own update manifest.
    try {
        $release=Invoke-RestMethod @options -Uri 'https://api.github.com/repos/VSCodium/vscodium/releases/latest'
        $assets=@($release.assets | Where-Object name -Match '^VSCodium-win32-x64-[\d.]+\.zip$')
        if ($assets.Count -ne 1 -or $assets[0].digest -notmatch '^sha256:[0-9a-f]{64}$') {
            throw 'No unique Windows ZIP with release digest'
        }
        $url=$assets[0].browser_download_url
        $sha=$assets[0].digest.Substring(7)
    } catch {
        $meta=Invoke-RestMethod @options -Uri 'https://raw.githubusercontent.com/VSCodium/versions/master/stable/win32/x64/archive/latest.json'
        if ($meta -is [string]) { $meta=$meta | ConvertFrom-Json }
        $url=$meta.url
        $sha=$meta.sha256hash
    }
    if ($url -notmatch '^https://github\.com/VSCodium/vscodium/releases/download/[\d.]+/VSCodium-win32-x64-[\d.]+\.zip$') {
        throw 'Unexpected VSCodium archive URL'
    }
    return @{url=$url;sha256=$sha;exe='VSCodium.exe'}
}

$failed=@()
foreach ($editor in $Editors) {
    $dir=Join-Path $env:RUNNER_TEMP ("$editor-"+[guid]::NewGuid().ToString('N'))
    $report=Join-Path $ReportDir "$editor.json"
    $result=[ordered]@{editor=$editor;pass=$false;stage='download'}
    try {
        $null=New-Item -ItemType Directory -Path $dir
        $archive=Get-EditorArchive $editor
        if ($archive.sha256 -notmatch '^[0-9a-f]{64}$') { throw 'Missing publisher SHA-256' }
        $result.archiveUrl=$archive.url
        $result.archiveSHA256=$archive.sha256
        $zip=Join-Path $dir 'archive.zip'
        curl.exe --proto '=https' --proto-redir '=https' -fsSL --connect-timeout 15 --max-time 120 --retry 2 --retry-max-time 150 -o $zip $archive.url
        if ($LASTEXITCODE) { throw "Editor download failed ($LASTEXITCODE)" }
        $result.stage='verification'
        if ((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $archive.sha256) { throw 'Archive SHA-256 mismatch' }
        $dest=Join-Path $dir 'app'
        [IO.Compression.ZipFile]::ExtractToDirectory($zip,$dest)
        $exe=Join-Path $dest $archive.exe
        if (!(Test-Path -LiteralPath $exe -PathType Leaf)) { throw "Missing $($archive.exe)" }
        if ($editor -eq 'Insiders') {
            $sig=Get-AuthenticodeSignature -LiteralPath $exe
            if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.GetNameInfo('SimpleName',$false) -ne 'Microsoft Corporation') {
                throw 'Expected a valid Microsoft signature'
            }
        }
        $result.stage='dictation'
        & "$PSScriptRoot/run.ps1" -EditorExe $exe -PortableDir $PortableDir -Wav $Wav -Expected $Expected -Report $report
        $result.pass=$true
        Write-Host "RESULT $editor PASS"
    } catch {
        $failed+=$editor
        $result.error=$_.Exception.GetBaseException().Message
        Write-Warning "RESULT $editor FAIL $($result.error) $($_.ScriptStackTrace)"
    } finally {
        # Keep run.ps1's detailed observations even when the test failed.
        if ($result.stage -eq 'dictation' -and (Test-Path -LiteralPath $report)) {
            $native=Get-Content -LiteralPath $report -Raw | ConvertFrom-Json -AsHashtable
            foreach ($key in $result.Keys) {
                if (!$native.Contains($key)) { $native[$key]=$result[$key] }
            }
            $result=$native
        }
        [IO.File]::WriteAllText($report,($result | ConvertTo-Json -Depth 10))
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
if ($FailOnError -and $failed.Count) { throw "Failed: $($failed -join ', ')" }
