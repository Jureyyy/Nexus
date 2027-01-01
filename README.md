# Nexus · SwiftUI

当前工程提供问答界面、回顾与离线录音。

## 环境与依赖

Windows 使用 Git、PowerShell 7.2+、GitHub CLI。脚本优先寻找项目上一级目录下的 .tools/gh/bin/gh.exe，也支持 PATH 中的 gh。GitHub Actions 使用 macos-26、Xcode 26、iPhoneOS SDK 26 或更高版本，以及运行器自带的 Python 3、zip 和 Apple 命令行工具。应用依赖 SwiftUI、PhotosUI、ImageIO、AVFoundation、Speech 和 FoundationModels 系统框架，无第三方包。最低版本暂设 iOS 17，iOS 26 起调用原生 glassEffect。

Config/Nexus.xcconfig 中的临时标识符为 com.islandstudio.nexus。未添加 Entitlements、证书或描述文件。录音和转录会按需请求麦克风及语音识别权限。Search 通过 Gemini Interactions API 提交单次问题及可选照片。录音处理始终离线。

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

## 本地封装 Gemini 版本

从受信任的 Jureyyy/Nexus 构建下载时可加 `-BundleGemini` 参数，自动校验原始包并在本机封装。GitHub 构建仅提供无密钥的基础包，供开发测试。核对基础包哈希后，将专用密钥放在仓库外的 .tools/gemini.key，运行以下命令并替换路径。

~~~powershell
./scripts/Bundle-Gemini.ps1 -Ipa 'C:\路径\Nexus-unsigned.ipa'
~~~

同目录生成 Nexus-Gemini-unsigned.ipa。封装后的哈希不同于原始包。仅在可信设备上安装，此包内的密钥可提取，不能公开发布。泄漏后请在 Google AI Studio 撤销并替换密钥。不要提交包含密钥的 IPA 或密钥文件。

## 安装与验收

核对基础包 SHA-256 与远程 build.log 末尾的值。将未签名 IPA 传到 iPhone，在已有自签工具内选择本地证书和匹配的描述文件，保持标识符不变，重签后安装。若描述文件不匹配，请停止并核对。无需将密钥或密码交给构建服务。未签名 IPA 不能直接安装。

## 功能与验收清单

- 轻点左上星标后，顶部按钮隐藏。选择 Nexus Search 提问，选择 Nexus AI 查看回顾和记录。选中标记对应当前模式。点空白处关闭选择框。
- Search 加号打开系统照片选择器，支持单张照片、预览、替换和移除。发送后将问题和最长边不超过 2048 像素的 JPEG 存入本机 Application Support/SearchHistory。该目录排除系统备份。内置密钥版本仅在点发送或重试后将当前问题和可选图片交给 Google Gemini。应用不自动发送旧记录。未发送的文字保留为草稿，未发送的照片仅保留在内存中。
- 内置密钥版本使用 Gemini Helium。问答结果随对应记录保存在本机。未封装的开发包仅提供离线示例，模拟器测试使用本地响应。
- Review 初始留白。提交后的历史按时间倒序排列，点卡片查看原文和图片，确认删除会移除本机记录和附件。底栏可点击或拖动切换回顾与记录。iOS 26 的底栏及滑块使用无染色 Liquid Glass，旧系统使用材质回退。列表顶部渐隐。
- 记录页点击波形开始，再次点击暂停，点击播放符号继续。点击「保存」结束录音。回顾与记录共享录音控制条，来回切换不会自动结束。切到 Search 或进入后台会暂停，回到 Nexus AI 后可继续或保存。显示「已暂停」后，当前片段已写入本机。重启后可直接继续或保存。继续录音会新建片段，点保存后按顺序合并并校验时长，失败可重试。录制过程中尚未暂停就被强制终止时，最后一个未封口的片段可能无法恢复，之前暂停保存的片段会保留。已保存的卡片显示转录预览和播放按钮。点录音卡片进入详情，可播放、查看转录、重新处理或确认删除。长按卡片选「重命名」，也可在录音详情点击铅笔。名称与录音编号分开保存，兼容旧录音。
- 录音和转录保存在 Application Support/LocalRecordings，目录排除系统备份。卸载或更换签名可能导致数据丢失。设备需具备普通话端侧识别能力并已安装资源。总结依赖 iOS 26、支持的设备及可用的系统模型。离线能力不足时保留音频，可重试。长录音受系统识别与上下文限制。
- 在真机飞行模式检查转录、总结、权限拒绝、保存、重启和删除。模拟器无法取代真实麦克风、端侧资源和重签安装测试。

## 0.3.1 界面检查

- 问答和回顾详情按 Markdown 排版，复制和分享保留原文。测试使用本地构造的 Gemini 响应，不访问真实服务。
- 回顾与记录使用两列瀑布流，按实际高度将下一张卡片放在较短列。列表滚到屏幕底边，末尾保留可滚动的间距。
- 玻璃底栏与无描边滑块分层渲染。拖动可越过底栏边界，松手吸附到相应标签。减少动态效果开启时关闭滑块缩放和回弹。

## 0.3.2 Nexus Search

- 模型菜单只展示当前可用模型，按 34 pt 排列。「加入其他模型」暂未开放。
- 通过 Gemini Interactions SSE 接收文字增量。首段到达即展示，后续合并频繁更新。停止或断流会保留已显示的部分并允许重试。
- 顶部渐隐，底部输入栏悬浮。点回顾卡片查看图文详情，下滑关闭。
- 模拟器用分段返回的本地事件检查首段和最终 Markdown，真实网络响应时间需另行验证。

## 0.3.4 表格和图片

- Markdown 表格根据多行内容自适应行高，超宽时支持横向滚动。
- 在 Search 点待发送或已发送的照片可全屏预览，双击或双指缩放，放大后拖动查看，右上角关闭。预览仅读取本机数据。

## 0.3.5 回顾详情

- 封面和正文同步滚动。回到顶部后抵消向下回弹的位移，封面紧贴弹窗顶边，尺寸保持不变。
