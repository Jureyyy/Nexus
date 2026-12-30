#requires -Version 7.2
# Run locally after downloading the unsigned, verified package.
param(
    [Parameter(Mandatory)][string]$Ipa,
    [string]$KeyFile=(Join-Path $PSScriptRoot '../../.tools/gemini.key')
)
$ErrorActionPreference='Stop'
$source=Get-Item -LiteralPath $Ipa
$credential=[IO.File]::ReadAllText((Resolve-Path -LiteralPath $KeyFile).Path).Trim()
if($credential -notmatch '^[A-Za-z0-9._-]{20,256}$'){throw '密钥格式不正确'}
$out=Join-Path $source.DirectoryName 'Nexus-Gemini-unsigned.ipa'
$temp=Join-Path $source.DirectoryName ([guid]::NewGuid().ToString()+'.tmp')
$resource='Payload/Nexus.app/NexusGemini.dat'
try {
    [IO.File]::Copy($source.FullName,$temp,$false)
    $archive=[IO.Compression.ZipFile]::Open($temp,[IO.Compression.ZipArchiveMode]::Update)
    try {
        if ($archive.GetEntry($resource) -or !$archive.GetEntry('Payload/Nexus.app/Nexus') -or
            ($archive.Entries.FullName -match '/(_CodeSignature/|embedded\.mobileprovision$)')) {
            throw '请选择原始的 Nexus 未签名 IPA'
        }
        $entry=$archive.CreateEntry($resource)
        $entry.ExternalAttributes=$archive.GetEntry('Payload/Nexus.app/Info.plist').ExternalAttributes
        $stream=$entry.Open()
        try { $stream.Write([Text.Encoding]::UTF8.GetBytes($credential)) } finally { $stream.Dispose() }
    } finally { $archive.Dispose() }
    $archive=[IO.Compression.ZipFile]::OpenRead($temp)
    try {
        $reader=[IO.StreamReader]::new($archive.GetEntry($resource).Open())
        try { if ($reader.ReadToEnd() -cne $credential) { throw '写入验证失败' } } finally { $reader.Dispose() }
    } finally { $archive.Dispose() }
    [IO.File]::Move($temp,$out,$false)
    Get-FileHash -LiteralPath $out | Format-List
} finally {
    $credential=$null
    if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
}
