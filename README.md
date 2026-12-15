# jrebel-setup

JRebel agent（2026.x）的 **Windows / WSL(Linux) 双平台一键激活** + **Spring Boot 项目接入** 工具包。

> 激活脚本含许可校验补丁，部分模型会拒绝执行——**激活由人手动跑一次**；之后 Spring Boot 接线可以直接把 `JREBEL-AGENTS.md` 丢给项目里的 AI agent。
> 完整 runbook、原理、排查表见 [`AGENTS.md`](AGENTS.md)。

## 1. 激活（人手动，一次）

```bash
# WSL / Linux
bash activate.sh
```

```bat
:: Windows：双击，或在 cmd 里
activate.cmd
```

两个脚本都做 5 步：探测安装目录 → 备份 → 给 `ma.a()Z` 打补丁 → 重置 `jrebel.properties`（清掉失效许可服务器）→ 起 JVM 实测热重载。

通过时输出：

```
---- 结果（AAA 应在运行中切换成 BBB）----
      7 AAA
     66 BBB
[OK] 热重载生效，JRebel 已可用
```

回滚：`bash activate.sh --restore` / `powershell -File activate.ps1 -Restore`。

## 2. 接入 Spring Boot 项目

```bash
# WSL / Linux
bash setup-springboot.sh /path/to/project
cd /path/to/project && ./run-jrebel.sh
```

```powershell
# Windows
powershell -NoProfile -ExecutionPolicy Bypass -File setup-springboot.ps1 C:\path\to\project
cd C:\path\to\project && run-jrebel.cmd
```

生成物：每模块 `src/main/resources/rebel.xml`、项目根 `run-jrebel.sh|cmd`、`JREBEL-AGENTS.md`。

或者不跑脚本，**直接把 `JREBEL-AGENTS.md` 贴给项目里的 AI agent**，它会自己生成 rebel.xml 与启动脚本。

## 3. 文件

| 文件 | 平台 | 作用 |
|---|---|---|
| `activate.sh` | WSL/Linux | 一键激活 + 验证（`--jrebel-home` / `--no-verify` / `--restore`） |
| `patch_jrebel.py` | WSL/Linux | class 补丁器（Python，纯标准库） |
| `activate.cmd` | Windows | 双击入口（`chcp 65001`，调 `activate.ps1`） |
| `activate.ps1` | Windows | 一键激活 + 验证（`-JRebelHome` / `-NoVerify` / `-Restore`） |
| `patch-jrebel.ps1` | Windows | class 补丁器（.NET，零依赖） |
| `setup-springboot.sh` | WSL/Linux | 项目接入 |
| `setup-springboot.ps1` | Windows | 项目接入 |
| `JREBEL-AGENTS.md` | 通用 | 给 Spring Boot 项目的 AI agent 的接入说明（不含许可内容） |
| `AGENTS.md` | 通用 | 总 runbook |

## License

[MIT](LICENSE) © 2026 joslynSmall

本项目用于本地开发 / 研究。JRebel 是 Perforce Software 的商标，本仓库与 Perforce 无关；使用前请自行确认适用场景的合规要求，风险自担。
