# Disposable Windows 2025 runner only. No access to private assets is needed by WinGet.
param([switch]$FromWinGet,[switch]$Loopback)
$ErrorActionPreference='Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:RUNNER_OS -ne 'Windows' -or !$env:RUNNER_TEMP -or $env:RUNNER_ARCH -ne 'X64') {throw 'Hosted Windows only'}
$root=$pwd.Path
$tmp=Join-Path $env:RUNNER_TEMP ('ImeSolo Test '+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory $tmp
$null=New-Item -ItemType Directory -Force observations
$manifest="$root/packaging/winget/1.7.0"
$report="$root/observations/winget.json"
$r=[ordered]@{pass=$false;stage='preflight';os=[Environment]::OSVersion.Version.ToString();installedByWinGet=[bool]$FromWinGet}
function Save {$r|ConvertTo-Json -Depth 6|Set-Content $report -Encoding UTF8}
function Download([string]$url,[string]$name,[string]$sha){
    if(!(Test-Path $name) -or (Get-FileHash -LiteralPath $name).Hash -ne $sha){
        & curl.exe -fsSL --retry 3 --proto '=https' --proto-redir '=https' --connect-timeout 20 --max-time 240 -o $name $url
        if($LASTEXITCODE){throw "Download failed ($LASTEXITCODE)"}
    }
    if((Get-FileHash -LiteralPath $name).Hash -ne $sha){throw 'Hash mismatch'}
}
$changed=$false
$server=$null
if($Loopback){$FromWinGet=$true;$r.installedByWinGet=$true}
$r.loopback=[bool]$Loopback
try{
    $wm=Get-Command winget.exe -ErrorAction SilentlyContinue
    if(!$wm){
        Add-AppxPackage -RegisterByFamilyName -MainPackage Microsoft.DesktopAppInstaller_8wekyb3d8bbwe -ErrorAction Continue
        Start-Sleep 4
        $wm=Get-Command winget.exe -ErrorAction SilentlyContinue
    }
    if($wm){
        $r.winget=(& winget.exe --version|Out-String).Trim()
        & winget.exe validate --manifest $manifest --disable-interactivity *> "$root/observations/validate.txt"
        $r.validateExit=$LASTEXITCODE
    }
    $r.stage='installation';Save
    if($FromWinGet){
        if(!$wm -or $r.validateExit -ne 0){throw 'WinGet validation failed'}
        & winget.exe settings --enable LocalManifestFiles
        if($LASTEXITCODE){throw 'Local manifests unavailable'}
        $changed=$true
        if($Loopback){
            # Only the candidate executable is served, on the disposable machine itself.
            $servedir=New-Item -ItemType Directory "$tmp/http"
            Copy-Item 'candidate/ImeSolo.exe' "$servedir/ImeSolo.exe"
            $port=Get-Random -Minimum 40000 -Maximum 58000
            $server=Start-Process python.exe -WorkingDirectory $servedir.FullName -ArgumentList @('-m','http.server',"$port",'--bind','127.0.0.1') -PassThru -NoNewWindow
            Start-Sleep 2
            if($server.HasExited){throw 'Local fixture could not bind'}
            Copy-Item -LiteralPath $manifest -Destination "$tmp/manifest" -Recurse
            $manifest="$tmp/manifest"
            $yaml="$manifest/FarmerJohnLYH.ImeSolo.installer.yaml"
            $spec=Get-Content $yaml -Raw
            $spec.Replace('https://github.com/FarmerJohnLYH/ImeSolo/releases/download/v1.7.0/ImeSolo.exe',"http://127.0.0.1:$port/ImeSolo.exe")|Set-Content $yaml -Encoding utf8
        }
        & winget.exe install --manifest $manifest --scope user --disable-interactivity *> "$root/observations/install.txt"
        $r.installExit=$LASTEXITCODE
        if($r.installExit){throw 'Installation failed'}
        $entries=@(Get-ChildItem -Path "$env:LOCALAPPDATA/Microsoft/WinGet/Packages" -Filter '*.exe' -File -Recurse | Where-Object {$_.FullName -like '*FarmerJohnLYH.ImeSolo*'})
        if($entries.Count -ne 1){throw 'Expected one installed executable'}
        $app=$entries[0].FullName
        if(!(Test-Path "$env:LOCALAPPDATA/Microsoft/WinGet/Links/imesolo.exe")){throw 'WinGet link missing'}
    }else{
        $app="$tmp/ImeSolo.exe"
        Copy-Item 'candidate/ImeSolo.exe' $app
    }
    $r.build=(Get-FileHash -LiteralPath $app).Hash
    if($r.build -ne 'd14dcaf7ac2b8e68eb6ace197139e64f4e5d3a0c4641c63794ceab0cba1e282b'){throw 'Unexpected client'}
    $r.noRuntime=!(Test-Path (Join-Path (Split-Path $app) 'runtime'))
    if(!$r.noRuntime){throw 'Bundled model present'}
    $r.stage='vendor';Save
    $null=New-Item -ItemType Directory -Force "$root/vendor-cache"
    $vendor="$root/vendor-cache/iFlyIME_Setup_3.0.1756.exe"
    Download 'https://ime-res-download.xfinfr.com/100IME/20261201/db49c6f9f7d7fcbb27ee44f4abc58113/iFlyIME_Setup_3.0.1756.exe' $vendor '9ad30c26291b6b3fe2f1dbbf92af989378c5571fafd252ce5beff27e47f12038'
    $r.vendorSignature=(Get-AuthenticodeSignature -LiteralPath $vendor).Status.ToString()
    if($r.vendorSignature -ne 'Valid'){throw 'Vendor signature invalid'}
    $v=Start-Process $vendor -ArgumentList '/S' -PassThru
    if(!$v.WaitForExit(100000)){throw 'Vendor install timeout'}
    $r.vendorExit=$v.ExitCode
    Start-Sleep -Seconds 4
    $r.stage='decode';Save
    $wav="$tmp/speech.wav"
    Download 'https://huggingface.co/spaces/k2-fsa/automatic-speech-recognition/resolve/main/test_wavs/aishell2/ID0012W0162.wav' $wav 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912'
    $si=[Diagnostics.ProcessStartInfo]::new()
    $si.FileName=$app;$si.WorkingDirectory=$tmp;$si.UseShellExecute=$false
    $si.RedirectStandardOutput=$si.RedirectStandardError=$true
    $si.StandardOutputEncoding=[Text.Encoding]::UTF8
    $si.ArgumentList.Add('--transcribe');$si.ArgumentList.Add($wav)
    $proc=[Diagnostics.Process]::Start($si)
    $o=$proc.StandardOutput.ReadToEndAsync()
    $e=$proc.StandardError.ReadToEndAsync()
    if(!$proc.WaitForExit(70000)){$proc.Kill($true);throw 'Timeout'}
    $r.decodeExit=$proc.ExitCode;$r.text=$o.GetAwaiter().GetResult().Trim()
    if($r.decodeExit -ne 0 -or $r.text -cne '立法机关采纳了第二种意见。'){throw 'Chinese audio did not match'}
    if($FromWinGet){
        $r.stage='uninstall';Save
        # A package installed from a local manifest has no community source ID yet.
        $r.folder=Split-Path (Split-Path $app) -Leaf
        $r.unregister='name'
        & winget.exe uninstall --name ImeSolo --exact --disable-interactivity --source winget *> "$root/observations/uninstall.txt"
        if($LASTEXITCODE -and (Test-Path -LiteralPath $app)){
            $r.unregister='product-code'
            & winget.exe uninstall --product-code $r.folder --disable-interactivity --source winget *>> "$root/observations/uninstall.txt"
        }
        if($LASTEXITCODE -and (Test-Path -LiteralPath $app)){
            $r.unregister='manifest'
            & winget.exe uninstall --manifest $manifest --disable-interactivity *>> "$root/observations/uninstall.txt"
        }
        $r.uninstallExit=$LASTEXITCODE
        $r.linkRemoved=!(Test-Path "$env:LOCALAPPDATA/Microsoft/WinGet/Links/imesolo.exe")
        if($r.uninstallExit -or (Test-Path -LiteralPath $app) -or !$r.linkRemoved){throw 'Uninstall failed'}
    }
    if(!$wm -or $r.validateExit -ne 0){throw 'Manifest validation failed'}
    $r.pass=$true;$r.stage='complete'
}finally{
    Save
    if($server -and !$server.HasExited){$server.Kill($true)}
    if($changed){& winget.exe settings --disable LocalManifestFiles}
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
