# Run serially after vendor.ps1 on the disposable VB-CABLE desktop.
param(
    [string]$Expected='立法机关采纳了第二种意见。',
    [string]$PortableDir="$PWD\pack\ImeSolo",
    [string]$Wav="$PWD\speech.wav",
    [string]$ReportDir="$PWD\observations",
    [ValidateSet('Sublime','gVim')][string[]]$Editors=@('Sublime','gVim'),
    [switch]$FailOnError
)
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:OS -ne 'Windows_NT' -or ![Environment]::UserInteractive){
    throw 'Interactive hosted Windows desktop required'
}
if($env:USE_VENDOR -ne '1' -or $env:CHECK_ORB -ne '1' -or !('VendorProbe' -as [type])){
    throw 'Initialize installed IME via vendor.ps1 before more.ps1'
}
$bundles=@{
    Sublime=@('https://download.sublimetext.com/sublime_text_build_4215_x64.zip',
       '14f9d6190d5d118bd61a7067a6b00e27e6a82f5f42a94e675792ec7734e09aca','sublime_text.exe')
    gVim=@('https://github.com/vim/vim-win32-installer/releases/download/v9.2.1541/gvim_9.2.1541_x64.zip',
       'ecbb96833f4e2f3ca4d6881b70ac365ec0a6dd0e83049aa104378c47883f7a55','vim\vim92\gvim.exe')
}
$ReportDir=(New-Item -ItemType Directory -Path $ReportDir -Force).FullName
$failed=@()
foreach($editor in $Editors){
    $report=Join-Path $ReportDir "$editor.json"
    $dir=Join-Path $env:RUNNER_TEMP ("$editor-"+[guid]::NewGuid().ToString('N'))
    $stage='setup'
    try {
        $url,$hash,$leaf=$bundles[$editor]
        $null=New-Item -ItemType Directory -Path $dir
        $zip=Join-Path $dir 'archive.zip'
        $dest=Join-Path $dir 'app'
        curl.exe -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 12 --max-time 65 --retry 1 -o $zip $url
        if($LASTEXITCODE){throw "Download failed: $editor"}
        if((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash -ne $hash){throw "Archive SHA-256 mismatch: $editor"}
        Write-Host "Verified $editor sha256=$hash source=$url"
        [IO.Compression.ZipFile]::ExtractToDirectory($zip,$dest)
        $exe=Join-Path $dest $leaf
        if(!(Test-Path -LiteralPath $exe -PathType Leaf)){throw "Missing $leaf"}
        $stage='dictation'
        # Overwrite stale evidence before a second run. The harness replaces
        # this placeholder with actual observations on both success and error.
        @{pass=$false;editor=$editor;stage=$stage;error='Harness did not finish'} | ConvertTo-Json | Set-Content -LiteralPath $report -Encoding UTF8
        & "$PSScriptRoot/more-run.ps1" -EditorExe $exe -PortableDir $PortableDir -Wav $Wav -Expected $Expected -Report $report -ArchiveSHA256 $hash
        $evidence=Get-Content -LiteralPath $report -Raw | ConvertFrom-Json
        if(!$evidence.pass -or !$evidence.observations.languageVerified -or !$evidence.observations.caret -or
           !$evidence.observations.beforeStop -or !$evidence.observations.exact -or $evidence.observations.startReadyMs -lt 0){
            throw 'Incomplete native dictation evidence'
        }
        Write-Host "RESULT $editor PASS"
    } catch {
        $failed+=$editor
        Write-Warning "RESULT $editor FAIL $($_.Exception.Message) $($_.ScriptStackTrace)"
        if($stage -eq 'setup' -or !(Test-Path -LiteralPath $report)){
            @{pass=$false;editor=$editor;stage=$stage;error=$_.Exception.Message} | ConvertTo-Json | Set-Content -LiteralPath $report -Encoding UTF8
        }
    } finally {
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
if($FailOnError -and $failed.Count){throw "Failed: $($failed -join ', ')"}
