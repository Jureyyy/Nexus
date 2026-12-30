# Nexus · SwiftUI

当前工程提供问答界面、回顾与离线录音。

## 环境与依赖

Windows 使用 Git、PowerShell 7.2+、GitHub CLI。脚本优先寻找项目上一级目录下的 .tools/gh/bin/gh.exe，也支持 PATH 中的 gh。GitHub Actions 使用 macos-26、Xcode 26、iPhoneOS SDK 26 或更高版本，以及运行器自带的 Python 3、zip 和 Apple 命令行工具。应用依赖 SwiftUI、AVFoundation、Speech 和 FoundationModels 系统框架，无第三方包。最低版本暂设 iOS 17，iOS 26 起调用原生 glassEffect。

Config/Nexus.xcconfig 中的临时标识符为 com.islandstudio.nexus。未添加 Entitlements、证书或描述文件。录音和转录会按需请求麦克风及语音识别权限。没有接入网络服务。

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

远端编译 Release 真机应用并校验标识符、arm64、签名状态和压缩包。Windows 脚本在系统下载目录中按流水线编号和时间创建子目录，保存 run.json、actions.log 和下载的产物。成功时查看 output/unsigned-ipa/Nexus-unsigned.ipa 和 output/build-log/build.log。模拟器日志与界面截图保存在 output/build-log 下。失败时查看 analysis.txt 的提示和原始日志。远端产物保留 5 天。

## 安装与验收

核对本地 SHA-256 与远程 build.log 末尾的值。将未签名 IPA 传到 iPhone，在已有自签工具内选择本地证书和匹配的描述文件，保持标识符不变，重签后安装。若描述文件不匹配，请停止并核对。无需将密钥或密码交给构建服务。未签名 IPA 不能直接安装。

## 功能与验收清单

- 首页点击左上星标，再点 Nexus Search 进入回顾。切换面板按设计标记目标。点击 Nexus AI 回到问答。点击顶部模型名更改选项并重启，检查选择是否保留。
- 输入「什么是Nexus AI？」查看设计中的本地示例和复制、分享、重新编辑入口。其他输入保留草稿并提示服务尚未配置。模型名称、Pro 标签不代表已接入服务。头像、加号及回顾示例没有扩展操作。
- 回顾展示 Figma 的图片和文字样例，不读取真实账户数据。在底部切换到记录，点击波形按钮，授权后录音，再次点击停止。进入后台或离开记录页也会停止录音。
- 录音文件和转录保存在应用的 Application Support/LocalRecordings 目录，目录排除系统备份。请在卸载或更换签名之前注意本地数据丢失风险。支持播放和确认删除。设备需具备普通话端侧识别能力并已安装资源。总结依赖 iOS 26、支持的设备及可用的系统模型。离线能力不足时保留音频，可重试。长录音受系统识别与上下文限制。
- 在飞行模式检查转录、总结、权限拒绝、保存、重启和删除。模拟器截图只能核对启动布局，无法验证麦克风、端侧资源可用性或重签安装。
