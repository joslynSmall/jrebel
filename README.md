# jrebel-setup

本机（WSL Ubuntu / JDK21 / Maven 3.8.7）JRebel agent 的离线激活与 Spring Boot 接入工具包。

**给 AI agent 的执行手册看 [`AGENTS.md`](AGENTS.md)** —— 里面是可直接照做的 runbook、排查表和回滚方式。

## 文件

| 文件 | 作用 |
|---|---|
| `apply_jrebel.sh` | 备份 → 补 `ma.a()Z` → 清失效许可服务器 → 热重载验证。支持 `--jrebel-home` / `--no-verify` / `--restore`，幂等 |
| `patch_jrebel.py` | 纯 Python 的 class 补丁器（常量池定位 + 等长替换），不依赖 ASM/CFR |
| `setup-springboot.sh` | 给项目生成 `src/main/resources/rebel.xml` 和 `run-jrebel.sh` |
| `AGENTS.md` | 给 agent 的 runbook（环境事实、步骤、验证、排查、回滚、别做的事） |

## 三条命令

```bash
# 1) 激活并验证本机 JRebel
bash ~/code/github_me/idea/jrebel/apply_jrebel.sh

# 2) 接到一个 Spring Boot 项目
bash ~/code/github_me/idea/jrebel/setup-springboot.sh /path/to/project

# 3) 带 JRebel 启动
cd /path/to/project && ./run-jrebel.sh
```

## 原理一句话

JRebel 2026.3.0 的许可判定是 `com/zeroturnaround/javarebel/ma.class` 里那个 `boolean a()Z`（重载前由 `ll.b(Set)` 读取），把它改成常量 `true` 即可；
同时必须清掉 `~/.jrebel/jrebel.properties` 里失效的 `rebel.license.url`，否则许可初始化的 20s×3 超时会卡住重载管线的 latch，出现「检测到类变化但代码不生效」。

试用注册接口（`register.jpy.wang` 那套脚本依赖的 `headless.zeroturnaround.com/.../add-jrebel-evaluation.php`）已经被官方下线，公网许可服务器也全部失效，别再往那个方向试。

## 已验证结果

```
---- 结果（AAA 应在运行中切换成 BBB）----
      7 AAA
     99 BBB
[OK] 热重载生效，JRebel 已可用
```
