# ImeSolo 1.7.0 · WinGet 清单

`FarmerJohnLYH.ImeSolo` 是待提交的包标识。清单中的 GitHub 公开下载地址是预留地址，私有仓库的两个 ZIP 不作为社区源的下载地址。尚未公开主程序，也未提交微软社区源。

[私有仓库正式发布页](https://github.com/FarmerJohnLYH/ImeSolo-Glass/releases/tag/v1.7.0) 提供带听写资源的便携包。首次使用请选择 ZIP。只想试用完整功能时无需安装 WinGet。

## 包含内容

- 清单只指向 32 位主程序 `ImeSolo.exe`。其 SHA-256 与私有发布页更新附件 `ImeSolo-3.0.1756.exe` 相同。
- 离线听写需要另行安装讯飞输入法 3.0.1756。WinGet 的讯飞输入法条目中暂未核实 3.0.1756 可用，因此清单不会自动安装不同版本。
- 不含讯飞的 DLL 或模型、Glass.exe、AI 模型与推理组件。润色功能默认关闭。
- 使用 `imesolo` 命令启动。更新或卸载前，在系统托盘内退出 ImeSolo。
- 当前版本未作 Authenticode 代码签名。WinGet 的 SHA-256 校验与 Windows 发布者身份验证是独立的。

## 验证范围

在全新的 GitHub Windows Server 2025 测试桌面运行 [winget.ps1](../../tests/native/winget.ps1)。先对提交候选清单执行 `winget validate`，然后在一次性副本中仅替换安装 URL，用测试机回环地址提供同一份已校验的 EXE。WinGet 完成用户级便携安装后，测试验证命令别名、实际安装文件哈希、无相邻 runtime 目录、原版组件签名、中文音频识别和卸载清理。测试机临时启用本地清单，结束后关闭。开发者测试脚本不打包进分发程序。

## 提交前

公开发行需单独确认。公开仓库仅放主程序和使用说明。发布后必须从匿名会话下载正式 URL 并比对哈希，重新运行真实网络安装、解码和卸载测试。仅将本目录中 1.7.0 的四份 YAML 提交到微软仓库的 `manifests/f/FarmerJohnLYH/ImeSolo/1.7.0/`。待微软合并并同步社区源后，再验证公开的搜索与安装命令。

## 1.7.0 复测

[Windows 运行记录](https://github.com/FarmerJohnLYH/ImeSolo-Glass/actions/runs/50591317015) · [判定结果](../../tests/native/results/1.7.0/winget-local.json)

WinGet v1.11.510 对 1.28.0 清单格式及便携包的 Scope 字段给出警告，最终使用 1.10.0 格式，安装范围在命令行指定。四份清单均通过对应的 JSON Schema 和 WinGet 验证。安装、中文解码、卸载返回值均为 0，识别结果为“立法机关采纳了第二种意见。”。本地清单安装时的注册标识带有 DefaultSource 后缀，因此本轮卸载通过应用名 ImeSolo 精确匹配，卸载后确认程序和命令别名已移除。
