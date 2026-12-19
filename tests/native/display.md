# Windows 显示器、缩放和 Microsoft Office

仅用于原生、一次性、可交互的 Windows 测试桌面。需要先按 `matrix.ps1` 准备 VB-CABLE、校验过的普通话录音、便携版、讯飞输入法和已验证的原版拼音输入。用与其他桌面测试相同的 PowerShell 进程执行 `./tests/native/display.ps1`，以保留已加载的 VendorProbe 类型。不要在个人电脑或已登录生产账号的桌面运行。

- `mso.ps1` 通过 COM 注册、App Paths、Office 安装目录和 PATH 查找 WINWORD.EXE、EXCEL.EXE。未安装的目标单独列为阻塞，不下载 Office 或接受激活许可。真实可用时，只创建临时的空白 DOCX 或 XLSX。Word 通过只读内容观察输入，Excel 使用 F2 单元格编辑、辅助功能读取和回车后实际存储值复核。不得把 LibreOffice 当成微软 Office 的验证结果。
- `display.cs` 枚举活动显示器，在不写入分辨率配置的情况下临时切换支持的更大模式。尝试使用 Windows 显示配置的相对缩放查询与设置，设备或系统版本可能不支持。仅在读到可用范围后尝试更大档位。结束时在 finally 中恢复缩放与分辨率并记录结果。不安装显示驱动。
- `display.ps1` 在各显示器上分别用原生记事本测试，在“启动”和“首段”两帧记录实际浮窗的 `GetDpiForWindow`、工作区、位置和大小。每次依旧检查 Alt+F2、焦点、光标、流式前缀、终稿、尾部标记 7、状态栏 24 DIP、引擎实际加载与六帧截图。只有实际读到高于 96 的浮窗 DPI 才覆盖高 DPI。只有在至少两个不同工作区分别写入文本并验证浮窗位置，才覆盖多屏。动态跨屏拖动或热插拔需另外测试。
- `display.json` 保存显示环境与还原结果，`mso.json` 保存 Office 探测结果。每个执行过的目标另存一份 JSON 和截图。若 Office 尚未激活、编辑控件不可读或显示设备不支持调节，不得宣称该目标通过。

在仓库根目录离线复核已有记录：

```sh
python -B tests/native/display-verify.py observations
python -B tests/native/display-test.py
```

验证器返回 0 表示所有目标均通过，1 表示失败或证据不完整，2 表示已执行项目通过且另有环境阻塞。后一个命令仅验证判定逻辑，不能代替桌面测试。
