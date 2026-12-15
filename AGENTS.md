# AGENTS.md — JRebel 本机激活 Runbook

> 给 AI agent 的执行手册。目标：在**当前这台机器**上把 JRebel 装好、验证通过，并能接到 Spring Boot 项目里。
> 读完直接照做，不需要再向用户提问。

## 0. 环境事实（先核对，再动手）

| 项 | 值 |
|---|---|
| 系统 | WSL2 Ubuntu（`whoami` 一般是 `joslyn`） |
| JDK | OpenJDK 21（`/usr/lib/jvm/java-21-openjdk-amd64`） |
| Maven | 3.8.7（`/usr/share/maven`） |
| JRebel | agent **2026.3.0**，装在 `~/.local/opt/jrebel-2026.3.0/` |
| agent 形态 | **native**：`lib/libjrebel64.so`。2026.x 从 `-javaagent` 改成了 `-agentpath` |
| 许可 | 离线补丁（无许可服务器、无 .lic）。`~/.jrebel/jrebel.lic` 是 50 字节的过期残骸，不用管 |

核查命令：

```bash
ls -d ~/.local/opt/jrebel-* 2>/dev/null
ls ~/.local/opt/jrebel-*/lib/libjrebel64.so 2>/dev/null
java -version 2>&1 | head -1
```

## 1. 快速路径（已打补丁的机器：只做验证）

```bash
bash ~/code/github_me/idea/jrebel/apply_jrebel.sh
```

输出末行是 `[OK] 热重载生效，JRebel 已可用` 就完事，跳到第 4 节接项目。
不是 `[OK]` → 看第 6 节排查。

## 2. 从零安装（机器上还没有 JRebel）

```bash
mkdir -p ~/.local/opt && cd ~/.local/opt
curl -fLo jrebel.zip https://jrebel.com/software/jrebel/download/thanks/jrebel-latest.zip
unzip -q jrebel.zip && ls -d ~/.local/opt/jrebel-*
bash ~/code/github_me/idea/jrebel/apply_jrebel.sh        # 自动探测最新的安装目录
```

下载地址失效时，退回 Perforce 的直达链：
`https://update.zeroturnaround.com/jrebel/jrebel-latest.zip`（HTTP 头里带版本号时可据此判断真假）。

## 3. 它到底改了什么（改坏了好还原）

两处，缺一不可：

1. **`jrebel.jar` 里的许可闸门**
   `com/zeroturnaround/javarebel/ma.class` 的 `boolean a()Z` 是 valid 标志，`ll.b(Set)` 在应用每次重载前读它。
   补丁把它改成 `iconst_1; ireturn`（原指令 `aload_0; getfield; ireturn`，等长替换 + nop 补齐，Code 属性长度不变，其它一律不动）。
   执行者：`patch_jrebel.py`（纯 Python，解析常量池定位方法，不依赖 ASM/CFR）。

2. **`~/.jrebel/jrebel.properties` 清空**
   原来那条 `rebel.license.url=http://42.194.149.64:8088/...` 指向早已下线的公共许可服务器。留着的后果不是"许可失败"这么简单：许可初始化会 20s×3 超时，而重载管线在 `ll.d()` 上 `await` 这个 latch——
   **表现为日志里明明有 `Class changed 'X'` + `Proceed with N classes found`，代码却一行没变**。
   所以文件只保留 `rebel.properties.version=2`。

备份：`jrebel.jar.orig`、`~/.jrebel/jrebel.properties.bak-<时间戳>`。

## 4. 接到 Spring Boot 项目

```bash
bash ~/code/github_me/idea/jrebel/setup-springboot.sh /path/to/project
# 多模块只挂一个：  ... /path/to/project --module svc-api
```

会生成：

- 每个模块的 `src/main/resources/rebel.xml`（**绝对路径**指向 `<module>/target/classes`，换路径要重新生成）
- 项目根 `run-jrebel.sh`

启动：

```bash
cd /path/to/project && ./run-jrebel.sh
```

要点（踩过的坑）：

- `spring-boot:run` 默认 fork 子 JVM，`MAVEN_OPTS` 里的 agent 传不进去，必须用
  `-Dspring-boot.run.jvmArguments="-agentpath:.../lib/libjrebel64.so"`——`run-jrebel.sh` 已经这么写了。
- pom 里有 `spring-boot-devtools` 的话，它自己的 restart classloader 会和 JRebel 抢重载。要么注释掉依赖，要么 `-Dspring.devtools.restart.enabled=false`。
- IDEA 里跑：Run Configuration → VM options 填 `-agentpath:$HOME/.local/opt/jrebel-2026.3.0/lib/libjrebel64.so`。
- 纯 `java -jar` / 非 Spring Boot：`java -agentpath:<同上> -cp target/classes:... your.Main`，同样需要 `rebel.xml` 在 classpath 根。

## 5. 验证（唯一可信标准）

`apply_jrebel.sh` 第 4 步会自动做：起一个循环打印 `VER=Helper.tag()` 的 JVM，运行中把 `Helper` 改成返回 `BBB` 再重编译，看输出是否在运行中切换：

```
---- 结果（AAA 应在运行中切换成 BBB）----
      7 AAA
     99 BBB
[OK] 热重载生效，JRebel 已可用
```

手工验证等价做法：随便一个项目跑起来 → 改一个方法里的字符串 → `mvn compile`（不重启）→ 看控制台/接口返回是否变。
只看日志里的 "License acquired" **不算**通过，那只说明闸门被翻，不代表重载真的应用了。

## 6. 排查表

| 现象 | 原因 | 处理 |
|---|---|---|
| `java -javaagent:jrebel.jar` 后 JVM 直接退出，提示 `use -agentpath:.../lib/libjrebel64.so` | 2026.x 的 jar 只是 bootstrap 壳 | 改用 `-agentpath` |
| 日志有 `Class changed` / `Proceed with N classes found`，代码不生效 | 许可初始化 latch 被失效的许可服务器卡住（20s×3），重载线程在 `ll.d()` 等待 | 清空 `~/.jrebel/jrebel.properties`（第 3 节第 2 条） |
| 启动时干等 20~60 秒 | 同上，`rebel.license.url` 在超时 | 同上 |
| `Unable to connect to license server. (Server address: http://42.194.149.64:8088)` | 公共许可服务器已死 | 别去修它，删配置走离线补丁 |
| `License valid? false` / `License type: UNLICENSED` | 补丁没打上，或 jar 被升级覆盖 | 重跑 `apply_jrebel.sh`（幂等） |
| `[x] ma.a()Z not found` | JRebel 版本变化，类名/方法变了 | 用 `javap -p` 找打印 `License valid?` 的类（当前是 `ll`），顺藤到许可对象；补丁点仍应是"valid 布尔 getter" |
| 重载报 `ClassFormatError` / 字段类型冲突 | 改了字段类型、父类、删了方法 | JRebel 本来就有边界，这类改动要重启 |
| `rebel.xml` 里有路径但没监控 | 目录写错（少了 `/target/classes`）或模块没参与构建 | 重跑 `setup-springboot.sh --force` |
| Maven 构建变慢/带 agent | 把 agent 写进了 `.mvn/jvm.config` | 从 `.mvn/jvm.config` 删掉，改用 `run-jrebel.sh` |

诊断命令：

```bash
tail -50 ~/.jrebel/jrebel.log            # 重载管线
grep -a "License valid\|License type" ~/.jrebel/jrebel-licensing.log | tail
grep -a "Class changed\|Proceed with\|Reloading class" ~/.jrebel/jrebel.log | tail -20
```

关键判据：出现 `Proceed with N classes found` 之后，如果 `VER` 没变，**99% 是第 3 节第 2 条没做**。

## 7. 回滚

```bash
bash ~/code/github_me/idea/jrebel/apply_jrebel.sh --restore
```

等价的裸命令：

```bash
cp -p ~/.local/opt/jrebel-2026.3.0/jrebel.jar.orig ~/.local/opt/jrebel-2026.3.0/jrebel.jar
ls -1t ~/.jrebel/jrebel.properties.bak-* | head -1 | xargs -I{} cp -p {} ~/.jrebel/jrebel.properties
```

## 8. 不要再做的事

- 跑 `register.jpy.wang` 那份 `JrebelMain.java`。它调的
  `https://headless.zeroturnaround.com/public/api/registrations/add-jrebel-evaluation.php`
  已下线，任何 `jrebel-version` 都返回
  `{"status":-1,"content":"This JRebel version is no longer supported..."}`，
  `content` 为 null → `Base64.decode(null)` NPE，写不出 `jrebel.lic`。顺带：`del` 是 cmd 语法，WSL 要用 `rm`；
  那份代码还是 Swing GUI，无 X 会 `HeadlessException`。
- 去试公网许可服务器（`jrebel.qekang.com:8088`、`jrebel.icu`、`jrebel.jiweichengzhu.com`、`42.194.149.64:8088` …）。
  全部解析失败或拒连，逐个试纯属浪费轮次。
- 改 `jrebel.lic`。它是签名 blob，改不动也验不过。

## 9. 升级 JRebel 之后

新版本会覆盖 `jrebel.jar`，补丁随之失效。直接重跑：

```bash
bash ~/code/github_me/idea/jrebel/apply_jrebel.sh
```

`.orig` 只在缺失时备份一次；若新 jar 的 `ma.a()Z` 已是 `iconst_1`，脚本会识别并跳过替换。
若升级后 `[x] ma.a()Z not found`，按第 6 节最后那行找新的补丁点。
