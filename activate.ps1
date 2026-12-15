<#
.SYNOPSIS
    JRebel (Windows) 一键激活器：探测 -> 备份 -> 打补丁 -> 清失效许可服务器 -> 热重载验证。

.DESCRIPTION
    与 Linux 版 activate.sh 一一对应。只依赖 Windows 自带的 PowerShell 5.1 和 .NET。

    手动执行（不要交给模型自动跑）：
      powershell -NoProfile -ExecutionPolicy Bypass -File apply-jrebel.ps1

.PARAMETER JRebelHome
    显式指定 JRebel 安装目录（含 jrebel.jar）。省略时自动探测。

.PARAMETER NoVerify
    跳过第 4 步的热重载验证。

.PARAMETER Restore
    回滚到 jrebel.jar.orig 和最新的 jrebel.properties.bak-*。
#>
param(
    [string]$JRebelHome,
    [switch]$NoVerify,
    [switch]$Restore,
    [string]$JRebelHomeOverride
)
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }
$Here = Split-Path -Parent $MyInvocation.MyCommand.Path
if ($JRebelHomeOverride) { $JRebelHome = $JRebelHomeOverride }

$UserHome = $env:USERPROFILE
$Props = Join-Path $UserHome '.jrebel\jrebel.properties'

function Find-JRebelHome {
    $list = New-Object System.Collections.Generic.List[string]
    if ($env:JREBEL_HOME) { $list.Add($env:JREBEL_HOME) }
    if (Test-Path (Join-Path $UserHome '.jrebel')) {
        Get-ChildItem (Join-Path $UserHome '.jrebel') -Directory -ErrorAction SilentlyContinue |
            ForEach-Object { $list.Add($_.FullName) }
        $list.Add((Join-Path $UserHome '.jrebel'))
    }
    if (Test-Path (Join-Path $UserHome '.local\opt')) {
        Get-ChildItem (Join-Path $UserHome '.local\opt') -Directory -Filter 'jrebel-*' -ErrorAction SilentlyContinue |
            ForEach-Object { $list.Add($_.FullName) }
    }
    foreach ($base in @((Join-Path $env:APPDATA 'JetBrains'), (Join-Path $env:LOCALAPPDATA 'JetBrains'))) {
        if (Test-Path $base) {
            Get-ChildItem $base -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                $p = Join-Path $_.FullName 'plugins\jrebel'
                if (Test-Path $p) { $list.Add($p); $list.Add((Join-Path $p 'lib')) }
            }
        }
    }
    foreach ($p in @((Join-Path $UserHome 'jrebel'), 'C:\jrebel', 'C:\Program Files\jrebel')) { $list.Add($p) }

    $ok = @()
    foreach ($d in ($list | Select-Object -Unique)) {
        if ($d -and (Test-Path (Join-Path $d 'jrebel.jar'))) {
            $ok += [pscustomobject]@{
                Dir  = $d
                JAR  = Join-Path $d 'jrebel.jar'
                Time = (Get-Item (Join-Path $d 'jrebel.jar')).LastWriteTime
            }
        }
    }
    if ($ok.Count -eq 0) { return $null }
    return ($ok | Sort-Object Time -Descending | Select-Object -First 1)
}

function Find-Java {
    $out = @()
    if ($env:JAVA_HOME) { $out += (Join-Path $env:JAVA_HOME 'bin\java.exe') }
    $cmd = Get-Command java.exe -ErrorAction SilentlyContinue
    if ($cmd) { $out += $cmd.Source }
    foreach ($b in @('C:\Program Files\JetBrains', 'C:\Program Files\Eclipse Adoptium', 'C:\Program Files\Java')) {
        if (Test-Path $b) {
            Get-ChildItem $b -Directory -ErrorAction SilentlyContinue | ForEach-Object {
                $out += (Join-Path $_.FullName 'jbr\bin\java.exe')
                $out += (Join-Path $_.FullName 'bin\java.exe')
            }
        }
    }
    if (Test-Path (Join-Path $UserHome '.jdks')) {
        Get-ChildItem (Join-Path $UserHome '.jdks') -Directory -ErrorAction SilentlyContinue |
            ForEach-Object { $out += (Join-Path $_.FullName 'bin\java.exe') }
    }
    foreach ($j in $out) { if ($j -and (Test-Path $j)) { return $j } }
    return $null
}

# ---------- 回滚 ----------
if ($Restore) {
    $info = Find-JRebelHome
    if (-not $info) { Write-Host '[x] 没找到 JRebel 安装目录'; exit 1 }
    $orig = "$($info.JAR).orig"
    if (Test-Path $orig) {
        Copy-Item $orig $info.JAR -Force
        Write-Host "[+] 已还原 $($info.JAR)"
    }
    else { Write-Host "[!] 没有 $orig" }
    $bak = Get-ChildItem "$Props.bak-*" -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if ($bak) { Copy-Item $bak.FullName $Props -Force; Write-Host "[+] 已还原 $Props（来自 $($bak.Name)）" }
    exit 0
}

# ---------- 定位 ----------
if ($JRebelHome) {
    $ajar = Join-Path $JRebelHome 'jrebel.jar'
    if (-not (Test-Path $ajar)) { Write-Host "[x] $JRebelHome 里没有 jrebel.jar"; exit 1 }
    $info = [pscustomobject]@{ Dir = $JRebelHome; JAR = $ajar; Time = (Get-Item $ajar).LastWriteTime }
}
else { $info = Find-JRebelHome }

if (-not $info) {
    Write-Host '[x] 没找到 JRebel 安装目录（jrebel.jar）。'
    Write-Host '    先在 IDEA 里装 JRebel 插件（它会自动下载 agent），或手动下载 zip 解压后指定 -JRebelHome。'
    Write-Host '    例：powershell -File apply-jrebel.ps1 -JRebelHome C:\Users\me\.jrebel\jrebel-2026.3.0'
    exit 1
}

$JAR = $info.JAR
$Dir = $info.Dir
# 发行包 lib/ 里是跨平台混装的：Windows 叫 jrebel64.dll，Linux 叫 libjrebel64.so
$Dll = Join-Path $Dir 'lib\jrebel64.dll'
$So = Join-Path $Dir 'lib\libjrebel64.so'
if (Test-Path $Dll) { $AgentArg = "-agentpath:$Dll" }
elseif (Test-Path $So) { $AgentArg = "-agentpath:$So" }
else { $AgentArg = "-javaagent:$JAR" }

Write-Host "[*] JRebel 安装目录: $Dir"
Write-Host "[*] agent: $AgentArg"

# ---------- 1. 备份 ----------
Write-Host '== 1/4 备份 =='
$Orig = "$JAR.orig"
if (-not (Test-Path $Orig)) { Copy-Item $JAR $Orig -Force }
if (Test-Path $Props) { Copy-Item $Props "$Props.bak-$(Get-Date -Format yyyyMMdd-HHmmss)" -Force }
Write-Host "[*] $Orig ($((Get-Item $Orig).Length) bytes)"

# ---------- 2. 打补丁 ----------
Write-Host '== 2/4 补丁 ma.a()Z -> true =='
$Patched = "$JAR.patched"
& (Join-Path $Here 'patch-jrebel.ps1') -Jar $Orig -Out $Patched | ForEach-Object { Write-Host $_ }
Copy-Item $Patched $JAR -Force
Write-Host "[+] $JAR 已替换"

# ---------- 3. 清失效许可服务器 ----------
Write-Host '== 3/4 重置 jrebel.properties =='
Write-Host '   （失效的 rebel.license.url 会让许可初始化超时，重载管线卡在 latch 上——表现为“类变了代码不生效”）'
New-Item -ItemType Directory -Force -Path (Split-Path $Props) | Out-Null
@(
    '#Saved by JRebel Activation setup'
    'rebel.properties.version=2'
) | Set-Content -Path $Props -Encoding ASCII
Get-Content $Props | ForEach-Object { Write-Host "   $_" }

if ($NoVerify) { Write-Host '[=] 跳过验证'; exit 0 }

# ---------- 4. 热重载验证 ----------
Write-Host '== 4/4 热重载验证 =='
$java = Find-Java
if (-not $java) { Write-Host '[!] 找不到 java（JAVA_HOME / PATH / JetBrains JBR 都没有），跳过验证'; exit 0 }
$javac = Join-Path (Split-Path $java) 'javac.exe'
if (-not (Test-Path $javac)) { Write-Host "[!] $java 旁边没有 javac.exe，跳过完整验证（只做能启动的冒烟）"; exit 0 }
if ($So -and -not $Dll) {
    Write-Host '[!] 这个目录里是 Linux 的 libjrebel64.so，Windows JVM 加载不了，跳过验证'
    exit 0
}

Write-Host "[*] 用 $java 验证"
$R = Join-Path $env:TEMP 'jrebel-verify'
if (Test-Path $R) { Remove-Item $R -Recurse -Force }
New-Item -ItemType Directory -Force -Path (Join-Path $R 'classes') | Out-Null

$dirXml = (Join-Path $R 'classes') -replace '\\', '/'
$reb = @"
<?xml version="1.0" encoding="UTF-8"?>
<application xmlns="http://www.zeroturnaround.com" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:schemaLocation="http://www.zeroturnaround.com http://www.zeroturnaround.com/alderaan/rebel-2_0.xsd">
  <classpath><dir name="$dirXml"/></classpath>
</application>
"@
Set-Content -Path (Join-Path $R 'rebel.xml') -Value $reb -Encoding UTF8

Set-Content -Path (Join-Path $R 'Main.java') -Value @'
public class Main {
    public static void main(String[] a) throws Exception {
        for (int i = 0; i < 400; i++) { System.out.println("VER=" + Helper.tag() + " i=" + i); Thread.sleep(300); }
    }
}
'@ -Encoding ASCII
Set-Content -Path (Join-Path $R 'Helper.java') -Value @'
public class Helper { public static String tag() { return "AAA"; } }
'@ -Encoding ASCII

& $javac -d (Join-Path $R 'classes') (Join-Path $R 'Main.java') (Join-Path $R 'Helper.java')
if ($LASTEXITCODE -ne 0) { Write-Host '[!] javac 失败，跳过验证'; exit 0 }

$outLog = Join-Path $R 'out.log'
$errLog = Join-Path $R 'err.log'
$cp = "$(Join-Path $R 'classes');$R"
$p = Start-Process -FilePath $java -PassThru -WindowStyle Hidden -RedirectStandardOutput $outLog -RedirectStandardError $errLog `
    -ArgumentList @("`"$AgentArg`"", '-cp', "`"$cp`"", 'Main')

$ok = $false
for ($i = 0; $i -lt 240; $i++) {
    Start-Sleep -Milliseconds 500
    if (Test-Path $outLog) {
        $t = Get-Content -Raw $outLog -ErrorAction SilentlyContinue
        if ($t -and $t -match 'VER=AAA i=3') { $ok = $true; break }
    }
    if ($p.HasExited) { break }
}
if (-not $ok) {
    Write-Host '[!] 验证用的 JVM 没跑起来或没有输出，日志：'
    if (Test-Path $outLog) { Get-Content $outLog -Tail 10 | ForEach-Object { Write-Host "   $_" } }
    if (Test-Path $errLog) { Get-Content $errLog -Tail 10 | ForEach-Object { Write-Host "   $_" } }
    exit 1
}

Set-Content -Path (Join-Path $R 'Helper.java') -Value @'
public class Helper { public static String tag() { return "BBB"; } }
'@ -Encoding ASCII
& $javac -d (Join-Path $R 'classes') (Join-Path $R 'Main.java') (Join-Path $R 'Helper.java')
Write-Host '   已重编译 Helper，等待热重载…'
Start-Sleep -Seconds 20
Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 300

Write-Host '---- 结果（AAA 应在运行中切换成 BBB）----'
$lines = @(Get-Content $outLog | Where-Object { $_ -match '^VER=' })
$grp = @()
foreach ($l in $lines) {
    $v = ($l -replace '^VER=', '') -replace ' .*$', ''
    $grp += $v
}
$grp | Group-Object | ForEach-Object { Write-Host ("{0,7} {1}" -f $_.Count, $_.Name) }

if ($grp -contains 'BBB') {
    Write-Host '[OK] 热重载生效，JRebel 已可用'
    Write-Host "     启动参数: java `"$AgentArg`" ..."
    Remove-Item $R -Recurse -Force -ErrorAction SilentlyContinue
}
else {
    Write-Host "[FAIL] 未检测到热重载；看 $outLog 和 $(Join-Path $UserHome '.jrebel\jrebel.log')"
    exit 1
}
