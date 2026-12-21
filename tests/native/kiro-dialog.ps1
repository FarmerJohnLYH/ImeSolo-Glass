# Observe only the dedicated Kiro test process. Emit categorical signals, never
# window text, screenshots, credentials or host fingerprints.
param([int]$KiroId,[string]$Root,[string]$Alias)
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $Alias -ne 'imeqa' -or
    (Get-Process -Id $KiroId).Path -ne "$Root\Kiro\Kiro.exe"){throw 'Unexpected Kiro process'}
# Only this newly launched process and this single locally verified host can
# receive the one-time 'Trust and Connect' click. No persistent trust setting.
$cmd=(Get-CimInstance Win32_Process -Filter "ProcessId=$KiroId").CommandLine
$config=[IO.File]::ReadAllText("$Root\config")
if(!$cmd.Contains('vscode-remote://kiro-ssh+config-696d657161/home/imeqa/fixture/') -or
   !$cmd.Contains("$Root\profile") -or $config -notmatch '(?m)^Host imeqa\s*$' -or
   $config -notmatch '(?m)^  HostName 127\.0\.0\.1\s*$' -or
   $config -notmatch '(?m)^  StrictHostKeyChecking yes\s*$'){throw 'Unexpected test host or profile'}
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$auto=[Windows.Automation.AutomationElement]
$scope=[Windows.Automation.TreeScope]
$controls=[Windows.Automation.Condition]::TrueCondition
$owner=[Windows.Automation.PropertyCondition]::new($auto::ProcessIdProperty,$KiroId)
$known=@{}
function Note($kind){
    if(!$known[$kind]){[IO.File]::AppendAllText("$Root\dialogs",$kind+[Environment]::NewLine);$known[$kind]=$true}
}
Note 'watching'
for($i=0;$i -lt 120 -and !(Test-Path "$Root\stop-ui");++$i) {
    Start-Sleep -Milliseconds 1100
    try {
        foreach($win in $auto::RootElement.FindAll($scope::Children,$owner)){
            $nodes=$win.FindAll($scope::Descendants,$controls)
            $trust=$null; $keyPrompt=$false; $hostPrompt=$false
            foreach($node in $nodes){
                $item=$node.Current
                $label=([string]$item.Name).Trim()
                if($label -match '\bimeqa\b|127\.0\.0\.1'){Note 'fixture-name'}
                if($label -match 'Sign in with|Sign in to Kiro|AWS Builder ID'){Note 'login-offered'}
                if($label -match 'host key|fingerprint'){$keyPrompt=$true;Note 'host-key-message'}
                if($label -match 'Trust.+Connect|Trust this remote host'){$hostPrompt=$true;Note 'host-trust'}
                if($label -match 'Could not connect|Failed to connect|Unable to connect'){Note 'connection-error'}
                if($item.ControlType -ne [Windows.Automation.ControlType]::Button){continue}
                $caption=($label -replace '\s+&{1,2}\s+',' and ' -replace '&','' -replace '\s+',' ').Trim()
                if($caption -match 'Trust|Connect'){Note 'connection-button'}
                if($caption -match '^Trust and Connect\b'){
                    Note 'trust-button'
                    if($item.IsOffscreen){Note 'trust-offscreen';continue}
                    if(!$item.IsEnabled){Note 'trust-disabled';continue}
                    $trust=$node
                }
            }
            if($hostPrompt -and !$keyPrompt -and $null -ne $trust -and !$known['trusted-test-host']) {
                $action=$trust.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)
                $action.Invoke()
                Note 'trusted-test-host'
            }
        }
    } catch {Note 'tree-changed'}
}
