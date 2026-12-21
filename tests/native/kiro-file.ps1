# Preserve every transient startup focus fault as a failed assertion. Continue
# collecting evidence only if the test editor is back in focus before playback.
function Protect-KiroCapture([string]$Source) {
    $observer=@'
        if(failure!=null && phase!="start")throw new Exception(failure);
    }
    public string startupFault;
    public bool stockSeen,offline;
    void BeforeAudio(){
        startupFault=failure;
        if(failure!=null){trace.Add("startup fault: "+failure); failure=null;}
        Stage("play"); Observe(); // fail immediately if focus has not recovered
        stockSeen=StockRunning();
    }
    static bool StockRunning(){
        foreach(var p in Process.GetProcessesByName("iFlyVoice")){
            using(p)if(p.SessionId==Process.GetCurrentProcess().SessionId)return true;
        }
        return false;
'@
    $source=$Source.Replace('        if(failure!=null)throw new Exception(failure);',$observer)
    $source=$source.Replace('readonly bool review = Environment.GetEnvironmentVariable("RUNNER_ENVIRONMENT")=="github-hosted";','readonly bool review = false;')
    $source=$source.Replace('if(checkOrb||IsWindowVisible(tray))Capture("04-stop");','// Never capture account screens.')
    if(!$source.Contains('readonly bool review = false;') -or !$source.Contains('void BeforeAudio()') -or $source.Contains('Capture("04-stop");')){
        throw 'Unexpected desktop capture adapter layout'
    }
    return $source
}

# Reuse the WinEvent, keyboard, tray and WinMM measurements; sample disk via
# the isolated WSL share and verify it independently over OpenSSH afterwards.
function Invoke-KiroFile($editor,$name,$app,$wav,$file,[switch]$Offline) {
    $result=[ordered]@{pass=$false;actual='';target='Kiro Remote SSH editor'}
    if($Offline){$result.target='Kiro UNC editor (control)'}
    $desk=$null
    try {
        if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or ![Environment]::UserInteractive -or
           [IO.File]::ReadAllText($file) -cne 'AB'){throw 'Wrong editor fixture'}
        $src=Get-Content -Raw "$PSScriptRoot/Desktop.cs"
        $a=$src.IndexOf('        Stage("position");Chord(')
        $b=$src.IndexOf('        Stage("pass");',$a)
        if($a -lt 0 -or $b -lt $a){throw 'Unexpected desktop verifier layout'}
        $prefix=$src.Substring(0,$a).Replace('class DictationDesktop','class KiroFileDesktop')
        $prefix=Protect-KiroCapture $prefix
        $source=$prefix+@'
        Stage("position"); Chord(0x11,0x24,25); Chord(0,0x27,25); Delay(320);
        Check(Text()=="AB","document changed before speech");
        Stage("start"); Chord(0xa4,0x71,120); started=true;
        Delay(1700);
        BeforeAudio(); long at=clock.ElapsedMilliseconds;
        MM(waveOutWrite(outputHandle,header,hdrSize),"waveOutWrite");
        string seen="AB";
        do {
            Delay(35);
            long elapsed=clock.ElapsedMilliseconds-at;
            string now=Text();
            if(now.Length>2 && now!=seen){
                trace.Add(clock.ElapsedMilliseconds+" autosave "+now);
                seen=now;
                if(firstWriteMs<0)firstWriteMs=elapsed;
                if(now.StartsWith("A")&&now.EndsWith("B")&&elapsed<audioMs){
                    var prefix=Words(now.Substring(1,now.Length-2));
                    if(prefix.Length>0&&prefix.Length<Words(expected).Length&&Words(expected).StartsWith(prefix))beforeStop=true;
                }
            }
            Check(elapsed<audioMs+5000,"VB-CABLE playback stalled");
        } while((((WaveHeader)Marshal.PtrToStructure(header,typeof(WaveHeader))).flags&1)==0);
        stockSeen|=StockRunning();
        Delay(1800); Stage("stop"); stopMs=clock.ElapsedMilliseconds-at;
        Chord(0xa4,0x71,120); stopped=true;
        Stage("final");
        for(int i=0;i<240 && Words(Text())!="A"+Words(expected)+"B";i++)Delay(40);
        Delay(650); Chord(0x11,0x53,30); Delay(500);
        var saved=File.ReadAllText(doc);
        trace.Add(clock.ElapsedMilliseconds+" saved "+saved);
        exact=saved=="A"+expected+"B";
        Check(Words(saved)=="A"+Words(expected)+"B","different text or insertion point");
        Stage("marker"); Chord(0,0x37,25); Delay(160); Chord(0x11,0x53,25); Delay(600);
        caret=File.ReadAllText(doc)==saved.Insert(saved.Length-1,"7");
        Check(caret,"marker not between speech and B");
        Check(beforeStop,"missing live Mandarin prefix");
        Check(startupFault==null,startupFault);
        Check(foregroundEvents==0&&focusEvents==0,"focus or foreground event");
        Check(stockSeen!=offline,"wrong speech engine process");
        Stage("pass");
    }
    static string Words(string s){
        return System.Text.RegularExpressions.Regex.Replace(s,@"[\p{P}\p{Zs}]","");
'@
        $source+="`n"+$src.Substring($b+'        Stage("pass");'.Length)
        Add-Type -TypeDefinition $source
        $desk=[KiroFileDesktop]::new()
        $desk.offline=[bool]$Offline
        $desk.checkOrb=$true
        $desk.OpenAudio()
        if(![KiroFileDesktop]::ForegroundIs($editor,$name)){throw 'Remote editor no longer active'}
        $desk.Run($file,$wav,2,('立法机关采纳了第二种意见。'*2),$app.Id)
        $result.pass=$true
    } catch { $result.error=$_.Exception.GetBaseException().Message }
    finally {
        if($desk){$result.observations=$desk;$desk.Dispose()}
        if([IO.File]::Exists($file)){$result.actual=[IO.File]::ReadAllText($file)}
    }
    return [pscustomobject]$result
}
