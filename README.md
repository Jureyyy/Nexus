# Nexus 基础构建

当前仅验证工程和 IPA 流程。正式业务代码等待真实构建通过后开始。

## 环境与依赖

Windows 使用 Git、PowerShell 7.2+、GitHub CLI。脚本优先寻找项目上一级目录下的 .tools/gh/bin/gh.exe，也支持 PATH 中的 gh。GitHub Actions 使用 macos-26、Xcode 26、iPhoneOS SDK 26 或更高版本，以及运行器自带的 Python 3、zip 和 Apple 命令行工具。应用只依赖 SwiftUI 和系统框架。最低版本暂设 iOS 17，iOS 26 起调用原生 glassEffect。

Config/Nexus.xcconfig 中的临时标识符为 com.islandstudio.nexus。未添加 Entitlements、证书或描述文件。当前不需要麦克风和网络权限。

## 从 Windows 构建

首次在 Windows 使用 GitHub CLI 登录 GitHub.com，确保能写入工作流并运行 Actions。请在私有仓库所属账号确认免费额度及超额停止设置。每次执行前确认远程分支包含要构建的提交。推送不会自动产生构建费用。工作流仅接受主动触发。

在项目根目录运行以下命令，将 OWNER 替换成仓库所有者。

~~~powershell
./scripts/Receive-iOS.ps1 -Repo OWNER/Nexus -Workflow ios.yml -Branch main
~~~

指定已运行的编号可以继续下载，无须重复编译。

~~~powershell
./scripts/Receive-iOS.ps1 -Repo OWNER/Nexus -RunId 123456789
~~~

远端编译 Release 真机应用并校验标识符、arm64、签名状态和压缩包。Windows 脚本在系统下载目录中按流水线编号和时间创建子目录，保存 run.json、actions.log 和下载的产物。成功时查看 output/unsigned-ipa/Nexus-unsigned.ipa 和 output/build-log/build.log。失败时查看 analysis.txt 的提示和原始日志。远端产物保留 5 天。

## 安装与验收

核对本地 SHA-256 与远程 build.log 末尾的值。将未签名 IPA 传到 iPhone，在已有自签工具内选择本地证书和匹配的描述文件，保持标识符不变，重签后安装。若描述文件不匹配，请停止并核对。无需将密钥或密码交给构建服务。未签名 IPA 不能直接安装。

启动后应看到 Nexus 基础构建验证页。切换深浅色、退出并重启，检查偏好保存。iOS 26 检查玻璃按钮，旧版检查材质回退。真机安装、启动和视觉验收与远程编译是不同的测试。
