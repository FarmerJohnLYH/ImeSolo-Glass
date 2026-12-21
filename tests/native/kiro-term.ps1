# Only run after the disposable Linux SSH terminal has executed
# stty -icanon min 1 time 0 && exec cat > terminal.txt
# Never send Enter, a shell command or the expected text to the terminal.
function Invoke-KiroTerminal($desk,$editor,$name,$app,$wav,$file) {
    $ErrorActionPreference='Stop'
    $r=[ordered]@{pass=$false; error=$null; actual=''; target='Kiro integrated terminal'; observations=$null}
    $probe=$null
    try {
        if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:OS -ne 'Windows_NT' -or
            ![Environment]::UserInteractive -or !$name -or !$app -or $app.HasExited -or
            [IO.Path]::GetFileName($editor) -ne 'Kiro.exe' -or $app.ProcessName -ne 'ImeSolo') {
            throw 'Expected disposable Kiro desktop and ImeSolo'
        }
        if ([IO.Path]::GetFileName($file) -ne 'terminal.txt' -or
            ![IO.File]::Exists($file) -or [IO.File]::ReadAllBytes($file).Length -ne 0) {
            throw 'The fresh terminal sink is not ready'
        }
        $r.audioSHA256=(Get-FileHash -LiteralPath $wav).Hash
        if ($r.audioSHA256 -ne 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912') {
            throw 'Unexpected Mandarin audio fixture'
        }
        # Never re-use a prior run's WinEvent hooks, audio buffers or counters.
        # Adapt only the document-specific section of Desktop.cs. A raw terminal
        # stream has no file editor to position or save, nor a fixed iFly HUD.
        if (!('KiroTerminalDesktop' -as [type])) {
            $src=Get-Content -Raw "$PSScriptRoot/Desktop.cs"
            $a=$src.IndexOf('        Stage("position");Chord(')
            $b=$src.IndexOf('        Stage("pass");',$a)
            if ($a -lt 0 -or $b -lt $a) {throw 'Unexpected desktop verifier layout'}
            $source=$src.Substring(0,$a).Replace('class DictationDesktop','class KiroTerminalDesktop')
            $source=$source.Replace('public void Run(string filename,','public void Run(string windowTag,string filename,')
            $source=$source.Replace('title=Path.GetFileName(filename);','title=windowTag;')
            # Disable capture at the source, including any implicit chord samples.
            $source=$source.Replace('readonly bool review = Environment.GetEnvironmentVariable("RUNNER_ENVIRONMENT")=="github-hosted";','readonly bool review = false;')
            if(!$source.Contains('readonly bool review = false;')){throw 'Expected screen capture to be disabled'}
            $source+=@'
        Stage("position");
        Check(File.ReadAllText(doc)=="","stale terminal output");
        // A physical prefix proves the remote PTY owns the input. Do not
        // start dictation if the integrated terminal failed to acquire focus.
        Chord(0,0x34,25);
        for(int i=0;i<75 && Text()!="4";i++)Delay(40);
        Check(File.ReadAllText(doc)=="4","terminal did not receive the positioning marker");
        Stage("start");Chord(0xa4,0x71,120);started=true;
        Delay(1600);
        Stage("play");long at=clock.ElapsedMilliseconds;
        MM(waveOutWrite(outputHandle,header,hdrSize),"waveOutWrite");
        do {
            Delay(40);
            long dt=clock.ElapsedMilliseconds-at;
            var value=Text();
            if(!beforeStop && System.Text.RegularExpressions.Regex.IsMatch(value,@"[\u4e00-\u9fff]")){
                beforeStop=true;firstWriteMs=dt;
                trace.Add(clock.ElapsedMilliseconds+" live "+value);
            }
            Check(dt<audioMs+5000,"VB-CABLE playback stalled");
        } while((((WaveHeader)Marshal.PtrToStructure(header,typeof(WaveHeader))).flags&1)==0);
        Delay(200);
        Stage("stop");stopMs=clock.ElapsedMilliseconds-at;
        Chord(0xa4,0x71,120);stopped=true;
        Stage("final");
        for(int i=0;i<200 && !SameWords(Text(),"4"+expected);i++)Delay(40);
        Delay(800);
        var body=File.ReadAllText(doc);
        trace.Add(clock.ElapsedMilliseconds+" received "+body);
        exact=body=="4"+expected;
        Check(SameWords(body,"4"+expected),"unexpected Mandarin in remote terminal");
        Stage("marker");Chord(0,0x37,25);
        for(int i=0;i<75 && Text()!=body+"7";i++)Delay(40);
        Delay(300);
        caret=File.ReadAllText(doc)==body+"7";
        Check(caret,"terminal marker missing or misplaced");
        Check(beforeStop,"no live Mandarin text while speaking");
        Check(foregroundEvents==0 && focusEvents==0,"foreground or focus event during dictation");
        Stage("pass");
    }
    static bool SameWords(string got,string expected){
        // Punctuation may vary in the original IME. Do not drop line breaks,
        // control bytes, changed words, missing repetitions or extra markers.
        const string p=@"[\p{P}\p{Zs}]";
        return System.Text.RegularExpressions.Regex.Replace(got,p,"")==
               System.Text.RegularExpressions.Regex.Replace(expected,p,"");
'@
            $source+="`n"+$src.Substring($b+'        Stage("pass");'.Length)
            Add-Type -TypeDefinition $source
        }
        $probe=[KiroTerminalDesktop]::new()
        $probe.OpenAudio()
        if (![KiroTerminalDesktop]::ForegroundIs($editor,$name)) {throw 'Wrong Kiro window before terminal check'}
        $r.expected='4'+('立法机关采纳了第二种意见。'*2)+'7'
        $probe.Run($name,$file,$wav,2,('立法机关采纳了第二种意见。'*2),$app.Id)
        $r.pass=$true
    } catch {
        $r.error=$_.Exception.GetBaseException().Message
    } finally {
        if ($probe) {
            $r.observations=$probe
            try {
                $r.actual=[IO.File]::ReadAllText($file)
            } catch {
                $r.evidenceError=$_.Exception.Message
                $r.pass=$false
            } finally { $probe.Dispose() }
        }
    }
    return [pscustomobject]$r
}
