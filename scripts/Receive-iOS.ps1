#requires -Version 7.2
param(
 [Parameter(Mandatory)][ValidatePattern('^[\w.-]+/[\w.-]+$')][string]$Repo,
 [long]$RunId,
 [string]$Workflow,
 [string]$Branch,
 [string]$Artifact,
 [switch]$BundleGemini,
 [string]$OutputDirectory
)
$ErrorActionPreference='Stop'
$cli=Join-Path $PSScriptRoot '../../.tools/gh/bin/gh.exe'
if (!(Test-Path $cli)) { $cli=(Get-Command gh -CommandType Application).Source }
if (!$OutputDirectory) {
 $OutputDirectory=Get-ItemPropertyValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\User Shell Folders' -Name '{374DE290-123F-4565-9164-39C4925E467B}'
 $OutputDirectory=[Environment]::ExpandEnvironmentVariables($OutputDirectory)
}
if (!$RunId) {
 if (!$Workflow -or !$Branch) { throw '指定 RunId 或 Workflow 和 Branch' }
 $message=& $cli workflow run $Workflow -R $Repo --ref $Branch
 if ($LASTEXITCODE -ne 0) { throw '工作流提交失败，请检查账号、分支和 Actions 权限' }
 if (($message -join ' ') -notmatch '/actions/runs/(\d+)') { throw '请求已提交，但未返回运行编号。请使用 RunId 续传，避免重复构建。' }
 $RunId=[long]$Matches[1]
}
$dir=Join-Path $OutputDirectory "iOS-$RunId-$(Get-Date -Format yyyyMMdd-HHmmssfff)"
New-Item -ItemType Directory -Path $dir | Out-Null
Write-Host "https://github.com/$Repo/actions/runs/$RunId"
Write-Host $dir
$deadline=(Get-Date).AddHours(2)
do {
 $state=& $cli run view $RunId -R $Repo --json status,conclusion,headSha
 if ($LASTEXITCODE -ne 0) { throw "无法读取任务，请使用 -RunId $RunId 重试" }
 $run=$state | ConvertFrom-Json
 if ($run.status -eq 'completed') { break }
 if ((Get-Date) -gt $deadline) { throw "等待超时，远端可能仍在运行。使用 -RunId $RunId 续传" }
 Start-Sleep -Seconds 15
} while ($true)
$state | Set-Content "$dir/run.json"
& $cli run view $RunId -R $Repo --log *> "$dir/actions.log"
if ($LASTEXITCODE -ne 0) { Write-Warning '未获取完整 Actions 日志，请检查访问权限和日志保留期' }
if ($run.conclusion -ne 'success') {
 $rules=[ordered]@{
  '模拟器交互测试失败，请查看 simulator.log 中的断言位置和截图'='TEST FAILED|XCTAssert.*failed'
  '架构检查参数错误，请将可执行文件路径放在 -verify_arch 之前'='lipo: unknown architecture specification flag'
  '依赖或模块解析失败，请核对依赖版本和目标成员'='no such module|could not resolve package|missing package product'
  'SDK 或部署版本不兼容，请核对 Xcode 版本和 API 可用性检查'='only available in iOS|unable to find a destination|SDK cannot be located'
  '工作流尝试签名，请核对未签名构建参数'='requires a provisioning profile|requires a development team|No signing certificate'
  '链接失败，请检查库和目标架构'='undefined symbols|linker command failed'
 }
 $report=@("Run $RunId  $($run.conclusion)  $($run.headSha)")
 foreach ($key in $rules.Keys) {
  if (Select-String -LiteralPath "$dir/actions.log" -Pattern $rules[$key] -Quiet) { $report+=$key }
 }
 $report+=Select-String -LiteralPath "$dir/actions.log" -Pattern 'error:|##\[error\]|fatal:|failed|undefined symbols' | Select-Object -First 40 -ExpandProperty Line
 if ($report.Count -eq 1) { $report+='未识别具体原因，请查看任务详情和完整日志。' }
 $report | Set-Content "$dir/analysis.txt"
 & $cli run download $RunId -R $Repo -n build-log -D "$dir/output/build-log"
 if (Test-Path "$dir/output/build-log/build.log") {
  if (Select-String -Path "$dir/output/build-log/build.log" -Pattern 'Verified unsigned executable' -Quiet) {
   & $cli run download $RunId -R $Repo -n unsigned-ipa -D "$dir/TEST-FAILED"
   Write-Warning '未通过全部测试，单独保存的诊断版本不能视为测试通过。'
  }
 }
 throw "构建未成功，请查看 $dir/analysis.txt"
}
$options=@()
if ($Artifact) { $options=@('--name',$Artifact) }
& $cli run download $RunId -R $Repo -D "$dir/output" @options
if ($LASTEXITCODE -ne 0) { throw '下载失败，请检查产物名称和保留期' }
$ipas=@(Get-ChildItem "$dir/output" -Recurse -Filter '*.ipa' -File)
if ($ipas.Count -ne 1) { throw '需要唯一 IPA，请检查工作流或指定 Artifact' }
$ipa=$ipas[0]
$zip=[IO.Compression.ZipFile]::OpenRead($ipa.FullName)
try {
 $names=$zip.Entries.FullName
 if (!($names -match '^Payload/[^/]+\.app/Info\.plist$')) { throw '缺少应用 Info.plist' }
 if ($names -match '/(_CodeSignature/|embedded\.mobileprovision$)') { throw '发现签名目录或描述文件，请核对产物' }
} finally { $zip.Dispose() }
Get-FileHash -LiteralPath $ipa.FullName | Format-List
if ($BundleGemini) {
 if ($Repo -ne 'Jureyyy/Nexus') { throw '请仅对受信任的 Nexus 构建封装密钥。' }
 $digest=(Get-FileHash -LiteralPath $ipa.FullName).Hash
 $log=Join-Path $dir 'output/build-log/build.log'
 if (!(Test-Path $log) -or !(Select-String -LiteralPath $log -Pattern $digest -Quiet)) {
  throw '未能核对原始 IPA 校验值，已跳过密钥封装。'
 }
 & "$PSScriptRoot/Bundle-Gemini.ps1" -Ipa $ipa.FullName
}
