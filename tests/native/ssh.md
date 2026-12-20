# VS Code Remote-SSH 听写回归

在一次性 Windows 交互桌面单独运行。先按[用例说明](README.md)准备便携包和 Glass。使用全新用户目录、微软签名的 VS Code、Marketplace 的 Remote-SSH、Windows OpenSSH 客户端与只监听 `127.0.0.1` 的临时 SSH 测试端。仅限该作业的密钥和主机校验记录保存在临时目录，不使用真实账号，不向系统注册 SSH 服务。

```powershell
./tests/native/matrix.ps1 -Suite ssh
python -B tests/native/ssh-verify.py observations
if ($LASTEXITCODE) { throw 'Remote-SSH 证据不完整或检查失败' }
```

- 用临时远程 URI 打开仅含 `AB` 的随机文档。只读测试扩展记录活动编辑器 URI、远程类型、选区和保存状态，不能用本地 URI 的测试替代。
- VB-CABLE 播放两遍普通话录音。Alt + F2 开始和结束听写，观察前台、键盘焦点、鼠标和浮窗。在停止前检查已保存的正确前缀，结束后检查完整结果和标记 `7`。
- 要求 Remote-SSH 安装的 VS Code Server 实际建立 SSH 转发。通过独立的 OpenSSH 会话在测试前后各读一次原文件。核对获焦编辑器保存状态、光标和文件原文一致。
- 只收集 `Code-SSH.json`、`Code-SSH.png`、`Code-SSH-*.png` 和常规输入法准备记录。不要上传临时目录、密钥、原始连接日志或工作账号数据。
- 单独运行 `python -B tests/native/ssh-tests.py` 只验证判定逻辑，不能记入桌面通过数。

测试仅使用临时创建的空白 VS Code 配置与本次脚本生成的 AB 文档。新装 VS Code 的受限模式可能阻止 Remote-SSH 建立终端。脚本只在一次性测试配置中关闭工作区信任询问，结束后删除该配置。不要在日常工作目录中应用这一设置。连接超时先查看 `Code-SSH.png` 和 `Code-SSH-setup.png`。只有出现 `powershell` 和 `local-forward` 等事件，并且验证器确认独立 SSH 读回，才算覆盖远程文档。

这项测试覆盖单台 Windows 机器的真实 SSH 回环传输和远程扩展。无法代表两台电脑、Linux 远程端、真实网络延迟、远程终端、Kiro 登录界面或聊天输入区。

测试未预装服务端的干净桌面时，先由 VS Code 命令行查询构建编号，下载对应的微软 Windows Server 包，核对产品清单并确认文件存在。回环程序只保留分类后的诊断事件，如 bootstrap、local-forward、not-found。出现 authenticated、read 或 bootstrap 仍不算打开了远程文档，只有端到端校验通过才可计入。
