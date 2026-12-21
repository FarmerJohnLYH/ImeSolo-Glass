# Disposable guest profile only. Operate the signed 3.0.1756 voice settings UI.
# Call after vendor.ps1 in the same matrix runner, before opening ImeSolo.
$ErrorActionPreference='Stop'
if(!$IsWindows -or $env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
   ![Environment]::UserInteractive -or ![Environment]::Is64BitProcess -or !('VendorProbe' -as [type])){
    throw 'Run in the prepared disposable Windows desktop only'
}
$out=(Resolve-Path observations).Path
$log=[ordered]@{stage='preflight';requested='说话过程中上屏';enabledAction=$false;persisted=$false;frames=@{};clicks=@()}
$cfg=$null
$homeDir="${env:ProgramFiles(x86)}\iFlytek\iFlyIME\3.0.1756"
$program=Join-Path $homeDir iFlyIMEConfig.exe
function Click-VoiceSetting([int]$X,[int]$Y){
    $px=$w.x+$X;$py=$w.y+$Y
    if([VendorProbe]::ForegroundPid() -ne $w.pid -or ![CloudProbe]::Owned($w.pid,$px,$py)){
        throw "Unexpected voice settings target at $X,$Y"
    }
    [VendorProbe]::Click($px,$py,$false)
    $log.clicks+=@("$X,$Y")
}
function Open-VoiceSettings {
    $script:cfg=Start-Process -FilePath $program -WorkingDirectory $homeDir -ArgumentList '--select 5' -PassThru
    Start-Sleep -Milliseconds 2400
    $script:w=[VendorProbe]::Windows()|Where-Object {
        $_.visible -and $_.process -eq 'iFlyIMEConfig' -and $_.width -eq 940 -and $_.height -eq 580
    }|Select-Object -First 1
    if(!$w -or (Get-Process -Id $w.pid).Path -ne $program){throw 'Unexpected voice settings frame'}
    $script:cfg=Get-Process -Id $w.pid
    if([VendorProbe]::ForegroundPid() -ne $w.pid){
        [CloudProbe]::RestoreSettings($w.hwnd,$w.pid)
        Start-Sleep -Milliseconds 480
    }
    Click-VoiceSetting 85 431
}
function Close-VoiceSettings {
    if($cfg -and !$cfg.HasExited){
        $null=$cfg.CloseMainWindow()
        if(!$cfg.WaitForExit(4500)){throw 'Voice settings still open'}
    }
    Start-Sleep -Milliseconds 650
}
function Save-VoiceCrop([string]$Label){
    if($Label -notlike 'dropdown*'){
        [Windows.Forms.Cursor]::Position=[Drawing.Point]::new(($w.x+211),($w.y+20))
        Start-Sleep -Milliseconds 260
    }
    if([VendorProbe]::ForegroundPid() -ne $w.pid){throw 'Voice settings lost foreground'}
    $b=[Drawing.Bitmap]::new(700,300)
    $g=[Drawing.Graphics]::FromImage($b)
    try{
        $g.CopyFromScreen(($w.x+171),($w.y+85),0,0,$b.Size)
        $path=Join-Path $out "voice-streaming-$Label.png"
        $b.Save($path,[Drawing.Imaging.ImageFormat]::Png)
        $entry=[ordered]@{sha256=(Get-FileHash -LiteralPath $path).Hash}
        $log.frames[$Label]=$entry
        if($Label -like 'dropdown*'){return}
        # Binary glyph mask for the middle three characters of 说话结束时上屏
        # on the default 96 DPI guest desktop. Avoid border/hover colour changes.
        $reference=[Convert]::FromBase64String('AAAAAwAAEAgAAwBgGAj+/31gyP8BA0RgDAgAA8T/Zwj4f0Rgvv8IQ3xjGAAIQ0RiCAAIQ0Rm/P/4f0RkjsGIR0RkgMHAD0Rg+MEgE3xgjv8YY0RggMEGgwE8AAAAAwAA')
        $bits=[byte[]]::new(96);$idx=0;$diff=0;$ink=0
        foreach($y in 165..180){foreach($x in 548..595){
            $v=[int]($b.GetPixel($x,$y).G -lt 160)
            if($v){$ink++;$bits[$idx -shr 3] = $bits[$idx -shr 3] -bor (1 -shl ($idx -band 7))}
            if($v -ne (($reference[$idx -shr 3] -shr ($idx -band 7)) -band 1)){$diff++}
            $idx++
        }}
        $entry.ink=$ink
        $entry.endLabelDistance=$diff
        $entry.mask=[Convert]::ToBase64String($bits)
    }finally{$g.Dispose();$b.Dispose()}
}
function Show-DeliveryChoices([string]$Label){
    # Screenshot origin + (650,172), the arrow of the result-mode dropdown.
    Click-VoiceSetting 821 257
    Save-VoiceCrop $Label
    $list=@([VendorProbe]::Windows() | Where-Object {
        $_.visible -and $_.pid -eq $w.pid -and $_.hwnd -ne $w.hwnd -and
        $_.x -le ($w.x+730) -and ($_.x+$_.width) -gt ($w.x+790) -and
        $_.y -ge ($w.y+257) -and $_.y -le ($w.y+285) -and
        $_.width -ge 150 -and $_.width -le 210 -and $_.height -ge 57 -and $_.height -le 96
    })
    if($list.Count -ne 1){throw 'Expected exactly one two-row result-mode dropdown'}
    $log.dropdown=[ordered]@{left=($list[0].x-$w.x);top=($list[0].y-$w.y);width=$list[0].width;height=$list[0].height}
}
try{
    $state=Get-Content "$out/vendor.json" -Raw|ConvertFrom-Json
    $log.exeSHA256=(Get-FileHash -LiteralPath $program).Hash
    if(!$state.setupPid -or !$state.typed -or !$state.registered -or $state.stage -ne 'pass' -or
       $state.signature -ne 'Valid' -or (Get-Process iFlyIMEConfig,iFlyVoice,ImeSolo -ErrorAction Ignore) -or
       $log.exeSHA256 -ne 'e8254b734036e6573f0d23a29efb38e887251adf0f3ecb6b4a9d23540b28fbfc'){
        throw 'Require fresh signed 3.0.1756 and an idle test desktop'
    }
    if(!('CloudProbe' -as [type])){Add-Type -Path "$PSScriptRoot/cloud.cs"}
    $log.stage='open'
    Open-VoiceSettings
    Save-VoiceCrop 'before'
    if($log.frames.before.endLabelDistance -gt 60){throw 'Expected original 说话结束时上屏 selection'}
    $log.stage='select'
    Show-DeliveryChoices 'dropdown'
    # Only these two rows of the verified selector can be clicked. If the first
    # was the already-selected option, explicitly choose the second instead.
    Click-VoiceSetting 746 ($log.dropdown.top+[int]($log.dropdown.height*0.25))
    Save-VoiceCrop 'first'
    if($log.frames.first.endLabelDistance -le 60){
        Show-DeliveryChoices 'dropdown-second'
        Click-VoiceSetting 746 ($log.dropdown.top+[int]($log.dropdown.height*0.75))
    }
    Save-VoiceCrop 'after'
    $after=$log.frames.after
    if($after.ink -lt 85 -or $after.ink -gt 500 -or $after.endLabelDistance -lt 110){
        throw 'Result-mode selection did not visibly change'
    }
    $log.enabledAction=$true
    $log.stage='reopen'
    Close-VoiceSettings
    Open-VoiceSettings
    Save-VoiceCrop 'reopened'
    $log.persisted=$log.frames.reopened.mask -ceq $after.mask
    if(!$log.persisted){throw 'Result-mode selection changed on reopen'}
    $log.stage='observed'
}catch{
    $log.error=$_.Exception.Message;$log.line=$_.InvocationInfo.ScriptLineNumber
    throw
}finally{
    try{Close-VoiceSettings}finally{
        $log|ConvertTo-Json -Depth 6|Set-Content "$out/voice-streaming.json" -Encoding utf8
        Write-Host "VOICE SETTINGS $($log.stage) changed=$($log.enabledAction) persisted=$($log.persisted) $($log.error)"
    }
}
