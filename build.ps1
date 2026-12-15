# ビルド: build\CYBERMEM.BIN と build\cybermem.dsk (720KB, AUTOEXEC.BAS で自動起動)
#  -Test を付けると Z80 エミュレータでの確認 (tests\Emu.cs) も行う (マッパーの本体 / マッパーのない本体)
param([switch]$Test, [switch]$Debug)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
New-Item -ItemType Directory -Force build | Out-Null

# 漢字の文字列は EUC-JP で埋め込む (漢字 = 80h 以上の 2 バイト。表示は漢字 ROM の JIS コード): src を build\euc に直してからアセンブルする
New-Item -ItemType Directory -Force build\euc | Out-Null
$euc = [Text.Encoding]::GetEncoding(51932)
foreach ($f in Get-ChildItem src\*.asm, src\*.inc) {
    $t = [IO.File]::ReadAllText($f.FullName, [Text.Encoding]::UTF8)
    foreach ($m in [regex]::Matches($t, '(?m)^[^;\r\n]*"[^"\r\n]*"')) { if ($euc.GetString($euc.GetBytes($m.Value)) -ne $m.Value) { throw "$($f.Name): EUC-JP にできない文字: $($m.Value)" } }
    [IO.File]::WriteAllText((Join-Path $PWD "build\euc\$($f.Name)"), $t, $euc)
}
& .\tools\sjasmplus\sjasmplus.exe --nologo --msg=war --lst=build/cybermem.lst --sym=build/cybermem.sym build/euc/cybermem.asm
if ($LASTEXITCODE -ne 0) { throw 'assemble failed' }

if ($Debug) {
    # デバッグ版: 起動してから画面を切り替えるまでの段階を文字で出す (build\debug\cyberdbg.dsk)
    New-Item -ItemType Directory -Force build\debug | Out-Null
    & .\tools\sjasmplus\sjasmplus.exe --nologo --msg=war -DDEBUG build/euc/cybermem.asm
    if ($LASTEXITCODE -ne 0) { throw 'assemble (debug) failed' }
    & .\tools\make-dsk.ps1 -Out build\debug\cyberdbg.dsk -Files disk\AUTOEXEC.BAS, disk\CYBERMEM.BAS, build\debug\CYBERMEM.BIN
}

# MSX の BASIC は CR+LF で行を区切る (LF だけだと行がつながって Overflow などになる)
foreach ($b in Get-ChildItem disk\*.BAS) { $t = [IO.File]::ReadAllText($b.FullName); if ($t -match "(?<!\r)\n") { throw "$($b.Name) の改行が CR+LF ではない" } }

& .\tools\make-dsk.ps1 -Out build\cybermem.dsk -Files disk\AUTOEXEC.BAS, disk\CYBERMEM.BAS, build\CYBERMEM.BIN
Get-Item build\CYBERMEM.BIN, build\cybermem.dsk | Select-Object Name, Length | Format-Table -AutoSize

if ($Test) {
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    & $csc /nologo /codepage:65001 /optimize+ /out:build\Emu.exe /r:System.Drawing.dll tests\Z80.cs tests\Emu.cs
    if ($LASTEXITCODE -ne 0) { throw 'Emu.exe build failed' }
    # 外装 (skin=1 接続端末, skin=2 琥珀)。plain は漢字 ROM のない本体として S を押しても HUD のままか確かめる
    foreach ($t in 'mapper', 'plain', 'pass', 'sofarun', 'mapper skin=1', 'mapper skin=2', 'sofarun skin=2', 'plain skin=1') {
        $m, $sk = $t -split ' '
        Write-Host "--- $t ---"
        if ($sk) { & .\build\Emu.exe build\CYBERMEM.BIN build $m $sk } else { & .\build\Emu.exe build\CYBERMEM.BIN build $m }
        if ($LASTEXITCODE -ne 0) { Write-Host "emulator test ($t) FAILED" -ForegroundColor Red; exit 1 }
    }
    Write-Host 'emulator test passed (画面: build\preview-*.png)' -ForegroundColor Green
}