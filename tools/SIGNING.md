# Windows 便携包发布签名

在受控的 Windows x64 签名机上运行。使用 Windows SDK 自带的 SignTool。要求当前 Windows 用户的「个人」证书存储中已有获准为本项目签名的代码签名证书和可用密钥。公网上分发时使用公开受信任的证书。密钥留在原来的令牌或密钥服务。仓库无需保存私钥、PIN 或口令。

## 操作

1. 从已审阅的提交检出两个完整 ZIP 以及 `portable/SHA256SUMS`。含 AI 的包需要 Git LFS。先核对版本及待签名文件来源。受信任的发布者应同时审阅打包的依赖项。
2. 在仓库根目录的 PowerShell 中指定证书指纹与签名服务商提供的 HTTPS RFC 3161 时间戳地址。

```powershell
Get-ChildItem Cert:\CurrentUser\My -CodeSigningCert | Select-Object Subject,Thumbprint,NotAfter
$thumb = Read-Host 'Certificate thumbprint'
$tsa = Read-Host 'RFC 3161 timestamp URL'
.\tools\Sign-Portable.ps1 -Version 1.7.0 -Thumbprint $thumb -TimestampUrl $tsa
.\tools\Sign-Portable.ps1 -Version 1.7.0 -Thumbprint $thumb -VerifyOnly
```

3. 工具核对输入包哈希和自有程序的一致性。仅签署 `ImeSolo.exe` 和 `Glass.exe`，保留第三方组件。证书指纹只用于选择 Windows 证书，文件摘要和时间戳摘要均使用 SHA-256。签名和时间戳通过验证后在 `build/signed` 生成两个 ZIP、同一份主程序的更新副本 `ImeSolo-3.0.1756.exe` 和新的 SHA256SUMS。使用 `-OutputDir` 指定其他未占用的输出目录。
4. 在干净的目标电脑上重新验签，核对预期的签名主体，检查实际下载和首次运行，再走发布流程。不要覆盖已发布的原始 ZIP、复用旧哈希或把未签名的更新混入签名发布。脚本不会自动上传文件、修改信任库或变更系统安全策略。签名成功也不能保证新文件立即具有 SmartScreen 信誉。

## 回归

在干净的 Windows SDK 测试机上检出 1.7.0 的原始 LFS 包，运行 `tests/native/signatures.ps1`。该测试检查原始文件确实未签名，验证未签名文件、错误的发布者和缺少证书时的失败处理，并以 Microsoft SDK 自带的已签名文件校验成功路径。实际签名和真实用户首次下载仍需用正式身份单独验收。

[Microsoft SignTool](https://learn.microsoft.com/windows/win32/seccrypto/signtool) · [SmartScreen 信誉说明](https://learn.microsoft.com/windows/apps/package-and-deploy/smartscreen-reputation)
