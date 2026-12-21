# Windows PowerShell 5 exposes the built-in .NET Framework UI Automation library.
# Work only on this test Kiro window. Never collect UI text, credentials or images.
param([int]$KiroId,[string]$Root,[string]$Alias)
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $Alias -ne 'imeqa' -or
    (Get-Process -Id $KiroId).Path -ne "$Root\Kiro\Kiro.exe"){throw 'Unexpected Kiro process'}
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
    Start-Sleep -Milliseconds 1200
    try {
        foreach($win in $auto::RootElement.FindAll($scope::Children,$owner)){
            $nodes=$win.FindAll($scope::Descendants,$controls)
            $fixture=$false; $trust=$null
            foreach($node in $nodes){
                $label=$node.Current.Name
                if($label -match '\bimeqa\b|127\.0\.0\.1'){$fixture=$true}
                if($label -match 'Sign in with|Sign in to Kiro|AWS Builder ID'){Note 'login-offered'}
                if($label -match 'host key|fingerprint'){Note 'host-key-message'}
                if($label -match 'Trust and Connect|Trust this remote host'){Note 'host-trust'}
                if($label -match 'Could not connect|Failed to connect|Unable to connect'){Note 'connection-error'}
                if($label -match '^&?Trust and Connect$' -and !$node.Current.IsOffscreen -and
                    $node.Current.ControlType -eq [Windows.Automation.ControlType]::Button){$trust=$node}
            }
            # This host was independently authenticated via OpenSSH before the
            # watcher started. Never accept account, secret or key prompts.
            if($fixture -and $trust -and !$known['trusted-test-host']) {
                $action=$trust.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)
                $action.Invoke()
                Note 'trusted-test-host'
            }
        }
    } catch {Note 'tree-changed'}
}
