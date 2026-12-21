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
if($cmd -notmatch '/home/imeqa/fixture/([a-f0-9]{32}\.txt)'){throw 'Unexpected fixture name'}
$leaf=$Matches[1]
$before=& "$env:WINDIR\System32\OpenSSH\ssh.exe" -nT -F "$Root\config" -o StrictHostKeyChecking=yes imeqa "base64 -w0 /home/imeqa/fixture/$leaf"
if($LASTEXITCODE -or $before -cne 'QUI='){throw 'Host or document changed'}
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes,System.Windows.Forms
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class KiroDialog {
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h,out int pid);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr w);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr w);
    [DllImport("user32.dll")] static extern bool IsWindowEnabled(IntPtr w);
    public static string ActivateTest(int id,int handle) {
        int pid;
        var w=new IntPtr(handle);
        if(handle==0 || GetWindowThreadProcessId(w,out pid)==0 || pid!=id)return "other-process";
        if(!IsWindowVisible(w))return "not-visible";
        if(!IsWindowEnabled(w))return "owner-disabled";
        var fg=GetForegroundWindow();
        if(GetWindowThreadProcessId(fg,out pid)!=0 && pid==id && fg!=w)return "other-kiro-window";
        return SetForegroundWindow(w)?"activated-fixture":"activation-denied";
    }
    public static IntPtr ActiveModal(int id) {
        var w=GetForegroundWindow();int owner;
        if(w!=IntPtr.Zero && GetWindowThreadProcessId(w,out owner)!=0 && owner==id &&
            IsWindowEnabled(w)&&IsWindowVisible(w))return w;
        return IntPtr.Zero;
    }
    public static bool Front(int id,int handle) {
        IntPtr w=GetForegroundWindow();int owner;
        return w!=IntPtr.Zero && w==(IntPtr)handle && GetWindowThreadProcessId(w,out owner)!=0 && owner==id;
    }
}
'@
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
        # A modal dialog is often a descendant of the disabled workbench.
        # Inspect the actual foreground HWND separately. Never enable its owner.
        $windows=@()
        $modal=[KiroDialog]::ActiveModal($KiroId)
        if($modal -ne [IntPtr]::Zero){
            $active=$auto::FromHandle($modal)
            $windows+=@($active)
            Note 'kiro-front'
        }
        foreach($rootWindow in $auto::RootElement.FindAll($scope::Children,$owner)){
            if($rootWindow.Current.NativeWindowHandle -ne $modal.ToInt64()){$windows+=@($rootWindow)}
        }
        foreach($win in $windows){
            $nodes=$win.FindAll($scope::Descendants,$controls)
            $trust=$null; $keyPrompt=$false; $hostPrompt=$false; $fixture=$false; $blocked=$false
            foreach($node in $nodes){
                $item=$node.Current
                $label=([string]$item.Name).Trim()
                if($label -match '\bimeqa\b|127\.0\.0\.1'){$fixture=$true;Note 'fixture-name'}
                if($label -match 'Sign in with|Sign in to Kiro|^Sign in$|AWS Builder ID|By signing in'){$blocked=$true; Note 'login-offered'}
                if($label -match 'host key|fingerprint'){$keyPrompt=$true;Note 'host-key-message'}
                if($label -match 'Trust.+Connect|Trust this remote host|Do you trust the remote host'){$hostPrompt=$true;Note 'host-trust'}
                if($label -match 'Could not connect|Failed to connect|Unable to connect'){Note 'connection-error'}
                if($label -match 'Always trust this remote host' -and $item.ControlType -eq [Windows.Automation.ControlType]::CheckBox){
                    $toggle=$node.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)
                    if($toggle.Current.ToggleState -ne [Windows.Automation.ToggleState]::Off){$blocked=$true;Note 'persist-blocked'}
                }
                if($label -match '^Trust and Connect$' -and $item.IsEnabled -and !$item.IsOffscreen){
                    Note 'trust-label'
                    if($node.GetCurrentPropertyValue($auto::IsInvokePatternAvailableProperty)){$trust=$node}
                }
                if($label -match 'kernel|glibc|GLIBCXX|prerequisites|unsupported OS'){Note 'remote-requirements'}
                if($label -match 'download|Failed to fetch|Unable to fetch|network error|certificate'){Note 'remote-download'}
                if($label -match 'Could not install|Failed to install|install script'){Note 'server-install'}
                if($label -match 'Timed out|timeout'){Note 'remote-timeout'}
                if($label -match 'Failed to start|server exited|server closed'){Note 'server-start'}
                if($label -match 'denied|not authorized|authentication failed'){Note 'permission-error'}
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
            if($hostPrompt -and $fixture -and !$keyPrompt -and !$blocked -and !$known['trust-attempt']){
                $hwnd=$win.Current.NativeWindowHandle
                if($hwnd -eq $modal.ToInt64()){Note 'trust-modal'}
                if(![KiroDialog]::Front($KiroId,$hwnd)){
                    Note 'trust-not-front'
                    if(!$known['tried-activate']){
                        Note 'tried-activate'
                        $state=[KiroDialog]::ActivateTest($KiroId,$hwnd)
                        Note $state
                        if($state -eq 'activation-denied'){
                            $null=(New-Object -ComObject WScript.Shell).AppActivate([int]$KiroId)
                        }
                    }
                    continue
                }
                if((Get-Process -Id $KiroId).Path -ne "$Root\Kiro\Kiro.exe"){throw 'Wrong foreground executable'}
                # The native dialog sometimes exposes text but no Button to UIA.
                # Send at most one Enter while the pinned host prompt is foreground.
                Note 'trust-attempt'
                if($null -ne $trust){
                    $action=$trust.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)
                    $action.Invoke()
                    Note 'trusted-test-host'
                }elseif([KiroDialog]::Front($KiroId,$hwnd)){
                    [Windows.Forms.SendKeys]::SendWait('{ENTER}')
                    Note 'trust-enter'
                }
            }
        }
    } catch {Note 'tree-changed'}
}
