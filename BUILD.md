# 构建 Phanthy Pocket

## 准备环境

以下步骤用 Windows PowerShell，在仓库根目录执行。验证环境为 Python 3.12、Node.js 24、JDK 17、Android SDK 36、Build Tools 36.0.0、NDK 28.2.13676358 和 Flutter 3.47.7。目标架构为 ARM64。

配置 `ANDROID_HOME`、`FLUTTER_ROOT`、`JAVA_HOME`，并把 `java`、`javac`、`keytool`、`flutter`、`dart` 和 `node` 加入 PATH。脚本也支持 `ANDROID_SDK_ROOT`。可用 `DSH_ANDROID_LOCAL_REPO` 指向自己的本地 Maven 缓存。镜像配置见 `mobile/android`。

## 公开版构建

[Android release](.github/workflows/release.yml) 会在 `main` 收到 [mobile/pubspec.yaml](mobile/pubspec.yaml) 的版本变更时自动发布。只需要在准备好新版本时修改顶层的 `version` 字段，例如将 `0.1.13+14` 改成 `0.1.14+15`。加号前为版本名，后为 Android 版本代码，两者都需要按顺序递增。可选更新说明放在 `docs/releases/0.1.14.md`。将改动推到 `main` 后，无需另打标签或手动上传 APK。

只修改文档或其他源码不会触发发布。更改 pubspec 中的依赖时，如果版本号没变，检查任务会跳过构建。已发布的版本不会重复上传。若构建中断，可在 GitHub Actions 中重新运行原工作流，或选择 `main` 手动触发未发布的版本。已有同名草稿时，只有同一提交生成的自动发布草稿可以重试。

工作流在 Ubuntu 上从锁定的上游文件生成 Linux、PCL 和 Codeo 三个运行层，检查启动器、运行环境和界面后签名。它会核对 APK 的包名、版本、证书与内容，将文件放入 GitHub Release 草稿，核对每个附件的大小和 SHA-256 后再公开并生成标签。安装包、共享脚本、来源清单和校验值见 [最新发布](https://github.com/KouzakiUmi/Phanthy-Pocket/releases/latest)。

运行 `python -B -m unittest discover -s tests -p test_release.py` 可离线检查发布规则。在有标签的 Git 仓库中运行 `python -B -m ci.release` 可查询版本是否满足发布条件。两个命令均不会发布。

维护者须在 GitHub Actions Secrets 中配置 `POCKET_CI_KEYSTORE`（别名 pocket 的 PKCS12 文件的 Base64 值）和 `POCKET_CI_PASSWORD`（口令）。工作流用 `CERT` 固定公开版证书指纹。请勿把密钥、密码或 Base64 内容提交到仓库。自行构建使用自己的签名。

## 从上游准备运行层

以下命令从空目录开始准备 stage，无需已有的 Pocket APK。需要 curl，Linux 上还需要 dpkg-deb，Windows 使用系统自带的 bsdtar。

```powershell
python -B runtime/public_runtime.py
python -B packages/build.py
python -B codeo/build.py
python -B runtime/verify_runtime.py
python -B ci/share.py
```

基础系统取自 [DSH Go v1.8.2](https://github.com/ccch1mneyyy/dsh-Go/releases/tag/v1.8.2)，单进程运行层 `libtawcroot.so` 由 `runtime/tawcroot/build.py` 使用 NDK `28.2.13676358` 从固定的 [wmww/tawc](https://github.com/wmww/tawc) 提交构建。准备脚本校验原包和内部镜像，移除 DSH 的应用层及原有 Node，加入 Node.js 官方 Linux ARM64 24.24.0 与 Ubuntu libatomic。PCL 和 Codeo 由 npm 锁文件校验。共享安装使用 build 目录生成的脚本。

### 从已发布的 APK 离线恢复

也可从本次源码版本对应的 GitHub Release 获取原始 APK 和可信的 `SHA256SUMS.txt`，在空的 `stage` 目录下使用 `python -B from_apk.py <APK 路径> --checksums SHA256SUMS.txt` 恢复运行层，然后执行 `python -B runtime/verify_runtime.py`。脚本校验版本对应的整包摘要，仅提取运行层、原生库与许可文件。仓库中的 `tested-apk.sha256` 保留给首个公开版 0.1.12 的旧命令，后续版本使用随 Release 发布的校验清单。

## 构建和测试

```powershell
node --test tests/pty.test.cjs tests/supervisor.test.cjs tests/variants.test.cjs tests/conversation.test.cjs
javac -encoding UTF-8 -d build/notice-tests app/TaskNotice.java tests/TaskNoticesTest.java
java -cp build/notice-tests io.github.kouzakiumi.pcldesk.TaskNoticesTest
Set-Location mobile
flutter pub get
dart analyze lib test
flutter test --no-pub
Set-Location ..
python -B build_mobile.py --online
python -B tests/verify_apk.py
```

已有完整 Flutter、Gradle 和 Maven 缓存时可把 `flutter pub get` 改为 `flutter pub get --offline`，并从构建命令中去掉 `--online`。若只需要运行 Flutter 和 Node 的模拟测试，可以跳过运行层准备、检查与打包。

签名目录默认位于仓库上一级的 `local-signing`，也可以用 `POCKET_SIGNING_DIR` 指向仓库外的独立目录。首次构建会生成个人测试密钥及密码文件，务必妥善保管。自签名构建通常不能覆盖此仓库发布的原签名版本。请在独立设备或测试用户中验证，以免卸载导致数据丢失。

最终签名文件在 build/ 下。mobile/build 里的 Gradle APK 是中间文件，尚未加入 Linux、PCL 和 Codeo。build.py 为构建辅助库。以下命令在 mobile 目录下运行，可重新生成本版示例预览。

```powershell
flutter test --no-pub --dart-define=PREVIEWS=true --update-goldens test/pocket_test.dart test/ui014_test.dart test/settings_workspace_test.dart test/session_navigation_test.dart test/project_views_test.dart test/agent_chat_test.dart test/tool_runs_test.dart test/workspace18_test.dart test/session_panel19_test.dart test/rich_message19_test.dart test/usage19_test.dart test/navigation19_test.dart test/cli_controls10_test.dart test/codeo_slash10_test.dart test/selection11_test.dart test/cli_restore11_test.dart test/cli_startup12_test.dart
```




## 移动对话的离线验证

`tests/conversation.test.cjs` 和 `tests/pty.test.cjs` 使用模拟进程检查原版 PCL 参数、初始化、切换模型、命令、技能、历史、插话和停止。Flutter 测试使用平台通道及本机服务的测试数据。生成预览时不需要启动手机或配置账号。切勿将预览画面当成真实服务器响应。

`cli/conversation.cjs` 和 `cli/pty.cjs` 是应用自有的输入输出适配代码。前者使用原生程序的标准输入与输出，后者只在选择终端时启用。它们随 APK 打包，不会替换 PCL 或写入项目配置。升级后请检查 APK 的签名、版本、架构、官方归档及自有适配文件，确认没有包含个人密钥。

## 验证前后台切换、网页交接和旧环境更新

在仓库根目录下执行以下命令。Java 检查需要 JDK 17、Android 36 的 android.jar 以及 org.json 的独立 JAR。先设置 `ORG_JSON_JAR` 指向本机 org.json 文件。运行层升级测试由 `runtime/verify_runtime.py` 自动执行。它使用三份 APK 的 ZIP 元数据和电脑临时目录中的模拟文件。需要用真实安装包复核时，可向 `GuestCodeoTest` 依次传入 0.1.10、个人版 0.1.12、公开版 0.1.12 的路径。

个人版 0.1.12 和公开版的 PCL 与 Codeo 归档相同。两版的 Node.js 24.24.0 可加载段相同，个人版的 Ubuntu 证书和 Brotli 包版本较新。当前源码允许公开版直接复用这一组已验证的旧环境，保留用户安装的软件包。Codeo 单独更新时仍使用原有的回滚机制。无法识别的环境会保留在原目录中。此检查只处理应用内的 Linux 环境，Android 的安装签名检查由系统处理。

```powershell
$cp = "$env:ORG_JSON_JAR;$env:ANDROID_HOME/platforms/android-36/android.jar"
javac -encoding UTF-8 -cp $cp -d build/test-checks app/LocalPage.java app/WebChoice.java app/OfficialAssets.java tests/LocalPageTest.java runtime/Guest.java tests/GuestCodeoTest.java
$apk = python -B -c "from ci.release import CURRENT; print('build/' + CURRENT.apk)"
java -cp "build/test-checks;$cp" io.github.kouzakiumi.pcldesk.LocalPageTest $apk
java -cp "build/test-checks;$cp" io.github.kouzakiumi.pcldesk.GuestCodeoTest
```

原版网页测试需要本机 Chrome 与 playwright-core。可设置 `CHROME` 和 `PLAYWRIGHT_CORE` 分别指向可执行文件与模块目录。测试从签名 APK 提取 952 份网页文件，在桌面 Chrome 中拦截页面请求并使用模拟数据。包括中文路径、默认档位、已有会话、新草稿、网页选择回传和错误来源拒绝。此测试不启动账号或模型，也不覆盖 Android WebView 的实际生命周期。

```powershell
python -B tests/verify_web.py
```
