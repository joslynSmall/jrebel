<#
.SYNOPSIS
    JRebel agent 许可闸门补丁器（Windows 原生，零外部依赖）。

.DESCRIPTION
    把 com/zeroturnaround/javarebel/ma.class 里的 boolean a()Z 改成 return true
    （ll.b(Set) 在应用每次热重载前读取的 valid 标志）。

    做法与 Linux 版一致：解析常量池定位方法 -> Code 属性内等长替换
    （iconst_1; ireturn; nop*），不改变任何属性长度，不触碰其它字节。
    只用 .NET 自带的 System.IO.Compression，不需要 python / 7z / JDK。

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File patch-jrebel.ps1 -Jar C:\Users\me\.jrebel\jrebel-2026.3.0\jrebel.jar
#>
param(
    [Parameter(Mandatory = $true)][string]$Jar,
    [string]$Out
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem | Out-Null

$Target = 'com/zeroturnaround/javarebel/ma.class'
$MName = 'a'
$MDesc = '()Z'

function Read-U2([byte[]]$b, [int]$o) {
    return ([int]$b[$o] * 256) + [int]$b[$o + 1]
}

function Read-U4([byte[]]$b, [int]$o) {
    return ([long]$b[$o] * 16777216) + ([long]$b[$o + 1] * 65536) + ([long]$b[$o + 2] * 256) + [long]$b[$o + 3]
}

function Find-MethodCode([byte[]]$b) {
    if ($b.Length -lt 10 -or $b[0] -ne 0xCA -or $b[1] -ne 0xFE -or $b[2] -ne 0xBA -or $b[3] -ne 0xBE) {
        throw '不是合法的 class 文件'
    }

    $off = 8
    $cnt = Read-U2 $b $off; $off += 2
    $utf8 = @{}
    $i = 1
    while ($i -lt $cnt) {
        $tag = [int]$b[$off]; $off += 1
        switch ($tag) {
            1 {
                $ln = Read-U2 $b $off; $off += 2
                $utf8[$i] = [Text.Encoding]::UTF8.GetString($b, $off, $ln)
                $off += $ln
            }
            3 { $off += 4 }
            4 { $off += 4 }
            5 { $off += 8; $i++ }
            6 { $off += 8; $i++ }
            7 { $off += 2 }
            8 { $off += 2 }
            9 { $off += 4 }
            10 { $off += 4 }
            11 { $off += 4 }
            12 { $off += 4 }
            15 { $off += 3 }
            16 { $off += 2 }
            17 { $off += 4 }
            18 { $off += 4 }
            19 { $off += 2 }
            20 { $off += 2 }
            default { throw "常量池标签异常: $tag @ $off" }
        }
        $i++
    }

    $off += 6   # access_flags, this_class, super_class
    $n = Read-U2 $b $off; $off += 2 + 2 * $n      # interfaces
    $n = Read-U2 $b $off; $off += 2               # fields
    for ($k = 0; $k -lt $n; $k++) {
        $off += 6
        $na = Read-U2 $b $off; $off += 2
        for ($j = 0; $j -lt $na; $j++) {
            $ln = Read-U4 $b ($off + 2)
            $off += 6 + $ln
        }
    }

    $n = Read-U2 $b $off; $off += 2               # methods
    for ($k = 0; $k -lt $n; $k++) {
        $nameI = Read-U2 $b ($off + 2)
        $descI = Read-U2 $b ($off + 4)
        $na = Read-U2 $b ($off + 6)
        $aOff = $off + 8
        $hit = $null
        for ($j = 0; $j -lt $na; $j++) {
            $ai = Read-U2 $b $aOff
            $ln = Read-U4 $b ($aOff + 2)
            if ($utf8[$ai] -eq 'Code' -and $utf8[$nameI] -eq $MName -and $utf8[$descI] -eq $MDesc) {
                $clen = Read-U4 $b ($aOff + 6 + 4)
                $hit = @{ Start = ($aOff + 6 + 8); Len = $clen }
            }
            $aOff += 6 + $ln
        }
        if ($hit) { return $hit }
        $off = $aOff
    }
    return $null
}

$Jar = (Resolve-Path $Jar).Path
if (-not $Out) { $Out = "$Jar.patched" }

$zip = [IO.Compression.ZipFile]::OpenRead($Jar)
try {
    $entry = $zip.GetEntry($Target)
    if (-not $entry) { throw "jar 里找不到 $Target（不是预期的 JRebel 版本？）" }

    $ms = New-Object IO.MemoryStream
    $es = $entry.Open()
    $es.CopyTo($ms)
    $es.Close()
    $data = $ms.ToArray()
    $ms.Dispose()

    $hit = Find-MethodCode $data
    if (-not $hit) { throw "没找到 $MName$MDesc 方法（JRebel 版本结构变化？）" }

    $codeLen = [int]$hit.Len
    $codeStart = [int]$hit.Start
    $old = ($data[$codeStart..($codeStart + $codeLen - 1)] | ForEach-Object { $_.ToString('x2') }) -join ''
    Write-Host "[*] $Target $MName$MDesc code_len=$codeLen old=$old"

    if ($old.StartsWith('04ac')) {
        Write-Host '[=] 已是补丁状态，原样输出'
        $patched = $data
    }
    else {
        $patched = New-Object byte[] $data.Length
        [Array]::Copy($data, $patched, $data.Length)
        $patched[$codeStart] = 0x04
        $patched[$codeStart + 1] = 0xAC
        for ($p = 2; $p -lt $codeLen; $p++) { $patched[$codeStart + $p] = 0x00 }
    }

    if (Test-Path $Out) { Remove-Item $Out -Force }
    $outZip = [IO.Compression.ZipFile]::Open($Out, [IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($e in $zip.Entries) {
            $ne = $outZip.CreateEntry($e.FullName, [IO.Compression.CompressionLevel]::Optimal)
            $ne.LastWriteTime = $e.LastWriteTime
            $ws = $ne.Open()
            if ($e.FullName -eq $Target) {
                $ws.Write($patched, 0, $patched.Length)
            }
            else {
                $src = $e.Open()
                $src.CopyTo($ws)
                $src.Close()
            }
            $ws.Close()
        }
    }
    finally { $outZip.Dispose() }
}
finally { $zip.Dispose() }

Write-Host "[+] 输出 $Out ($((Get-Item $Out).Length) bytes)"
