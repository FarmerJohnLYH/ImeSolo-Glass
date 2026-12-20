# Official 3.0.1756 setup, guest only. Run instead of vendor.ps1 on a fresh Windows job.
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:GITHUB_ACTIONS -ne 'true' -or
    !$env:RUNNER_TEMP -or ![Environment]::UserInteractive -or (Test-Path observations/vendor.json)){
    throw 'Needs an unused hosted Windows desktop'
}
$env:USE_VENDOR='1'
$env:SKIP_RESTORE='1'
. "$PSScriptRoot/vendor.ps1" -WaitSeconds 65
if(!$state.typed -or !$state.tipVerified -or $state.stage -ne 'pass' -or !$state.registered -or !$state.setupPid -or
   $state.signature -ne 'Valid' -or !$note -or $InspectInstalled -or (Get-Process iFlyIMEConfig -ErrorAction Ignore)){
    throw 'Missing clean, signed vendor install and temporary test editor'
}
$cfg=Join-Path $vendorHome 'iFlyIMEConfig.exe'
$record=[ordered]@{setup=$state.sha256;profile=$state.active;steps=@();issues=@();input=@();frames=@{}}
$path=Join-Path $folder 'lex.json'
function Save-Lex { [IO.File]::WriteAllText($path,($record | ConvertTo-Json -Depth 8)) }
function Record-Issue($failure) {
    $message="$($failure.Exception.Message) line=$($failure.InvocationInfo.ScriptLineNumber)"
    Write-Warning "LEX $message"
    $record.issues+=@($message)
    Save-Lex
}
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class LexProbe {
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(long xy);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr w,uint flags);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr hwnd,uint msg,IntPtr wp,IntPtr lp);
    public static bool Owns(string id,int x,int y) {
        return GetAncestor(WindowFromPoint(((long)y<<32)|(uint)x),2).ToInt64()==Convert.ToInt64(id,16);
    }
    public static void Wheel(int num) {
        for(int i=0;i<Math.Abs(num);++i){ mouse_event(0x800,0,0,unchecked((uint)(Math.Sign(num)*120)),UIntPtr.Zero); System.Threading.Thread.Sleep(36); }
    }
    public static void Close(string id) { PostMessage(new IntPtr(Convert.ToInt64(id,16)),16,IntPtr.Zero,IntPtr.Zero); }
}
'@
function Panels {
    [VendorProbe]::Windows()|Where-Object { $_.visible -and $_.process -eq 'iFlyIMEConfig' -and
        (Get-Process -Id $_.pid -ErrorAction Ignore).Path -eq $cfg }
}
function Stop-Panels {
    foreach($w in @(Panels|Sort-Object width)){
        [LexProbe]::Close($w.hwnd)
        Start-Sleep -Milliseconds 350
    }
    Start-Sleep -Milliseconds 450
}
function Find-Panel([int]$width,[int]$height){
    for($i=0;$i -lt 28;$i++){
        $w=Panels|Where-Object {$_.width -eq $width -and $_.height -eq $height}|Select-Object -First 1
        if($w -and [VendorProbe]::ForegroundPid() -eq $w.pid){return $w}
        Start-Sleep -Milliseconds 210
    }
    throw "Expected vendor panel ${width}x$height"
}
function Act($w,[int]$x,[int]$y,[int]$wheel=0){
    $px=$w.x+$x; $py=$w.y+$y
    if($x -lt 1 -or $x -ge $w.width -or $y -lt 1 -or $y -ge $w.height -or
        [VendorProbe]::ForegroundPid() -ne $w.pid -or ![LexProbe]::Owns($w.hwnd,$px,$py)){
        throw "Unexpected target at $x,$y"
    }
    if(!$wheel){[VendorProbe]::Click($px,$py,$false)}
    else{
        $null=[LexProbe]::SetCursorPos($px,$py)
        Start-Sleep -Milliseconds 175
        [LexProbe]::Wheel($wheel)
        Start-Sleep -Milliseconds 550
    }
}
function Open-Panel([ValidateSet(1,2)][int]$index){
    Stop-Panels
    $null=Start-Process $cfg -WorkingDirectory $vendorHome -ArgumentList "--select $index" -PassThru
    $w=Find-Panel 940 580
    Start-Sleep -Milliseconds 750
    Act $w 85 (91+68*$index)
    Act $w 148 380 18
    return $w
}
function Read-Pixels($w){
    if([VendorProbe]::ForegroundPid() -ne $w.pid){throw 'Inactive panel'}
    $x=[Math]::Max(0,$w.x)
    $y=[Math]::Max(0,$w.y)
    $screen=[Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp=[Drawing.Bitmap]::new(([Math]::Min($screen.Right,$w.x+$w.width)-$x),([Math]::Min($screen.Bottom,$w.y+$w.height)-$y))
    $g=[Drawing.Graphics]::FromImage($bmp)
    try{$g.CopyFromScreen($x,$y,0,0,$bmp.Size)}finally{$g.Dispose()}
    return $bmp
}
function Shot($w,[string]$label){
    if($label -ne 'categories' -and $label -notlike 'menu-open-*'){$null=[LexProbe]::SetCursorPos(3,3)}
    Start-Sleep -Milliseconds 260
    $bmp=Read-Pixels $w
    try{
        $file=Join-Path $folder "lex-$label.png"
        $bmp.Save($file,[Drawing.Imaging.ImageFormat]::Png)
        $record.frames[$label]=(Get-FileHash $file).Hash
    }finally{$bmp.Dispose()}
    Save-Lex
}
function Type-Code([string]$stage,[string]$code,[string]$expect,[ValidateSet(32,50)][int]$select=32) {
    $n=[VendorProbe]::Windows()|Where-Object { $_.pid -eq $note.Id -and $_.visible -and $_.cls -eq 'Notepad'}|Select-Object -First 1
    if(!$n -or (Get-Process -Id $n.pid).Path -ne "$env:windir\System32\notepad.exe"){throw 'Missing temporary editor'}
    if([VendorProbe]::ForegroundPid() -ne $n.pid){[VendorProbe]::Click(($n.x+82),($n.y+180),$false)}
    if([VendorProbe]::ForegroundPid() -ne $n.pid -or [VendorProbe]::Active() -ne $state.active){throw 'Different IME or document'}
    [Windows.Forms.SendKeys]::SendWait('^a{BACKSPACE}')
    Start-Sleep -Milliseconds 180
    if([VendorProbe]::ReadNote($n.pid) -ne ''){throw 'Test line did not clear'}
    foreach($k in $code.ToUpperInvariant().ToCharArray()){[VendorProbe]::Key($n.pid,[byte]$k)}
    Shot $n "$stage-$code-candidates"
    [VendorProbe]::Key($n.pid,[byte]$select)
    Start-Sleep -Milliseconds 300
    $text=[VendorProbe]::ReadNote($n.pid)
    if($text -eq '(edit timeout)'){throw "Edit timed out $stage $code"}
    Shot $n "$stage-$code-commit"
    $record.input+=@([ordered]@{stage=$stage;code=$code;key=$select;expected=$expect;actual=$text;match=($text -ceq $expect)})
    Write-Host "LEX $stage $code result=$text"
    Save-Lex
    [VendorProbe]::Key($n.pid,27)
    return $text
}
function Check-Option($w,[int]$x,[int]$y){
    $bmp=Read-Pixels $w
    try{
        $p=$bmp.GetPixel($x-5,$y-5)
        if($p.B -gt 230 -and $p.R -lt 130 -and $p.G -lt 180){return $true}
        if($p.B -gt 230 -and $p.R -gt 235 -and $p.G -gt 235){return $false}
        throw "Unknown setting $x $y"
    }finally{$bmp.Dispose()}
}
function Set-Option($w,[int]$x,[int]$y,[bool]$on){
    if((Check-Option $w $x $y) -ne $on){Act $w $x $y}
    if((Check-Option $w $x $y) -ne $on){throw "Option $x $y did not change to $on"}
}
function Check-Computer($w,[int]$x,[int]$y){
    # Binary glyph masks from the unmodified 3.0.1756 computer category and count.
    $bmp=Read-Pixels $w
    try{
        $bits='AAAAAAAAAAAAAAAAABBggMEAAQAGDPj7I/yAgYGNBoQYIDAYGfEXAwAG/H8QYgDAgAEMQwze//P/4YgBAgMGMDwxQGDA/0ctBggMGMAsxACBAf+fxJggMADBgBgTJAb//xFhg8YABAMybDgYwGBAAgcDAwYMaAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAICHf/yAYAYwBnAYBgwDJAwDhgAQzIBBAAh+wOADBDMwAAPCMBgAA2EQBICBMAgDwEAYhgFgIJzDQBgQeCDgBwgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=='
        $mask=[Convert]::FromBase64String($bits)
        $i=0;$different=0
        foreach($part in @(@($x,53),@(($x+278),39))){
            for($j=0;$j -lt 22;$j++){for($k=0;$k -lt $part[1];$k++){
                $here=[int]($bmp.GetPixel(($part[0]+$k),($y+$j)).G -lt 165)
                if($here -ne (($mask[$i -shr 3] -shr ($i -band 7)) -band 1)){$different++}
                $i++
            }}
        }
        Write-Host "LEX computer/category label mismatch: $different/$i"
        return ($different -le 65)
    } finally{$bmp.Dispose()}
}
function Computer {
    $terms=[ordered]@{huanchongqu='缓冲区';erchashu='二叉树';xianchengchi='线程池';siyouhanshu='私有函数';gongxiangneicun='共享内存';bianyiyuanli='编译原理';zuiduanlujing='最短路径';duoxiancheng='多线程';diguixiajiang='递归下降';banjiaqi='半加器';sanliebiao='散列表';zhenzhongji='帧中继';duolufuyongqi='多路复用器';chongruchengxu='重入程序';zhilingliushuixian='指令流水线';huijiluxian='汇集路线'}
    foreach($term in $terms.Keys){$null=Type-Code 'base' $term $terms[$term]}
    # The category service can take much longer than opening the window.
    # Only open the selector once the top border of its list and text load.
    $w=Open-Panel 1
    Set-Option $w 201 158 $true
    Shot $w 'catalog-online'
    $menu=$null
    for($i=1;$i -le 3;$i++){
        $w=Open-Panel 2
        Act $w 778 528
        $dlg=Find-Panel 736 606
        $ready=$false
        for($wait=0;$wait -lt 32;$wait++){
            Start-Sleep -Milliseconds 850
            $bmp=Read-Pixels $dlg
            try{
                $ink=0
                foreach($row in 70..91){foreach($col in 34..94){
                    if($bmp.GetPixel($col,$row).G -lt 160){$ink++}
                }}
                $ready=$ink -gt 35 -and $bmp.GetPixel(180,67).G -lt 215
            }finally{$bmp.Dispose()}
            if($ready){break}
        }
        Shot $dlg "catalog-$i"
        if(!$ready){continue}
        Act $dlg 173 81
        Shot $dlg "menu-open-$i"
        $menu=Panels|Where-Object {$_.pid -eq $dlg.pid -and $_.width -eq 168 -and $_.height -eq 175}|Select-Object -First 1
        if($menu){break}
    }
    if(!$ready){throw 'Category service list did not load after three attempts'}
    if(!$menu){throw 'Missing 168x175 category popup after retries'}
    Act $menu 59 44 -3
    Act $menu 59 44 -20
    Shot $menu 'categories'
    Act $menu 60 16
    Start-Sleep -Milliseconds 2400
    $found=$false
    foreach($i in 1..8){
        Act $dlg 280 339 -6
        Shot $dlg "category-page-$i"
        $found=Check-Computer $dlg 49 549
        if($found){break}
    }
    Shot $dlg 'category-before'
    if(!$found){throw 'Expected 计算机 8751 row missing, no download attempted'}
    Act $dlg 646 557
    Start-Sleep -Seconds 5
    Shot $dlg 'category-downloaded'
    [LexProbe]::Close($dlg.hwnd)
    Start-Sleep -Milliseconds 900
    Act $w 148 380 -24
    Shot $w 'category-installed'
    $record.downloadList=Check-Computer $w 211 243
    $w=Open-Panel 2
    Act $w 148 380 -24
    Shot $w 'category-reopened'
    $record.persisted=Check-Computer $w 211 243
    $w=Open-Panel 1
    Set-Option $w 201 158 $false
    Shot $w 'post-controlled'
    Stop-Panels
    foreach($term in $terms.Keys){$null=Type-Code 'installed' $term $terms[$term]}
    # The downloaded lexicon may contribute a second candidate without
    # changing the first. Select with the number row, never the clipboard.
    foreach($term in 'banjiaqi','zhenzhongji'){$null=Type-Code 'second' $term $terms[$term] 50}
}
function Test-Shortcut($dlg){
    $bmp=Read-Pixels $dlg
    try{
        $ink=0
        foreach($row in 107..128){foreach($col in 27..110){
            if($bmp.GetPixel($col,$row).G -lt 178){$ink++}
        }}
        return $ink -gt 30
    }finally{$bmp.Dispose()}
}
function Personal {
    $code='qzlex'
    $phrase='凝露听写验收七三'
    $baseline=Type-Code 'initial' $code $phrase
    if($baseline -eq $phrase){throw 'Initial custom phrase not unique'}
    $w=Open-Panel 2
    Shot $w 'phrase-before'
    Act $w 776 106
    $dlg=Find-Panel 736 369
    Act $dlg 168 117
    # The initial keystrokes are pinyin composition on a live Chinese
    # keyboard, not text in the shortcut field. Enter commits raw pinyin.
    foreach($key in $code.ToUpperInvariant().ToCharArray()){[VendorProbe]::Key($dlg.pid,[byte]$key)}
    Shot $w 'phrase-pinyin'
    [VendorProbe]::Key($dlg.pid,13)
    Start-Sleep -Milliseconds 360
    Act $dlg 167 225
    Set-Clipboard $phrase
    [Windows.Forms.SendKeys]::SendWait('^v')
    Shot $dlg 'phrase-entry'
    if(!(Test-Shortcut $dlg)){
        # Retry with US keyboard only on the settings dialog, then restore TSF.
        Act $dlg 168 117
        try{
            if(![VendorProbe]::SelectLayout('00000409',$dlg.pid)){throw 'Cannot switch input layout'}
            Start-Sleep -Milliseconds 650
            [Windows.Forms.SendKeys]::SendWait('^a{BACKSPACE}')
            foreach($key in $code.ToUpperInvariant().ToCharArray()){[VendorProbe]::Key($dlg.pid,[byte]$key)}
            Act $dlg 167 225
            Shot $dlg 'phrase-entry-retry'
        }finally{
            $null=[VendorProbe]::Activate($tip.clsid,$tip.profile)
            Start-Sleep -Milliseconds 750
        }
        if(!(Test-Shortcut $dlg)){throw 'Empty shortcut after pinyin and direct entry'}
    }
    Act $dlg 457 327
    Start-Sleep -Milliseconds 500
    Shot $w 'phrase-added'
    Stop-Panels
    $initial=Type-Code 'added' $code $phrase
    $record.expansion=($initial -ceq $phrase)
    $w=Open-Panel 2
    Shot $w 'phrase-reopened'
    if(!$record.expansion){throw 'First candidate is not the new custom phrase'}
    # Locate the rightmost action in the sole row of this fresh guest profile.
    $null=[LexProbe]::SetCursorPos(($w.x+795),($w.y+222))
    Start-Sleep -Milliseconds 350
    $bmp=Read-Pixels $w
    try{
        $cols=@(foreach($column in 755..856){
            for($row=205;$row -le 238;$row++){if($bmp.GetPixel($column,$row).G -lt 173){$column;break}}
        })
        if($cols.Count -lt 10){throw 'No delete icon on synthetic phrase'}
        $x=$cols[-1]-7
    }finally{$bmp.Dispose()}
    $record.deleteX=$x
    Act $w $x 222
    Shot $w 'phrase-remove'
    $p=Panels|Where-Object { $_.width -lt 690 -and $_.height -gt 95 } | Select-Object -First 1
    if($p){
        Shot $p 'phrase-remove-dialog'
        # Removal confirmation may appear on this version. Accept only a
        # primary blue action on the left, never any unrelated window.
        $bmp=Read-Pixels $p
        try{
            $target=$null
            for($yy=$p.height-20;$yy -ge $p.height-63;$yy--){
                for($xx=45;$xx -lt $p.width/2-15;$xx+=5){
                    $px=$bmp.GetPixel($xx,$yy)
                    if($px.B -gt 230 -and $px.G -lt 158 -and $px.R -lt 140){$target=@($xx,$yy);break}
                }
                if($target){break}
            }
        }finally{$bmp.Dispose()}
        if($target){Act $p $target[0] $target[1]}
    }
    Shot $w 'phrase-after'
    Stop-Panels
    $removed=Type-Code 'removed' $code $phrase
    $record.removed=($removed -cne $phrase -and $removed -ne '')
}
function Correction([bool]$on) {
    $tag=if($on){'on'}else{'off'}
    $w=Open-Panel 1
    Set-Option $w 201 158 $false
    Set-Option $w 569 208 $on
    Shot $w "correction-$tag"
    Stop-Panels
    $tests=[ordered]@{niaho='你好';zhognguo='中国';womne='我们';shenem='什么';daija='大家';jitaian='今天';zhognxin='中心';zhognwen='中文';zhongugo='中国';beijign='北京';pignguo='苹果';gognsi='公司';wagnluo='网络';pnegyou='朋友';sahnghai='上海';tiqani='天气';zhongguorne='中国人';hsurufa='输入法'}
    foreach($term in $tests.Keys){$null=Type-Code $tag $term $tests[$term]}
}
try{
    $w=Open-Panel 1
    Shot $w 'original'
    $record.cloudOriginal=Check-Option $w 201 158
    $record.correctionOriginal=Check-Option $w 569 208
    Set-Option $w 201 158 $false
    Set-Option $w 569 208 $false
    Shot $w 'controlled'
    Stop-Panels
    foreach($task in 'Personal','Computer','Correction'){
        try{
            $record.steps+=@($task)
            if($task -eq 'Correction'){Correction $false; Correction $true}
            else{& $task}
        } catch { Record-Issue $_ }
        finally { Stop-Panels; Save-Lex }
    }
} catch { Record-Issue $_ }
finally{
    if($record.Contains('cloudOriginal') -and $record.Contains('correctionOriginal')){
        try{
            $w=Open-Panel 1
            Set-Option $w 201 158 $record.cloudOriginal
            Set-Option $w 569 208 $record.correctionOriginal
            Shot $w 'restored'
            $record.optionsRestored=$true
        } catch { Record-Issue $_ }
    }
    Stop-Panels
    Save-Lex
}
