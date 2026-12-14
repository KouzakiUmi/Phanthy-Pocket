# 共享 DSH Go 的 Ubuntu 与工作区

适用于 **Phanthy Pocket**。请使用 [最新公开版](https://github.com/KouzakiUmi/Phanthy-Pocket/releases/latest) 同一页的 APK 和两个脚本。CI 根据包内实际内容生成脚本校验值。手机 App 的共享配对仅支持 Phanthy Code（Codeo）。DSH Go 提供工作区和 Linux 工具链，独立 App 负责显示和输入。前端无需 DSH Go 主机密钥、私有目录权限或 Root。宿主已装的 Claude Code 和 Codex 也可以通过同一份 PCL 在宿主终端里使用。

## 思考深度

使用公开版附带的 pcl-share.sh 时，可把同版本的 pcl-variants.cjs 放在脚本旁，保留文件名与内容。脚本校验它的 SHA-256 后，从宿主 PCL 的本地目录中读取已有的思考档位，给 Codeo 提供临时配置。没有辅助文件时仍可启动，按 Codeo 原有配置显示。模型目录刚建立或刷新时，重新启动共享服务后再选择档位。此辅助配置不适用于独立运行的 Claude Code 或 Codex。

## 选择 Linux 环境

- 要复用 DSH Go 的工作区和工具链，在手机本机对话中打开「全部功能 → 终端」。先通过 `pwd` 确认当前项目路径。这里的命令需要在用户自己操作的终端执行，避免将配对串发到 AI 对话、诊断或共享日志。
- 也可以用 Termux 进入已准备的 ARM64 Ubuntu，例如 `proot-distro login ubuntu`。这样共享的是 Termux 自己的 Linux 环境。它不会自动获得 DSH Go 的私有目录。
- 这份脚本需要 Linux ARM64 glibc、Bash、Python 3 和 GNU tar。无需另装 Node.js，也不用再次运行 PRoot。
- 脚本通过绝对路径用 **Node.js 24.24.0** 运行原版 PCL 和脚本自己的本地辅助命令。DSH Go 原有的 Node 26、npm、终端配置和全局命令保持不变。在普通终端运行 `node --version` 仍可看到 26。

## 离线准备

把新版 `pcl-share.sh` 与 APK 放到 Linux 用户可读的目录。以下示例以 0.1.13 为例，安装时按实际版本替换文件名。应用版本和共享运行组件的目录版本可能不同。本版使用 Codeo 0.2.21，使用新版脚本和本版 APK 单独安装到 0.1.12 目录。若宿主仍运行旧版 Codeo 0.2.20 和协议 2，可沿用旧脚本配对，无需为了更新手机应用而重装宿主。安装过程中不会联网或下载依赖。

```bash
helper="$(realpath ./pcl-share.sh)"
bash "$helper" install ./Phanthy-Pocket-0.1.13-arm64.apk
bash "$helper" status
```

脚本逐个校验 `assets/runtime.tar.gz`、`assets/agents.tar.gz` 和 `assets/codeo.tar.gz`。它只从运行层取出 `opt/node/bin/node` 和 `opt/node/LICENSE`，再次校验这两个文件。然后在私人目录 `$HOME/.local/share/dsh-pcl/0.1.12/` 安装工具。它不会把 APK 中的 Ubuntu 解压到 DSH Go。校验不通过时不发布新目录。

若要升级原来的共享服务，请先保存任务，再在原终端按 Ctrl+C 停止服务，按以上步骤安装新版。旧版本目录保留。已装过 0.1.12 运行组件可直接执行 `status`。重新打开终端后需要再次设置 `helper`，也可直接使用脚本绝对路径。请用 `bash` 执行脚本，避免通过 `source` 修改当前终端环境。

状态输出应包含 `PCL 运行时  Node.js 24.24.0`，随后由官方 PCL 报告本地登录记录和程序路径。确认 `phanthy-codeo` 指向 `0.1.12/opt/pcl/codeo/node_modules/.bin/` 下的命令即可。PCL 可能同时列出其他工具是否已安装，不影响这份脚本。该检查不会验证服务端模型权限或网络。

## 用户主动授权后使用

以下操作会用到真实网络和个人账号。共享环境和独立版各自保留登录记录。共享环境内登录已经有效时不必重复登录。

```bash
bash "$helper" login
```

在系统浏览器打开 PCL 给出的官方地址，按它的提示把结果交回同一个终端。需要手动刷新当前账号的模型目录时，运行下面的命令。首次排查时也可先用它确认目录能否获取。

```bash
bash "$helper" models
```

`models` 直接调用官方 `pcl models`，会使用当前登录状态联网刷新目录，不启动本机服务。模型列表刷新成功也不能证明推理可用。如果服务启动失败，请先看此命令报告的错误，再排查网络、登录状态和账号模型权限。共享环境中的联网、模型权限和推理仍需在该宿主中确认。

需要查看账号、积分和额度时，在私有终端手动刷新。请勿把输出发到聊天或日志里。

```bash
bash "$helper" account
```

## 配对手机上的 Phanthy Code

切换到目标项目后启动 Phanthy Code。假定项目位于 `/root/workspace/my-project`，请按实际路径替换。

```bash
cd /root/workspace/my-project
bash "$helper" codeo
```

脚本运行 `pcl phanthy-codeo serve`，只监听 127.0.0.1，关闭 mDNS。官方 PCL 负责账号、模型目录、会话代理、统计以及刷新。首次启动可能联网获取模型目录。服务端可能按官方规则使用额度。

1. 保持终端页签开启，等到程序显示监听成功。脚本会先显示一行临时配对串。配对串以 `PCLO-` 开头，末位是字母 O。
2. 将整行粘贴到同一手机上的 Phanthy Pocket 共享环境配对入口。配对串包含端口和本机服务密码，可以在当前服务运行期间重复使用。它具有该服务的操作权限，请勿外传、截图或保存在录屏中。粘贴后留意输入法、终端回滚和剪贴板历史。
3. 在工作台核对已选的项目。必要时手动选择与 `pwd` 一致的目录。终端的当前目录可能与客户端当前打开的目录不同。DSH Go 和 Phanthy Code 可以改动同一批文件，尽量避免并发修改同一文件。
4. 从前端返回只断开显示。停止服务要在原终端按 Ctrl+C。DSH 引擎停止、终端关闭或系统回收宿主均可能中断运行。重启后配对串会变更。

## 在宿主私有终端使用 Claude Code 或 Codex

进入目标项目，在同一个 Linux 用户的交互终端里按需选择一条命令。两者都通过上面登录的原版 PCL 启动，可能使用账号额度。输入和输出都在当前终端，脚本不会生成手机配对串。

| 要启动的程序 | 检查宿主命令路径 | 启动命令 | 缺少时查看官方说明 |
| --- | --- | --- | --- |
| Claude Code | `type -P claude` | `bash "$helper" claude` | [Anthropic 安装指南](https://code.claude.com/docs/en/setup) |
| Codex | `type -P codex` | `bash "$helper" codex` | [OpenAI Codex CLI 指南](https://developers.openai.com/codex/cli/) |

请先核实路径指向自己安装的官方程序。脚本只能检查宿主 `PATH` 中是否存在对应的可执行文件，无法验证程序来源。缺少命令时脚本会提示官方安装地址并退出，不自动安装、更新或修改宿主工具链。独立 App 私有环境里安装的程序不会自动出现在宿主。请直接执行表中的命令，脚本不接受额外参数。

## 退出共享环境的账号

先停止使用这个账号的程序和配对服务。确定要清除宿主当前 Linux 用户的 PCL 本地登录状态及相关缓存时，再执行下面的命令。这会影响共用该登录记录的所有程序。独立 App 私有环境中的登录记录单独管理。

```bash
bash "$helper" logout
```

## 文件与插件

脚本为程序单独设置 XDG 配置、缓存、数据和状态目录，位于 `$HOME/.local/share/dsh-pcl/` 下。PCL 登录仍由原版 PCL 在宿主中管理，默认目录为 `$HOME/.phanthy-code-launcher`。脚本不会复制 PCL 凭证。共享环境同一 Linux 用户可访问的文件仍可能被项目工具和插件读取。

插件优先放在项目的 `.phanthy-codeo/plugins/`，重启服务让新配置生效。使用 MCP 服务可以让多个程序分别连接同一个工具。只加载可信插件。插件是会运行的代码，工作目录并不构成权限隔离。

如果看到 HTTP 认证或版本错误，先核对脚本和 APK 版本、监听提示以及临时配对串。遇到官方登录、模型权限或额度问题，保留错误码，按官方提示处理。请勿共享授权链接、配对串或账号文件。
