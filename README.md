# Phanthy Pocket

在 Android 手机上使用 Phanthy Codeo、Claude Code 和 Codex。Phanthy Pocket 用 Flutter 显示对话、工具调用和审批请求，三个程序均由官方 [Phanthy Code Launcher（PCL）](https://github.com/yizhixu/phanthy-code-launcher) 启动。

**独立开发的第三方测试版**，与 Phanthy 官方没有隶属关系。需要已有的 Phanthy 账号和相应的 CLI 权限。登录、模型权限与计费由官方程序及服务处理。

[下载 v0.1.12 ARM64 安装包](https://github.com/KouzakiUmi/Phanthy-Pocket/releases/download/v0.1.12/Phanthy-Pocket-0.1.12-arm64.apk) · [发布记录](https://github.com/KouzakiUmi/Phanthy-Pocket/releases) · [操作手册](docs/USAGE.md) · [共享工作区](shared/README.md) · [从源码构建](BUILD.md)

| 项目会话 | Claude Code 启动输出 | Codex 模型与思考深度 |
|:---:|:---:|:---:|
| <img src="docs/screenshots/session-drawer.png" alt="按任务与草稿查看项目会话" width="245"> | <img src="docs/screenshots/claude-phone12.png" alt="查看本机启动原文与模型" width="245"> | <img src="docs/screenshots/codex-model-status11.png" alt="对照当前轮与下一轮设置" width="245"> |

以上为 Flutter 使用模拟数据渲染的界面。实际命令、插件、模型与可用档位取决于当前项目和程序返回的目录。

## 第一次使用

1. 在 **Android 8.0 及以上、ARM64** 设备上安装 [Release](https://github.com/KouzakiUmi/Phanthy-Pocket/releases/tag/v0.1.12) 中的 APK。首次展开 Linux 环境需要额外空间。**公开版使用独立签名，无法覆盖此前的个人测试版。请保留原应用，先备份项目和数据。**
2. 打开应用，选择「独立运行」和「离线检查」。应用会在自己的私有目录中展开 Ubuntu、Node.js、PCL 与 Codeo。这个模式不需要 Root、Termux 或 DSH Go。
3. 通过 PCL 登录，选择项目目录，再启动工作区。新项目可以放在 `/root/workspace`。Claude Code 与 Codex 首次使用时会单独提示下载相应的官方 Linux ARM64 安装包。
4. 点输入栏的模型名或键入 `/` 查看能力。对话中的命令和工具可能修改项目，发送前请核对当前目录和权限。

已经在 DSH Go 或 Termux 的 ARM64 Ubuntu 里工作？可用 [共享脚本](shared/README.md) 在宿主中启动 Codeo，再在 Pocket 内配对。应用内共享模式仅连接同一手机上的 Codeo。Claude Code 和 Codex 也可在宿主终端通过 PCL 使用。

## 三个入口

| 程序 | 移动界面 | 可选入口 |
| --- | --- | --- |
| Codeo 0.2.21 | 会话、子代理、提问与审批、工具输出、文件和变更 | 原版网页、本机终端 |
| Claude Code 2.1.346 | 启动输出、斜杠命令、模型与思考深度、上下文和工具审批 | 备用终端，含原生历史选择器 |
| Codex 0.177.4 | 区分当前与下一轮设置、恢复历史、插话和审查 | 备用终端 |

三个入口共用独立环境内的 PCL 0.4.4 和项目目录。可按需调整界面字体、终端字体、字号、折行和主题。切回前台会重新核对本地进度，不会自动重发对话。系统终止进程后，未发送的草稿可能丢失。

### v0.1.12 的启动信息

从第一行滑到最后一行，或点「末尾」直接跳转。输入 `/output` 可再次查看、选择和复制已收集的启动文字与初始化字段。超长列表会标明省略数量。账号和连接凭据会被过滤。

<details>
<summary>查看启动输出末尾、模型选择器和深色工作区</summary>

<img src="docs/screenshots/claude-end12.png" alt="启动输出最后一段" width="230"> <img src="docs/screenshots/models.png" alt="按系列查找模型" width="230"> <img src="docs/screenshots/workspace-dark.png" alt="工作区深色模式" width="230">

</details>

## 下载与核验

- Android 包名为 `io.github.kouzakiumi.pcldesk`，版本代码为 `13`。
- [发布文件 SHA-256](https://github.com/KouzakiUmi/Phanthy-Pocket/releases/download/v0.1.12/SHA256SUMS.txt) 可与下载文件的校验值比对。
- 签名证书 SHA-256 为 `04d324931dea0920ab0fe8792572db43d6842e09d109f075d5766b1cc36037a2`。
- [GitHub Actions](https://github.com/KouzakiUmi/Phanthy-Pocket/actions/workflows/release.yml) 从公开来源获取并校验依赖，构建、测试、签名并发布 APK。Git 仓库不存放大型 Linux 归档和个人签名材料。详见 [构建与离线测试](BUILD.md)。

## 反馈与项目来源

[提交问题](https://github.com/KouzakiUmi/Phanthy-Pocket/issues) 时请说明手机系统、应用版本、使用的程序、复现步骤和实际表现。请勿上传登录凭据、配对串、私有项目内容或完整配置。

- [Flutter 界面](mobile/lib) · [Android 启动器](app) · [PRoot 运行环境](runtime) · [CLI 适配](cli) · [测试](tests)
- [第三方组件、字体和许可说明](THIRD_PARTY.md)
- 工作区与移动交互参考了 [DSH Go](https://github.com/ccch1mneyyy/dsh-Go) 和 [cccodroid](https://github.com/greyoak111/cccodroid)。
