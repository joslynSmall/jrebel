# 给 AI agent 的说明：把 JRebel 接入这个 Maven / Spring Boot 项目

本机已经装好了 JRebel agent（`jrebel.jar` + 原生库）。你的任务只是**把它接到当前项目**，不需要安装或改动 agent 本身。

请直接动手改文件，不需要问用户。

## 1. 找到 agent 库

Linux / WSL：

```bash
ls -d "$HOME/.local/opt"/jrebel-*/lib/libjrebel64.so "$HOME"/.jrebel/jrebel-*/lib/libjrebel64.so 2>/dev/null | head -1
```

Windows（PowerShell）：

```powershell
Get-ChildItem "$env:USERPROFILE\.local\opt\jrebel-*","$env:USERPROFILE\.jrebel\jrebel-*" -Directory -ErrorAction SilentlyContinue |
  ForEach-Object { Join-Path $_.FullName 'lib\jrebel64.dll' } |
  Where-Object { Test-Path $_ } | Select-Object -First 1
```

记这个绝对路径为 `<AGENT>`。注意：2026.x 的 agent 是**原生库**，用 `-agentpath:<AGENT>` 启动，不是 `-javaagent`。

## 2. 为每个 Maven 模块生成 `src/main/resources/rebel.xml`

`rebel.xml` 告诉 agent 监控哪个 class 输出目录。**必须是绝对路径**（换机器或改项目路径时要重新生成）。
`<dir>` 用正斜杠，跨平台都认。

单模块（项目根直接是 Spring Boot 应用）：

```xml
<?xml version="1.0" encoding="UTF-8"?>
<application xmlns="http://www.zeroturnaround.com"
             xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"
             xsi:schemaLocation="http://www.zeroturnaround.com http://www.zeroturnaround.com/alderaan/rebel-2_0.xsd">
  <classpath>
    <dir name="/abs/path/to/project/target/classes"/>
  </classpath>
</application>
```

多模块：**每个**需要热重载的模块各生成一份，`<dir>` 指向该模块自己的 `target/classes`。
如果模块有 `src/main/webapp`，附加：

```xml
  <web>
    <link target="/">
      <dir name="/abs/path/to/module/src/main/webapp"/>
    </link>
  </web>
```

路径写到 `src/main/resources/rebel.xml`（构建时会被拷进 `target/classes`，agent 从那里读到）。

## 3. 生成启动脚本

`spring-boot:run` 默认 fork 子 JVM，`MAVEN_OPTS` 里的 agent 参数传不进去，必须用 `-Dspring-boot.run.jvmArguments`。

项目根生成 `run-jrebel.sh`（Linux/WSL）：

```bash
#!/usr/bin/env bash
set -euo pipefail
AGENT_ARG="-agentpath:<AGENT>"
MODULE_ARGS=()
if [ -n "${MODULE:-}" ]; then MODULE_ARGS=(-pl "$MODULE" -am); fi
exec mvn spring-boot:run \
  -Dspring-boot.run.jvmArguments="$AGENT_ARG" \
  -Dspring-boot.run.fork=true \
  "${MODULE_ARGS[@]}" "$@"
```

`run-jrebel.cmd`（Windows）：

```bat
@echo off
mvn spring-boot:run -Dspring-boot.run.jvmArguments="-agentpath:<AGENT>" -Dspring-boot.run.fork=true %*
```

（`chmod +x run-jrebel.sh`。多模块跑某个模块：`MODULE=svc-api ./run-jrebel.sh`）

## 4. 检查两个坑

- **spring-boot-devtools**：它的 restart classloader 会和 JRebel 抢重载。如果 pom 里有 `spring-boot-devtools`，提示用户注释掉（或启动时加 `-Dspring.devtools.restart.enabled=false`）。
- **IDEA 里直接 Run**：VM options 填 `-agentpath:<AGENT>`；不用改 pom。

## 5. 验证

```bash
./run-jrebel.sh          # 或 mvn spring-boot:run 带上面的 jvmArguments
```

启动后随便改一个方法里的字符串（如接口返回值），重新 `mvn -q compile`（**不要重启**），看控制台/接口是否立刻变化。变了就是接好了。

只看到启动横幅不算通过——必须看到运行时行为变化。

## 6. 边界

- `rebel.xml` 里是绝对路径，提交到仓库前考虑加进 `.gitignore`，或保留（团队同路径可用）。
- 改字段类型、改父类、改/删方法签名、改 pom —— JRebel 处理不了，需要重启。
- 不要把这个 agent 参数写进 `.mvn/jvm.config`（会影响所有 Maven 构建）。
- 生产构建和打包不要带 agent 参数。
