if($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
   $env:RUNNER_OS -ne 'Windows' -or !$state.registered -or !$state.setupPid -or $InspectInstalled){
    throw 'Fresh disposable Windows installation required'
}
$dir="${env:ProgramFiles(x86)}\iFlytek\iFlyIME\3.0.1756"
$bar=[VendorProbe]::Windows() | Where-Object { $_.process -eq 'iFlyInput' -and $_.title -eq 'StatusView' -and $_.visible }|Select-Object -First 1
$shortDict=($env:SHORT_DICT -eq '1')
if($bar -and !$shortDict){
  [VendorProbe]::Click(($bar.x+9),($bar.y+12),$true)
  Start-Sleep -Milliseconds 500
  & "$PSScriptRoot/snapshot.ps1" 'bar-menu'
  [VendorProbe]::Windows()|Where-Object visible | Format-Table|Out-Host
  if([VendorProbe]::ForegroundPid() -in @($bar.pid,$note.Id)){
    [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
  }
}
if(@([VendorProbe]::Windows() | Where-Object { $_.visible -and $_.title -match '许可|隐私|同意|授权|协议|登录|License|Privacy|Consent' }).Count){return}
# Capture only the visible, newly installed vendor UI. Never log in, confirm an
# edit, import a file, or trigger a download from the dictionaries dialog.
if($state.session -ne (Get-Process -Id $PID).SessionId -or !$env:RUNNER_TEMP){throw 'Wrong test session'}
$cfgExe=Join-Path $dir 'iFlyIMEConfig.exe'
if(!(Test-Path -LiteralPath $cfgExe)){throw 'iFlyIMEConfig missing'}
if(Get-Process iFlyIMEConfig -ErrorAction SilentlyContinue){throw 'Existing settings process left untouched'}
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SettingsProbe {
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd,uint msg,IntPtr wp,IntPtr lp);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(long xy);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr w,uint flags);
    public static bool Owns(string id,int x,int y) {
        IntPtr target=GetAncestor(WindowFromPoint(((long)y<<32)|(uint)x),2);
        return target.ToInt64()==Convert.ToInt64(id,16);
    }
    public static void Wheel(int ticks) {
        for(int i=0;i<Math.Abs(ticks);i++){
            mouse_event(0x0800,0,0,unchecked((uint)(Math.Sign(ticks)*120)),UIntPtr.Zero);
            System.Threading.Thread.Sleep(28);
        }
    }
    public static void Close(string id) {
        PostMessage(new IntPtr(Convert.ToInt64(id,16)),16,IntPtr.Zero,IntPtr.Zero);
    }
}
'@
# No notification policy is changed on a user's desktop. This script runs only
# on a fresh hosted VM. Keep screenshots clear of post-install startup toasts.
$toast='HKCU:\Software\Microsoft\Windows\CurrentVersion\PushNotifications'
if(Test-Path $toast){
    New-ItemProperty -Path $toast -Name ToastEnabled -PropertyType DWord -Value 0 -Force -ErrorAction SilentlyContinue | Out-Null
}
$frames=[Collections.Generic.List[object]]::new()
function Get-SettingsWindows {
    [VendorProbe]::Windows() | Where-Object {
        $_.visible -and $_.process -eq 'iFlyIMEConfig' -and $_.width -gt 120 -and $_.height -gt 90
    }
}
function Get-MainSettings {
    Get-SettingsWindows | Where-Object {
        [Math]::Abs($_.width/$_.height-940/580) -lt 0.06 -and $_.width -ge 920
    } | Select-Object -First 1
}
function Panel-Capture([string]$Name,[int]$Wait=450,[switch]$KeepCursor) {
    Start-Sleep -Milliseconds $Wait
    if(!$KeepCursor){$null=[SettingsProbe]::SetCursorPos(2,2)}
    Start-Sleep -Milliseconds 190
    $wins=@(Get-SettingsWindows)
    if(!$wins.Count){throw 'No vendor settings window visible'}
    $screen=[Windows.Forms.Screen]::PrimaryScreen.Bounds
    $left=[Math]::Max(0,[int](($wins.x|Measure-Object -Minimum).Minimum))
    $top=[Math]::Max(0,[int](($wins.y|Measure-Object -Minimum).Minimum))
    $right=[Math]::Min($screen.Width,[int](($wins|ForEach-Object {$_.x+$_.width}|Measure-Object -Maximum).Maximum))
    $bottom=[Math]::Min($screen.Height,[int](($wins|ForEach-Object {$_.y+$_.height}|Measure-Object -Maximum).Maximum))
    $bmp=[Drawing.Bitmap]::new(($right-$left),($bottom-$top))
    try {
        $g=[Drawing.Graphics]::FromImage($bmp)
        try {$g.CopyFromScreen($left,$top,0,0,$bmp.Size)} finally {$g.Dispose()}
        $file=Join-Path $folder "settings-$Name.png"
        $bmp.Save($file,[Drawing.Imaging.ImageFormat]::Png)
        $frames.Add([ordered]@{name=$Name;sha256=(Get-FileHash -LiteralPath $file).Hash;windows=$wins})
        Write-Host "SETTINGS $Name image=$($bmp.Width)x$($bmp.Height) windows=$($wins.Count)"
    } finally {$bmp.Dispose()}
}
function Panel-Close {
    foreach($w in @(Get-SettingsWindows | Sort-Object width)){
        $proc=Get-Process -Id $w.pid -ErrorAction SilentlyContinue
        if($proc -and $proc.Path -eq $cfgExe -and $proc.SessionId -eq $state.session){
            [SettingsProbe]::Close($w.hwnd)
            Start-Sleep -Milliseconds 240
        }
    }
    Start-Sleep -Milliseconds 320
}
function Panel-Open([int]$Index){
    Panel-Close
    $null=Start-Process -FilePath $cfgExe -ArgumentList "--select $Index" -WorkingDirectory $dir -PassThru
    $limit=[DateTime]::UtcNow.AddSeconds(7)
    do {
        Start-Sleep -Milliseconds 200
        $w=Get-MainSettings
        if($w){break}
    } while([DateTime]::UtcNow -lt $limit)
    if(!$w){throw "Unable to show settings tab $Index"}
    Start-Sleep -Milliseconds 750
    if([VendorProbe]::ForegroundPid() -ne $w.pid){throw "Settings $Index not foreground"}
    $w
}
function Panel-Point($Win,[int]$X,[int]$Y,[int]$Scroll=0){
    $px=[int]($Win.x+$X*$Win.width/940)
    $py=[int]($Win.y+$Y*$Win.height/580)
    if([VendorProbe]::ForegroundPid() -ne $Win.pid -or ![SettingsProbe]::Owns($Win.hwnd,$px,$py)){
        throw "Settings target at $px,$py is obscured"
    }
    if($Scroll){
        $null=[SettingsProbe]::SetCursorPos($px,$py)
        Start-Sleep -Milliseconds 160
        [SettingsProbe]::Wheel($Scroll)
    }else{
        [VendorProbe]::Click($px,$py,$false)
    }
}
# 3.0.1756 SettingWnd.xml is 940x580. Click only navigation, new-entry and
# category-list controls. Dialog dismissal always uses WM_CLOSE without saving.
try {
    $pages=@(0,1,3,4,6,2,5)
    if($shortDict){$pages=@(2)}
    foreach($tab in $pages){
        try {
            $w=Panel-Open $tab
            # Force the corresponding sidebar item for first-run pages and
            # previously hidden singleton instances that ignored --select.
            Panel-Point $w 85 (91+68*$tab)
            switch($tab){
                0 {Panel-Capture '01-account' 2200}
                1 {
                    Panel-Capture '02-input-correction'
                    Panel-Point $w 148 380 -5
                    Panel-Capture '03-input-status'
                    Panel-Point $w 148 380 -24
                    Panel-Capture '04-input-candidates'
                }
                2 {
                    if(!$shortDict){
                        Panel-Capture '05-dictionary'
                        Copy-Item -LiteralPath (Join-Path $folder 'settings-05-dictionary.png') -Destination (Join-Path $folder 'dictionaries.png')
                        Panel-Point $w 148 380 -24
                        Panel-Capture '06-dictionary-categories'
                        Panel-Point $w 148 380 24
                        Start-Sleep -Milliseconds 400
                        Panel-Point $w 776 106
                        Panel-Capture '07-phrase-add' 800
                        $w=Panel-Open 2
                        Panel-Point $w 85 227
                        Panel-Point $w 148 380 24
                        Start-Sleep -Milliseconds 400
                    }
                    Panel-Point $w 778 528
                    Panel-Capture '08-category-add' 2600
                    $dialog=Get-SettingsWindows | Where-Object { $_.width -eq 736 -and $_.height -eq 606 } | Select-Object -First 1
                    if($dialog -and [SettingsProbe]::Owns($dialog.hwnd,($dialog.x+173),($dialog.y+81))){
                        [VendorProbe]::Click(($dialog.x+173),($dialog.y+81),$false)
                        Panel-Capture '08b-category-menu' 300 -KeepCursor
                        $null=[SettingsProbe]::SetCursorPos(($dialog.x+84),($dialog.y+139))
                        Start-Sleep -Milliseconds 120
                        [SettingsProbe]::Wheel(-3)
                        Panel-Capture '08c-category-menu-middle' 250 -KeepCursor
                        [SettingsProbe]::Wheel(-20)
                        Panel-Capture '08d-category-menu-bottom' 250 -KeepCursor
                        # Select 理工学科 from the verified bottom of the vendor list.
                        $dropdown=Get-SettingsWindows | Where-Object {$_.width -eq 168 -and $_.height -eq 175}|Select-Object -First 1
                        if($dropdown){
                            [VendorProbe]::Click(($dropdown.x+60),($dropdown.y+16),$false)
                            Panel-Capture '08e-science' 2000
                            for($j=1;$j -le 4;$j++){
                                $null=[SettingsProbe]::SetCursorPos(($dialog.x+280),($dialog.y+339))
                                Start-Sleep -Milliseconds 130
                                [SettingsProbe]::Wheel(-6)
                                Panel-Capture "08f-science-$j" 530
                            }
                            if($env:DICT_INSTALL -eq '1' -and $state.typed -and !$InspectInstalled -and $env:RUNNER_ENVIRONMENT -eq 'github-hosted'){
                                $x=$dialog.x+646;$y=$dialog.y+557
                                if([SettingsProbe]::Owns($dialog.hwnd,$x,$y)){
                                    [VendorProbe]::Click($x,$y,$false)
                                    Panel-Capture "08g-computer" 4600
                                    [SettingsProbe]::Close($dialog.hwnd)
                                    Start-Sleep -Milliseconds 880
                                    Panel-Point $w 148 380 -24
                                    Panel-Capture "08h-installed" 1600
                                }
                            }
                        }
                    }
                }
                3 {Panel-Capture '09-keyboard'}
                4 {Panel-Capture '10-handwriting'}
                5 {
                    Panel-Capture '11-voice' 900
                    foreach($item in @(@('11a-domain',819,158),@('11b-output',819,257),@('11c-offline',439,257),@('11d-punct',439,209),@('11e-timeout',819,209),@('11f-languages',439,158))){
                        Panel-Point $w $item[1] $item[2]
                        Panel-Capture $item[0] 550 -KeepCursor
                        if([VendorProbe]::ForegroundPid() -eq $w.pid){[VendorProbe]::Key($w.pid,27)}
                        Start-Sleep -Milliseconds 220
                        if(!(Get-MainSettings) -or [VendorProbe]::ForegroundPid() -ne $w.pid){$w=Panel-Open 5}
                    }
                    $w=Panel-Open 5
                    Panel-Point $w 346 509
                    Panel-Point $w 148 380 -24
                    Panel-Capture '12-personal-voice' 1400
                    Panel-Point $w 701 147
                    Panel-Capture '12b-voice-import' 800
                    $owned=Get-SettingsWindows | Where-Object { $_.hwnd -ne $w.hwnd -and $_.pid -eq $w.pid }
                    foreach($pop in $owned){[SettingsProbe]::Close($pop.hwnd)}
                    Start-Sleep -Milliseconds 550
                    Panel-Point $w 605 147
                    Panel-Capture '13-personal-voice-add' 750
                    $w=Panel-Open 5
                    Panel-Point $w 85 431
                    Panel-Point $w 148 380 24
                    Start-Sleep -Milliseconds 400
                    Panel-Point $w 712 509
                    Panel-Point $w 148 380 -24
                    Panel-Capture '14-voice-phrases' 1300
                    Panel-Point $w 605 147
                    Panel-Capture '15-voice-phrase-add' 750
                }
                6 {Panel-Capture '16-more'}
            }
        } catch {
            Write-Warning "Settings tab $tab failed. $($_.Exception.Message) line=$($_.InvocationInfo.ScriptLineNumber)"
            & "$PSScriptRoot/snapshot.ps1" "settings-tab-$tab-failed"
        }
    }
} finally {
    Panel-Close
    [IO.File]::WriteAllText((Join-Path $folder 'settings.json'),(ConvertTo-Json -InputObject @($frames.ToArray()) -Depth 6))
}
