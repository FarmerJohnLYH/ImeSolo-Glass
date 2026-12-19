# Called after vendor.ps1 and VB-CABLE setup on a disposable Windows desktop.
param([string]$PortableDir="$pwd\pack\ImeSolo",[string]$Wav="$pwd\speech.wav",
      [string]$Expected='立法机关采纳了第二种意见。',[string]$Reports="$pwd\observations",
      [switch]$FirefoxOnly)
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:USE_VENDOR -ne '1' -or $env:CHECK_ORB -ne '1' -or !('VendorProbe' -as [type])){throw 'Fresh VM with installed vendor and orb checks required'}
$null=New-Item -ItemType Directory -Path $Reports -Force
$webBrowsers=@{
    Chrome="$env:ProgramFiles\Google\Chrome\Application\chrome.exe"
    Edge="${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe"
    Firefox="$env:ProgramFiles\Mozilla Firefox\firefox.exe"
}
$webCases=[ordered]@{Input='Edge';Editable='Chrome';Rich='Edge';Frame='Chrome';CodeMirror='Chrome'}
if($FirefoxOnly -or $env:FIREFOX_ONLY -eq '1'){
    $FirefoxOnly=$true
    $webCases=[ordered]@{}
    if(!(Test-Path -LiteralPath $webBrowsers.Firefox)){throw 'Firefox is required for the requested run'}
}
if(Test-Path -LiteralPath $webBrowsers.Firefox){$webCases.Add('FirefoxInput','Firefox')}
else{Write-Host 'RESULT FirefoxInput SKIP missing Firefox'}
foreach($surfaceName in $webCases.Keys){
    $engine=$webCases[$surfaceName]
    $kind=$surfaceName -replace '^Firefox',''
    $name="Web-$engine-$kind"
    $reportFile=Join-Path $Reports "$name.json"
    try{
        & "$PSScriptRoot/webedit.ps1" -EditorExe $webBrowsers[$engine] -Surface $kind -PortableDir $PortableDir -Wav $Wav -Expected $Expected -Report $reportFile
        Write-Host "RESULT $name PASS"
    }catch{
        Write-Warning "RESULT $name FAIL $($_.Exception.Message) $($_.ScriptStackTrace)"
        if($FirefoxOnly){throw}
    }
}
