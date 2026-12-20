# Create only a temporary local document. Never accept activation or login prompts.
param([string]$EditorExe,[ValidateSet('Word','Excel')]$Product,[string]$Report)
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or ![Environment]::UserInteractive -or $env:USE_VENDOR -ne '1'){throw 'Prepared hosted desktop required'}
$word=$Product -eq 'Word'
$wav=(Resolve-Path speech.wav).Path
$temp=Join-Path $env:RUNNER_TEMP ('ime-mso-'+[guid]::NewGuid())
$null=New-Item -ItemType Directory -Path $temp
$meta=[ordered]@{pass=$false;domain='Windows WinMM VB-CABLE';editor=$EditorExe;desktopInteractive=[Environment]::UserInteractive;audioSHA256=(Get-FileHash $wav).Hash;expected='立法机关采纳了第二种意见。'*2}
$desk=$office=$book=$app=$null
try {
    if(!('OfficeDesktop' -as [type])){
        $src=Get-Content "$PSScriptRoot/Desktop.cs" -Raw
        $patches=[ordered]@{
            'public sealed class DictationDesktop :'='public sealed class OfficeDesktop :';
            'string Text(){'='public Func<string> ReadOffice; public bool sheet; string Text(){return ReadOffice();} string DiskText(){';
            'title=Path.GetFileName(filename);'='title=Path.GetFileNameWithoutExtension(filename);';
            'Chord(0x11,0x24,25);Chord(0,0x27,25);'='if(sheet){Chord(0,0x25,25);}else{Chord(0x11,0x24,25);Chord(0,0x27,25);}';
            'Chord(0x11,0x53,30);'='if(!sheet)Chord(0x11,0x53,30);';
            'Chord(0x11,0x53,25);'='if(!sheet)Chord(0x11,0x53,25);';
            ' autoSave '=' observed ';
        }
        foreach($k in $patches.Keys){
            if(!$src.Contains($k)){throw "Office adapter mismatch: $k"}
            $src=$src.Replace($k,$patches[$k])
        }
        Add-Type -TypeDefinition $src
    }
    if(Get-Process -Name ImeSolo -ErrorAction SilentlyContinue){throw 'Use isolated desktop with ImeSolo closed'}
    $desk=[OfficeDesktop]::new()
    $desk.checkOrb=$true
    $desk.sheet=!$word
    $desk.OpenAudio()
    $exe=Join-Path $temp 'ImeSolo.exe'
    Copy-Item pack/ImeSolo/ImeSolo.exe $exe
    Copy-Item pack/ImeSolo/runtime $temp -Recurse
    Set-Content "$temp/ImeSolo.ini" "[Keys]`r`nShortcut=369" -Encoding ASCII
    $meta.exeSHA256=(Get-FileHash $exe).Hash
    $app=Start-Process $exe -WorkingDirectory $temp -PassThru
    Start-Sleep -Seconds 2
    $office=New-Object -ComObject "$Product.Application"
    $office.Visible=$true
    $token='ImeSolo-'+[guid]::NewGuid().ToString('N')
    if($word){
        $book=$office.Documents.Add()
        $book.Content.Text='AB'
        $file="$temp/$token.docx"
        $book.SaveAs2($file,16)
        $desk.ReadOffice=[Func[string]]{return $book.Content.Text.TrimEnd([char]13)}
    }else{
        Add-Type -AssemblyName UIAutomationClient
        $book=$office.Workbooks.Add()
        $cell=$book.ActiveSheet.Range('A1')
        $cell.Value2='AB'
        $file="$temp/$token.xlsx"
        $book.SaveAs($file,51)
        $cell.Select()|Out-Null
        $desk.ReadOffice=[Func[string]]{
            $element=[System.Windows.Automation.AutomationElement]::FocusedElement
            if(!$element -or $element.Current.ProcessId -ne $excelPid){return ''}
            $value=$null
            if($element.TryGetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern,[ref]$value)){
                return $value.Current.Value
            }
            if($element.TryGetCurrentPattern([System.Windows.Automation.TextPattern]::Pattern,[ref]$value)){
                return $value.DocumentRange.GetText(-1).TrimEnd([char]13,[char]10)
            }
            return ''
        }
    }
    $until=[DateTime]::UtcNow.AddSeconds(15)
    while(![OfficeDesktop]::ForegroundIs($EditorExe,$token)){
        if([DateTime]::UtcNow -gt $until){throw 'Temporary Office document not visible or product not ready'}
        Start-Sleep -Milliseconds 200
    }
    $desk.PrepareReview($EditorExe,$token)
    Start-Sleep -Seconds 2
    $null=[VendorProbe]::Activate('{B722B5D7-0C4C-4933-A7B9-DF8C91F2C643}','{0C7479AF-F27F-488C-A46B-5BDA6BF43E50}')
    Start-Sleep -Milliseconds 800
    $meta.tsf=[VendorProbe]::Active()
    $meta.layout=[VendorProbe]::Layout()
    $meta.runtime='installed'
    if($meta.tsf -notmatch 'b722b5d7' -or $meta.layout -ne '08040804'){throw 'IME inactive'}
    if(![OfficeDesktop]::ForegroundIs($EditorExe,$token)){throw 'Office not in foreground'}
    if(!$word){
        $excelPid=(Get-Process EXCEL|Where-Object {$_.MainWindowTitle.Contains($token)}|Select-Object -First 1).Id
        if(!$excelPid){throw 'Excel document process missing'}
        Add-Type -AssemblyName System.Windows.Forms
        [Windows.Forms.SendKeys]::SendWait('{F2}')
        Start-Sleep -Milliseconds 500
    }
    if(![OfficeDesktop]::ForegroundIs($EditorExe,$token) -or $desk.ReadOffice.Invoke() -cne 'AB'){throw 'Cannot observe initial Office edit surface'}
    $desk.Run($file,$wav,2,$meta.expected,$app.Id)
    if(!$word){
        if(![OfficeDesktop]::ForegroundIs($EditorExe,$token)){throw 'Excel lost foreground'}
        [Windows.Forms.SendKeys]::SendWait('{ENTER}')
        Start-Sleep -Milliseconds 600
        $meta.committed=$cell.Value2
        if($meta.committed -cne ('A'+$meta.expected+'7B')){throw 'Excel stored cell mismatch'}
    }
    $meta.bundledEngine=& "$PSScriptRoot/runtime.ps1" $app.Id $temp
    $meta.pass=$true
} catch {
    $meta.error=$_.Exception.GetBaseException().Message
    $meta.line=$_.InvocationInfo.ScriptLineNumber
} finally {
    if($desk){
        try{
            Add-Type -AssemblyName System.Drawing
            $base=$Report.Substring(0,$Report.Length-5)
            foreach($shot in $desk.ReviewFrames().GetEnumerator()){
                $image=[Drawing.Image]::FromHbitmap($shot.Value)
                try{$image.Save("$base-$($shot.Key).png",[Drawing.Imaging.ImageFormat]::Png)}finally{$image.Dispose()}
            }
        }catch{$meta.snapshotError=$_.Exception.Message}
        $desk.ReadOffice=$null
        $desk.Dispose()
        $meta.observations=$desk
    }
    if($app -and !$app.HasExited){$desk.CloseTestApp($app.Id);if(!$app.WaitForExit(3000)){$app.Kill()}}
    $meta|ConvertTo-Json -Depth 6|Set-Content $Report -Encoding UTF8
    if($book){try{if($word){$book.Close(0)}else{$book.Close($false)}}catch{}}
    if($office){try{$office.Quit()}catch{}}
    Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}
if(!$meta.pass){throw 'Office trial not verified'}
