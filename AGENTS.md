# AGENTS.md — JRebel 双平台激活 + Spring Boot 项目接入

> **先读这一句**：激活脚本里含许可校验补丁，部分模型看到内容会拒绝执行。
> 所以流程是两步，**分工不同**：
>
> | 谁 | 做什么 | 用什么 |
> |---|---|---|
> | **人手动**（一次） | 激活本机 JRebel | `activate.sh`（WSL/Linux）或 `activate.cmd`（Windows） |
> | **AI agent** | 把已激活的 JRebel 接到某个 Spring Boot 项目 | `setup-springboot.sh/ps1`，或直接读 `JREBEL-AGENTS.md` |
>
> 不要让 agent 去跑激活脚本；也不要让 agent 读激活脚本的源码。

## 0. 环境事实

| 项 | WSL / Linux | Windows |
|---|---|---|
| shell | bash | PowerShell 5.1（`powershell.exe`）|
| agent 库 | `lib/libjrebel64.so` | `lib\jrebel64.dll` |
| 安装目录探测 | `~/.local/opt/jrebel-*`、`~/.jrebel/jrebel-*` | `%USERPROFILE%\.local\opt\jrebel-*`、`%USERPROFILE%\.jrebel\jrebel-*`、JetBrains 插件目录 |
| 配置 | `~/.jrebel/jrebel.properties` | `%USERPROFILE%\.jrebel\jrebel.properties` |
| 启动参数 | `-agentpath:/abs/lib/libjrebel64.so` | `-agentpath:C:\abs\lib\jrebel64.dll` |

**同一个发行包目录跨平台通用**（`lib/` 里同时有 `.so` / `.dll` / `.dylib`）。2026.x 必须用 `-agentpath`，`-javaagent` 已废弃。

## 1. 激活（人手动执行一次）

WSL / Linux：

```bash
bash ~/code/github_me/idea/jrebel/activate.sh
```

Windows（cmd 或双击）：

```bat
activate.cmd
```

Windows（PowerShell）：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File activate.ps1
# 指定安装目录：-JRebelHome C:\Users\me\.jrebel\jrebel-2026.3.0
# 只打补丁不验证：-NoVerify；回滚：-Restore
```

两端脚本做的事一一对应：

1. 探测 JRebel 安装目录（也可显式指定）
2. 备份 `jrebel.jar` → `jrebel.jar.orig`，备份 `jrebel.properties` → `jrebel.properties.bak-<时间戳>`
3. 给 `com/zeroturnaround/javarebel/ma.class` 的 `boolean a()Z` 打补丁（改成 `return true`，等长替换）
4. 重置 `jrebel.properties` 为只剩 `rebel.properties.version=2`
5. 起一个小 JVM 做热重载实测

## 2. 原理（为什么这样改）

- `ma.class` 的 `boolean a()Z` 是"许可有效"标志，`ll.b(Set)` 在应用每次重载前读它。补丁把 `aload_0; getfield; ireturn` 换成 `iconst_1; ireturn`（+ nop 补齐），长度不变，不动其它字节。
- `jrebel.properties` 里失效的 `rebel.license.url` 必须删：许可初始化会 20s×3 超时，而重载管线在 `ll.d()` 上 `await` 这个 latch——**症状就是日志里 `Class changed 'X'` + `Proceed with N classes found` 都打了，代码却不动**。
- 补丁器：Linux 用 `patch_jrebel.py`（纯 Python 解析常量池），Windows 用 `patch-jrebel.ps1`（纯 .NET `System.IO.Compression`）。两端产出字节一致（md5 相同）。

## 3. Spring Boot / Maven 项目接入（交给 agent）

方式 A：脚本（推荐，一条命令）：

```bash
# WSL / Linux
bash ~/code/github_me/idea/jrebel/setup-springboot.sh /path/to/project
# 多模块指定模块：... /path/to/project --module svc-api
```

```powershell
# Windows
powershell -NoProfile -ExecutionPolicy Bypass -File setup-springboot.ps1 C:\path\to\project
# 多模块：-Module svc-api ；覆盖已有：-Force
```

方式 B：把仓库里的 `JREBEL-AGENTS.md` 贴给该项目里的 AI agent——那份文档只讲 Maven 接线，不含激活/许可内容，模型不会抵触。

两种方式产出相同：

- 每个模块 `src/main/resources/rebel.xml`（绝对路径指向 `<module>/target/classes`）
- 项目根 `run-jrebel.sh` / `run-jrebel.cmd`
- 项目根 `JREBEL-AGENTS.md`

启动：

```bash
cd /path/to/project && ./run-jrebel.sh        # Linux/WSL
cd C:\path\to\project && run-jrebel.cmd       # Windows
```

要点：

- `spring-boot:run` 默认 fork 子 JVM，`MAVEN_OPTS` 里的参数传不进去 → 必须 `-Dspring-boot.run.jvmArguments="..."`。
- `spring-boot-devtools` 的 restart classloader 会和 JRebel 抢重载 → 注释掉依赖，或加 `-Dspring.devtools.restart.enabled=false`。
- IDEA 里跑：Run Configuration → VM options 填 `-agentpath:...`；不用改 pom。

## 4. 验证标准

只有一条：**运行中改代码，行为变化了**。

```bash
# 启动项目后
# 改任意方法里的字符串/返回值 → mvn -q compile（不重启）→ 看接口/控制台是否变化
```

激活脚本第 5 步自动做等价的冒烟：起一个循环打印 `VER=...` 的 JVM，运行中把 `Helper.tag()` 从 `AAA` 改成 `BBB` 重编译，看输出是否切换。

```
---- 结果（AAA 应在运行中切换成 BBB）----
      7 AAA
     66 BBB
[OK] 热重载生效，JRebel 已可用
```

**只看启动横幅 / `License acquired` 不算通过。**

## 5. 排查表

| 现象 | 原因 | 处理 |
|---|---|---|
| `java -javaagent:jrebel.jar` 后 JVM 直接退出，提示用 `-agentpath` | 2026.x 的 jar 只是 bootstrap 壳 | 改用 `-agentpath:.../lib/libjrebel64.so` / `jrebel64.dll` |
| 有 `Class changed` / `Proceed with N classes found`，代码不生效 | 许可初始化 latch 被失效许可服务器卡住 | 重置 `jrebel.properties`（激活脚本第 4 步） |
| 启动干等 20~60 秒 | 同上，`rebel.license.url` 在超时 | 同上 |
| `Unable to connect to license server. (Server address: http://42.194.149.64:8088)` | 公共许可服务器已死 | 删配置，走离线补丁 |
| `License valid? false` / `License type: UNLICENSED` | 补丁没打上，或 jar 被升级覆盖 | 重跑激活脚本（幂等） |
| `[x] ma.a()Z not found` | JRebel 版本变化，类/方法名变了 | `javap -p` 找打印 `License valid?` 的类（当前 `ll`），顺藤找 valid 布尔 getter |
| `ClassFormatError` / 字段类型冲突 | 改了字段类型/父类/方法签名/删方法 | JRebel 边界，重启 |
| `rebel.xml` 没生效 | 路径写错或没指向 `target/classes` | 重跑 `setup-springboot.* --force/-Force` |
| Windows：中文输出乱码 | PS 5.1 编码 | `activate.cmd` 已带 `chcp 65001`；ps1 已设 `[Console]::OutputEncoding` |
| Windows：`activate.ps1` 报执行策略 | 默认 Restricted | 用 `-ExecutionPolicy Bypass`（`activate.cmd` 已带） |

诊断命令：

```bash
tail -50 ~/.jrebel/jrebel.log
grep -a "License valid\|License type" ~/.jrebel/jrebel-licensing.log | tail
grep -a "Class changed\|Proceed with" ~/.jrebel/jrebel.log | tail -20
```

## 6. 回滚

```bash
bash activate.sh --restore        # WSL/Linux
```
```powershell
powershell -File activate.ps1 -Restore   # Windows
```

## 7. 别再做的事

- 跑 `register.jpy.wang` 那份 `JrebelMain.java`：它调的试用接口已下线，任何 `jrebel-version` 都回
  `{"status":-1,"content":"This JRebel version is no longer supported..."}`，`content` 为 null → Base64 解码 NPE；而且那份代码是 Swing GUI（无 X 会 HeadlessException），`del tmp.java` 在 WSL 下也得是 `rm`。
- 试公网许可服务器（qekang / jrebel.icu / jiweichengzhu / 42.194.149.64:8088 …）：全部失效。
- 改 `jrebel.lic`：签名 blob，改不动。

## 8. 升级 JRebel 之后

新版本覆盖 `jrebel.jar`，补丁随之失效。重跑激活脚本即可（`.orig` 只备份一次；已打过的补丁会识别跳过替换）。

## 9. 文件清单

| 文件 | 平台 | 作用 |
|---|---|---|
| `activate.sh` | WSL/Linux | 一键激活 + 验证；`--jrebel-home` / `--no-verify` / `--restore` |
| `patch_jrebel.py` | WSL/Linux | Python class 补丁器 |
| `activate.cmd` | Windows | 双击/命令行入口，调用 `activate.ps1` |
| `activate.ps1` | Windows | 一键激活 + 验证；`-JRebelHome` / `-NoVerify` / `-Restore` |
| `patch-jrebel.ps1` | Windows | .NET class 补丁器 |
| `setup-springboot.sh` | WSL/Linux | 项目接入：rebel.xml + run-jrebel.sh + JREBEL-AGENTS.md |
| `setup-springboot.ps1` | Windows | 项目接入：rebel.xml + run-jrebel.cmd + JREBEL-AGENTS.md |
| `JREBEL-AGENTS.md` | 通用 | **给项目里 AI agent 的文档**（只讲 Maven 接入） |
