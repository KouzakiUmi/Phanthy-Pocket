# 第三方组件与来源

Phanthy Pocket 为独立开发的第三方客户端。应用图标来自 PhanthyWork 的程序资源。Phanthy、Claude Code、Codex 等名称、标识和第三方程序由各自权利人持有。上游组件的许可仅适用于对应组件。

## PCL 与官方程序

| 组件 | 本次版本 | 来源与文件 |
| --- | --- | --- |
| Phanthy Code Launcher | 0.4.4 | [发布包](https://www.npmjs.com/package/phanthy-code-launcher/v/0.4.4) · [MIT 许可](third_party/PCL-LICENSE.txt) · [锁文件](packages/package-lock.json) |
| Phanthy Codeo | 0.2.21 | [发布包](https://www.npmjs.com/package/@phanthy/phanthy-codeo/v/0.2.21) · [MIT 许可](third_party/Codeo-LICENSE.txt) · [锁文件](codeo/package-lock.json) |
| Bun 与辅助工具 | Bun 1.3.14 | [Bun 许可](codeo/licenses/bun-LICENSE.md) · [fff 许可](codeo/licenses/fff-LICENSE) |
| Claude Code 与 Codex | 2.1.346 和 0.177.4 | [按需安装脚本](cli/install.cjs) · [Claude Code](https://www.npmjs.com/package/@anthropic-ai/claude-code) · [Codex](https://github.com/openai/codex) |

Claude Code 和 Codex 的平台二进制文件由用户选择安装后从上游取得。PCL、Codeo 和其他 npm 依赖的版本与完整性信息在对应的锁文件中。Codeo 的网页文件由 [资源表](web-map.json) 映射。应用自己的 [选项交接脚本](app/web-choice.js) 单独打包。

## Linux 运行环境

- [公开版运行层清单](https://github.com/KouzakiUmi/Phanthy-Pocket/releases/download/v0.1.12/runtime-sources.json) · [DSH Go v1.8.2 基础系统与原生库](https://github.com/ccch1mneyyy/dsh-Go/releases/tag/v1.8.2) · [提取与验证](runtime/public_runtime.py) · [归档制作](runtime/prepare_runtime.py)
- [Ubuntu Base 24.04](https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release/) · [安装包中记录的软件包、源包及版本](third_party/ubuntu-packages.tsv) · [GCC 运行库说明](third_party/gcc-runtime-copyright.txt)
- [Node.js 24.24.0](https://nodejs.org/dist/v24.24.0/) · [Node.js 许可](third_party/node-LICENSE.txt)
- [Termux PRoot](https://github.com/termux/proot) · [PRoot 许可](third_party/proot-COPYING.txt) · [Termux 构建配方](https://github.com/termux/termux-packages/tree/master/packages/proot)
- [libandroid-shmem](third_party/libandroid-shmem-copyright.txt) · [libtalloc](third_party/libtalloc-notice.txt)

Android 原生库来自 Termux 的 ARM64 包。PRoot 的 libtalloc 依赖名和 libtalloc 自身的 SONAME 已适配 Android 的库文件命名规则。Ubuntu 清单根据随包系统中的 dpkg 状态文件生成，只列出登记的软件包。其他手动放置的文件参见运行层来源记录。

## Flutter 与字体

Flutter 与 Dart 包版本见 [pubspec.lock](mobile/pubspec.lock)，随包许可信息保存在 APK 的 Flutter 资源中。Android 构建使用 [Gradle Wrapper](https://github.com/gradle/gradle)。

- [Noto Sans SC](mobile/font-licenses/NotoSansSC-VF.txt)
- [霞鹜文楷](mobile/font-licenses/LXGWWenKai-Regular.txt)
- [霞鹜新晰黑](mobile/font-licenses/LXGWNeoXiHei.txt)
- [Maple Mono NF CN](mobile/font-licenses/MapleMono-NF-CN-Regular.txt)
- [IPAex Gothic](mobile/font-licenses/ipaexg.txt)
