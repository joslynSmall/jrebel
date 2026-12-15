#!/usr/bin/env bash
# JRebel agent 本地激活 + 体检（Linux/WSL，离线，无许可服务器）
#
#   bash apply_jrebel.sh                 # 自动探测安装目录
#   bash apply_jrebel.sh --jrebel-home /path/to/jrebel-2026.3.0
#   bash apply_jrebel.sh --no-verify     # 只打补丁，不跑热重载验证
#   bash apply_jrebel.sh --restore       # 回滚到原始 jar 与 properties
#
# 幂等：已打补丁会识别并跳过；.orig / .bak-* 只备份一次。
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REBEL_HOME=""
DO_VERIFY=1
DO_RESTORE=0

while [ $# -gt 0 ]; do
  case "$1" in
    --jrebel-home) REBEL_HOME="${2:-}"; shift 2 ;;
    --no-verify)   DO_VERIFY=0; shift ;;
    --restore)     DO_RESTORE=1; shift ;;
    -h|--help)     sed -n '2,12p' "${BASH_SOURCE[0]}"; exit 0 ;;
    *) echo "未知参数: $1"; exit 2 ;;
  esac
done

# 注意：set -o pipefail 下 for 循环体最后一条 [ -f ] 失败会让整个管道返回 1，
# 配合 set -e 会把脚本静默干掉。所以这里一律用 if 形式，条件不成立也返回 0。
find_rebel_home() {
  local d
  for d in "$HOME/.local/opt"/jrebel-* "$HOME"/jrebel-* "$HOME/jrebel" \
           /opt/jrebel-* /usr/local/jrebel-*; do
    if [ -f "$d/jrebel.jar" ]; then printf '%s\n' "$d"; fi
  done | sort -V | tail -1
}

if [ -z "$REBEL_HOME" ]; then
  REBEL_HOME="$(find_rebel_home)"
fi
[ -n "$REBEL_HOME" ] && [ -f "$REBEL_HOME/jrebel.jar" ] || {
  echo "[x] 没找到 JRebel 安装目录（jrebel.jar）。"
  echo "    请先下载 JRebel agent 并解压，例如:"
  echo "      mkdir -p ~/.local/opt && cd ~/.local/opt"
  echo "      curl -fLo jrebel.zip https://jrebel.com/software/jrebel/download/thanks/jrebel-latest.zip"
  echo "      unzip jrebel.zip && ls -d ~/.local/opt/jrebel-*"
  echo "    或显式指定: --jrebel-home /path/to/jrebel-2026.3.0"
  exit 1
}

JAR="$REBEL_HOME/jrebel.jar"
PROPS="$HOME/.jrebel/jrebel.properties"
AGENT_SO="$REBEL_HOME/lib/libjrebel64.so"

echo "[*] JRebel 安装目录: $REBEL_HOME"
echo "[*] agent 库: ${AGENT_SO:-（无，说明是旧版 jar-only 安装）}"

# ---------- 回滚 ----------
if [ "$DO_RESTORE" = 1 ]; then
  if [ -f "$JAR.orig" ]; then
    cp -p "$JAR.orig" "$JAR" && echo "[+] 已还原 $JAR"
  else
    echo "[!] 没有 $JAR.orig，跳过 jar 还原"
  fi
  LAST_BAK="$(ls -1t "$PROPS".bak-* 2>/dev/null | head -1 || true)"
  if [ -n "$LAST_BAK" ]; then
    cp -p "$LAST_BAK" "$PROPS" && echo "[+] 已还原 $PROPS（来自 $LAST_BAK）"
  fi
  exit 0
fi

# ---------- 1. 备份 ----------
STAMP="$(date +%Y%m%d-%H%M%S)"
echo "== 1/4 备份 =="
[ -f "$JAR.orig" ] || cp -p "$JAR" "$JAR.orig"
[ -f "$PROPS" ] && cp -p "$PROPS" "$PROPS.bak-$STAMP" || true
ls -la "$JAR.orig"

# ---------- 2. 打补丁 ----------
echo "== 2/4 补丁 ma.a()Z -> true =="
if ! command -v python3 >/dev/null 2>&1; then
  echo "[x] 需要 python3"; exit 1
fi
python3 "$HERE/patch_jrebel.py" "$JAR.orig" --out "$JAR.patched"
cp -f "$JAR.patched" "$JAR"
echo "[+] $JAR 已替换"

# ---------- 3. 清掉失效许可服务器 ----------
echo "== 3/4 重置 ~/.jrebel/jrebel.properties =="
echo "   （失效的 rebel.license.url 会让许可初始化 20s×3 超时，"
echo "     而重载管线在 ll.d() 上等这个 latch —— 表现为“类变了代码不生效”）"
mkdir -p "$HOME/.jrebel"
cat > "$PROPS" <<'EOS'
#Saved by JRebel Activation setup
rebel.properties.version=2
EOS
cat "$PROPS"

# ---------- 4. 验证 ----------
if [ "$DO_VERIFY" = 0 ]; then
  echo "[=] 跳过验证"
  exit 0
fi

echo "== 4/4 热重载验证 =="
R="$(mktemp -d /tmp/jrebel-verify.XXXXXX)"
mkdir -p "$R/classes"
cat > "$R/rebel.xml" <<X
<?xml version="1.0" encoding="UTF-8"?>
<application xmlns="http://www.zeroturnaround.com" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance" xsi:schemaLocation="http://www.zeroturnaround.com http://www.zeroturnaround.com/alderaan/rebel-2_0.xsd">
  <classpath><dir name="$R/classes"/></classpath>
</application>
X
printf 'public class Main { public static void main(String[] a) throws Exception { for (int i=0;i<400;i++){ System.out.println("VER="+Helper.tag()+" i="+i); Thread.sleep(300);} } }\n' > "$R/Main.java"
printf 'public class Helper { public static String tag() { return "AAA"; } }\n' > "$R/Helper.java"
javac -d "$R/classes" "$R/Main.java" "$R/Helper.java" || { echo "[x] javac 不可用"; exit 1; }

if [ -f "$AGENT_SO" ]; then
  AGENT_ARG="-agentpath:$AGENT_SO"
else
  AGENT_ARG="-javaagent:$JAR"
fi

java $AGENT_ARG -cp "$R/classes:$R" Main > "$R/out.log" 2>&1 &
PID=$!
for _ in $(seq 1 240); do grep -aq "VER=AAA i=3" "$R/out.log" && break; sleep 0.5; done

printf 'public class Helper { public static String tag() { return "BBB"; } }\n' > "$R/Helper.java"
javac -d "$R/classes" "$R/Main.java" "$R/Helper.java"
echo "   已重编译 Helper，等待热重载…"
sleep 20
kill $PID 2>/dev/null || true
wait $PID 2>/dev/null || true

echo "---- 结果（AAA 应在运行中切换成 BBB）----"
grep -a "^VER=" "$R/out.log" | awk -F'VER=' '{print $2}' | cut -d' ' -f1 | uniq -c || true
echo "---- 许可横幅 ----"
grep -ai "license" "$R/out.log" | head -3 || true

if grep -aq "VER=BBB" "$R/out.log"; then
  echo "[OK] 热重载生效，JRebel 已可用"
  echo "     启动参数: java $AGENT_ARG ..."
  rm -rf "$R"
else
  echo "[FAIL] 未检测到热重载。排查: tail -50 ~/.jrebel/jrebel.log；日志留在 $R/out.log"
  exit 1
fi
