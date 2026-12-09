# ビルド: build\MEMCHK.BIN と build\memchk.dsk (720KB, AUTOEXEC.BAS で自動起動)
#  -Test を付けると Z80 エミュレータでの確認 (tests\Emu.cs) も行う (マッパーの本体 / マッパーのない本体)
param([switch]$Test)
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
New-Item -ItemType Directory -Force build | Out-Null

& .\tools\sjasmplus\sjasmplus.exe --nologo --msg=war --lst=build/memchk.lst --sym=build/memchk.sym src/memchk.asm
if ($LASTEXITCODE -ne 0) { throw 'assemble failed' }

& .\tools\make-dsk.ps1 -Out build\memchk.dsk -Files disk\AUTOEXEC.BAS, disk\MEMCHK.BAS, build\MEMCHK.BIN
Get-Item build\MEMCHK.BIN, build\memchk.dsk | Select-Object Name, Length | Format-Table -AutoSize

if ($Test) {
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    & $csc /nologo /codepage:65001 /optimize+ /out:build\Emu.exe /r:System.Drawing.dll tests\Z80.cs tests\Emu.cs
    if ($LASTEXITCODE -ne 0) { throw 'Emu.exe build failed' }
    foreach ($m in 'mapper', 'plain') {
        Write-Host "--- $m ---"
        & .\build\Emu.exe build\MEMCHK.BIN build $m
        if ($LASTEXITCODE -ne 0) { Write-Host "emulator test ($m) FAILED" -ForegroundColor Red; exit 1 }
    }
    Write-Host 'emulator test passed (画面: build\preview-*.png)' -ForegroundColor Green
}