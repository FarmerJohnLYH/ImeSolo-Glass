if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or !$state.typed){return}
try {
    $state.extraWords=@()
    foreach($pinyin in @('JISUANJI','YUYINSHURU','CHENGXUYUAN','ZHONGGUO')){
        [VendorProbe]::Key($note.Id,13)
        foreach($k in $pinyin.ToCharArray()){[VendorProbe]::Key($note.Id,[byte]$k)}
        Start-Sleep -Milliseconds 480
        Capture-Vendor $pinyin
        [VendorProbe]::Key($note.Id,32)
        Start-Sleep -Milliseconds 350
        $text=[VendorProbe]::ReadNote($note.Id)
        $state.extraWords+=@($text)
        Write-Host "WORDS $pinyin = $text"
    }
    Capture-Vendor 'words'
}catch{ Write-Warning "WORDS $_" }
