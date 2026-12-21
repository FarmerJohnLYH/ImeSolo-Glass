# 讯飞输入法与听写浮窗回归

[1.8.0 RC3 启动窗口](results/1.8.0-rc.3.md) · [1.8.0 RC2 停止听写专项](results/1.8.0-rc.2.md) · [1.8.0 权限、焦点及远程回归](results/1.8.0-Windows.md) · [1.7.0 历史记录](results/1.7.0-Windows.md) · [1.6.1 评审批注与验证](results/1.6.1-Windows.md) · [1.6.0 原生 Windows 验收记录](results/1.6.0-Windows.md) · [早期版本回归记录](results/2026-12-19.md) · [逐组校验程序](verify.py) · [判定器自测](test_verify.py)

只在一次性、可交互的 GitHub 托管 Windows x64 测试桌面上运行。测试会安装已签名的讯飞输入法 3.0.1756、VB-CABLE 驱动和指定的编辑器，改变此虚拟机的默认输入与麦克风设置，实际发送按键、移动鼠标并截屏。不要在工作机或个人账号下运行。不需要登录讯飞或 Kiro。

## 复跑

1. 在 Actions 打开 [ImeSolo portable regression](../../.github/workflows/desktop-observation.yml)，选择 **Run workflow**。选择 `release` 会在十台独立机器上运行 `startup`、`selfcheck`、`two`、`shortcuts`、`route`、`long`、`extra`、`levels`、`micstop`、`micnative`。`stop` 用 `rapid` 替换 `startup`。也可以单独选组。工作流只接受手动触发。
2. 发布回归先执行 `python tools/portable.py --check`，校验归档结构并逐字节对照 1.7.0 的 15 个听写运行文件。Linux 从源码编译、运行单元测试并生成辅助测试程序。Windows 解压仓库中的 1.8.0 便携包，实际运行包内程序。若要验证尚未打包的源码或补充用例，可使用 [扩展测试模板](desktop.yml.example)，该模板将解压后的主程序和外观工具换成现场编译的版本。
3. 下载该次的 observations 压缩包。检查每个 JSON、六阶段 PNG 及下方验收结果。测试前请核对工作流运行的提交、二进制 SHA-256 和软件版本。获取最新版编辑器时版本可能变化，下载、验签、启动或授权界面阻塞均须另记。
4. 只复查已有证据时，解压到本地，使用 Python 3.10 或更新版运行下列命令。校验器仅用标准库，报告目录须包含同一次运行的 vendor.json、vendor-committed.png、目标 JSON 和截图。失败和缺测的返回值均非零。

```sh
python tests/native/verify.py two observations
python -B tests/native/test_verify.py -v
```

复核整包时，在解压目录执行 `python -B replay.py`。它先校验 SHA-256，再调用同一份判定器重放所有组。返回 0 表示全部通过，1 表示仍有未通过或阻塞项，2 表示文件不全、校验异常或判定与归档不一致。程序不联网，也不会启动语音或控制键盘。

在上述隔离桌面已准备好 `pack/ImeSolo/ImeSolo.exe`、同目录原版 runtime 和仓库根目录的 `Glass.exe` 时也可以直接运行。入口只负责采集，校验环节决定是否通过。

```powershell
./tests/native/matrix.ps1 -Suite stress
python tests/native/verify.py stress observations
if ($LASTEXITCODE) { throw '回归未通过或证据不全' }
```

## 启动与重新打开

- 单独选择 `startup` 运行 [启动用例](startup.ps1)。只解压便携包，不安装讯飞或音频驱动。检查首次启动、窗口已开时重新启动、关闭后再启动、已有配置且后台运行时再启动。通过点位命中检查设置页没有被遮住，同时核对窗口和后台进程的归属、INI 散列、启动截图。启动测试不主动调用激活窗口的 API。
- 选择 `launch` 还会执行 `selfcheck`、`micstop`、`micnative`、`two`、`shortcuts`、`route` 和 `rapid`。两组麦克风测试在听写期间再次启动程序，输入焦点必须留在编辑区，且设置页不应出现。编辑器测试默认正常启动，然后切换到目标文档。仅在需要直接测后台入口的场景显式传 `--background`。

## 停止收音与转写

- `micstop`（离线）与 `micnative`（原版）使用真实 Windows 记事本和 VB-CABLE，依次测 Alt + F2、Esc、快速切换、外部强制隐藏、正常退出、强制结束测试进程。运行过程中不打开其他录音程序。
- 正常结束时先用中文录音确认上屏。各项都在第一次发现浮窗消失后重放录音，播放后再等 2.6 秒。每次采样读取默认输入端点全部 WASAPI 会话、浮窗状态、文档全文、焦点和原版面板。测试只读取隔离测试文档，不保存音频。
- 普通停止在「转写中」或隐藏时不得采到活动录音会话。强制隐藏或杀进程由外部发起，允许 750 毫秒释放，记录实际值。浮窗消失后不允许再改文档，静音后不允许复开。原版启动的瞬时失焦单独计数，停止前和重放后都必须聚焦在原编辑框。
- `bash test.sh` 在 Linux 上用模拟 WinMM 和真实 Worker 线程，覆盖开麦前、模型加载、首块处理时结束与取消，并检查尾音不会重复。

用对应便携包内的 ImeSolo.exe 复核两份原始记录。验证脚本只读取文件，不启动被测程序。

```sh
python tests/native/mic-stop-verify.py observations/mic-stop-local.json pack/ImeSolo/ImeSolo.exe local
python tests/native/mic-stop-verify.py observations/mic-stop-native.json pack/ImeSolo/ImeSolo.exe native
```

## 1.8.0 升级回归

- `shortcuts` 检查 404 × 449 DIP 设置面板、托盘菜单、冲突检测、浮窗开关和原版设置入口。用 `python -B tests/native/panel-verify.py observations build/ImeSolo.exe` 对照实测程序，确认已无润色入口、命令行与模型标记，关闭浮窗后仍能在记事本实时听写。此组还需保留托盘主菜单、子菜单、设置页和记事本的截图。
- `two` 在 VS Code 和 Kiro 的英文起始轮次中使用旧版开启过润色的配置。通过虚拟麦克风输入中文，核对转写原文、焦点、光标和语言恢复。程序须保留旧配置，不创建润色模型目录或日志。
- `route` 在旧配置上来回切换右键菜单入口，确认只改动用户选择的项目。

### Windows 权限、原版语音和 Kiro

- `levels` 在当前桌面以受限令牌创建中完整性测试进程，保留测试用户组 ACL。实测前台 Kiro 主窗口所有者和 ImeSolo 的完整性。两边同级时，应在 A 和 B 之间写出两遍原文并保留插入点。中到高时，应先显示明确的非激活提示，无解码器加载、焦点不变、文件不变。高到高用已经处于高完整性的进程测试重启参数，不自动接受 UAC。用 `python -B tests/native/levels-verify.py observations/levels.json build/ImeSolo.exe` 校验，`python -B tests/native/levels-tests.py` 覆盖 11 个反例。
- `baseline` 另外解包固定 SHA 的 1.7.0 比对。若旧版不能在高完整性 Explorer 中创建托盘，不得把启动失败算成已复现的写入失败，该组保持失败。
- `voice` 在一次性测试机的讯飞原版设置中选择「说话过程中上屏」。只使用公开录音，原版可能联网。全程记录前台及输入焦点事件、鼠标位置、两层原版语音窗的区域、自有浮窗和录音会话。全句允许分句处的句号变逗号，原始文本及标点是否完全一致单列。任何启动期焦点切换都视为失败。
- `kiro` 测试内置 Remote SSH，要求已连接 Linux 文档及终端。只在一台临时桌面创建 WSL1 Ubuntu、回环 SSH 与临时密钥。独立读取远端文本并核对标记位置。仅当远端标识、焦点、音频前缀、终稿和标记均正确时通过，可运行 `python -B tests/native/kiro-verify.py observations build/ImeSolo.exe` 复核。
- `kirounc` 供比较。Kiro 直接打开 WSL 共享路径。集成终端使用 Windows OpenSSH 到 Ubuntu 的测试接收端。两路都读回 Linux 文件。此组不覆盖 Kiro 内置的远程扩展，也不覆盖未登录的对话框。

- `chrome` 在单击语言圆钮后保持指针位置 300 毫秒，单独验证中英文两种起始语言。保留原有 `extra` 中点击后立即移开指针的用例和所有相同断言。`followup` 并行运行此对照和内置 Kiro 远程测试。

## 1.6.1 增补用例

- [设置入口切换](route.md) 检查圆钮右击、托盘两个独立入口、重启、只读配置和未安装回退。
- [原版语音联网对照](cloud.md) 用全新桌面、未登录的官方进程和公开测试录音。附加网络规则仅在独立临时机针对该语音进程生效。
- [词库及纠错](lex.md) 在未登录的临时机验证新增、实打、删除、分类词库和纠错开关，避免污染个人词库。
- [VS Code Remote-SSH](ssh.md) 只使用临时回环端点和临时文档。
- [Office 与显示器](display.md) 先检查真实应用与显示器。没有的环境列为阻塞。仅在明确允许的临时测试机选择 dual，单屏与办公应用探测请选择 display。
- [测试账号同步](account.md) 需要本人从手机明确授权，独立于无人值守作业。请勿把登录二维码或账户资料存入测试记录。

## 用例目录

| Suite | 真实目标 | 特有断言 |
| --- | --- | --- |
| two | VS Code、Kiro | 中文、英文各一次。检查默认语言、点击切换、听写、停止及插入标记。Kiro 若有登录遮罩，只能说明底层文档结果。 |
| extra | 记事本、Notepad++、Edge 和 Chrome 多行文本框 | 分别从中英文出发，另核对网页焦点和选区。 |
| rapid | VS Code、Kiro | 鼠标置于浮窗中心，连续十轮 Alt+F2 和 Esc，保持用户语言不变，最后完整听写。 |
| stress | VS Code、Kiro | 将指针置于浮窗中心，连续十轮 Alt+F2 启动和 Esc 取消。每轮检查穿透、无残留文字、语言一致。第五轮刻意用 Shift 改语言，随后再完成整段音频。 |
| long | VS Code | 68 次相同录音，310.097 秒。检查 5 分钟之后仍有前缀更新，最终 884 个字符含标点完全一致。 |
| orb | 记事本、原版设置 | 24 DIP、真实中英文键入、F9 结束与 Esc 取消、右键直达输入设置。独立采样两层原工具栏区域、中心窗口命中、浮球可见性。退出后验证还原。 |
| shortcuts | 快捷键设置 | 默认 F9，保存 Alt+F2，真实占用 Ctrl+Shift+Y、保留键 F12 均不覆盖旧键，试按后再改为 Ctrl+Shift+W，重开核对。 |
| editors | VSCodium、VS Code Insiders | 真实 Electron 编辑器和自动保存文档。 |
| classic | SciTE、Notepad4、Notepad3、Notepad2、AkelPad、WordPad | 核对前台进程、完整路径和文档标题，读取编辑控件或中间存盘。WordPad 用 RTF。 |
| web | Edge 单行、嵌套富文本，Chrome 可编辑区域、iframe、CodeMirror 5 | 真实浏览器的本地测试文档。Firefox 另用下一组单独验收。 |
| firefox | Firefox 单行输入 | 真正 End 键定位完成后再开始，额外校验 DOM 失焦记录、光标和最终值。 |
| office | LibreOffice Writer | 对 FODT 做阶段性存盘并解析 XML。 |
| more | Sublime Text、gVim | 隔离配置，检查真实写入。gVim 在插入状态运行。 |
| selfcheck | 免安装目录、更新及窗口测试 | 在隔离目录运行真实程序与独立更新测试，核对程序替换、旧版备份、保留配置、异常文件拒绝和中文路径。 |

## 对比按键事件

默认发送虚拟键码及对应的硬件扫描码。复现较早的自动化工具只传虚拟键码的场景时，在全新桌面执行以下命令。两种采集都必须通过相同的 10 轮语言、焦点、鼠标、录音与文本检查。不得把其中一种的结果记到另一种上。

```powershell
$env:IME_TEST_ZERO_SCAN='1'
./tests/native/matrix.ps1 -Suite stress
python tests/native/verify.py stress observations
```

## 必须保留的失败场景

- 浮窗在相邻两张截图之间短暂抢焦点，随后自动回到文档。即使文字最终正确，有前台事件或焦点事件仍须复查，不计为无事件通过。
- 第五轮在听写过程中按 Shift，第六轮起对比实际模式和图标。只要有一项不符合起始状态，保留当时和延迟采样。若仍在目标临时文档，追加输入 NIHAO 和空格，记录实际得到「你好」还是英文。诊断不会改变失败结论。
- 已确认的登录遮罩、首次启动条款、文件没打开等必须单列。不得将底层文档结果扩展为聊天框或可见编辑区通过。

## 每次语音测试的验收条件

- 真实应用中保留已安装的讯飞输入法作为键盘输入环境。听写从临时目录内的便携包加载，逐进程检查 EdgeEsr.dll 实际路径与 SHA-256，外部路径或缺失记录不计为通过。
- 在 two、rapid、stress 组停止与光标校验后，继续在同一文档敲 NIHAO 和空格，中文应写入「你好」，英文应写入「nihao 」并保留空格，均在 B 前。Kiro 仅报告底层文件。
- Firefox 使用原版浏览器的自动化测试配置和空白用户目录，分别在切换输入法前后验证真实 End 键。测试页只记录输入、选区和失焦事件。未验证日常配置的首次启动。

- WAV 来自 [AISHELL-2 示例 ID0012W0162](https://huggingface.co/spaces/k2-fsa/automatic-speech-recognition/resolve/main/test_wavs/aishell2/ID0012W0162.wav)，SHA-256 为 `aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912`。校验后由 WinMM 播放到 VB-CABLE，生产程序从虚拟麦克风捕获。短测重复两遍“立法机关采纳了第二种意见。”，总长 8.877 秒。
- 先在 AB 中间定位，按 Alt+F2 启动。浮窗要可见，停止前必须出现正确且不完整的前缀。再按 Alt+F2，核对含 A、B 的完整文档。在不重新定位的情况下键入 7，须落在末字与 B 之间。
- [Desktop.cs](Desktop.cs) 结合 WinEvent、GetGUIThreadInfo、指针坐标及各程序的实际内容检查。截图编号 01 到 06 分别为定位、开始、部分文字、停止、终稿及光标验证。转写阶段可能短于一帧。首写时延包括虚拟音频前导、识别断句和编辑器自动保存，不能当成屏幕首字延迟。
- [verify.py](verify.py) 交叉核对报告中的录音、程序指纹、阶段、焦点、文本、光标和图片。使用 [test_verify.py](test_verify.py) 确认伪造通过、缺图、错误焦点等负例会被拒绝。自测只检查校验器。
- 保留首次失败证据与修复后的重跑结果。不要把流程退出码、下载成功、浏览器通过或后台文件变化当作登录后 IDE 聊天框、远程开发或其他程序通过。不得上传账号会话、验证码、登录二维码或个人桌面截图。

`observe.ps1` 保留旧入口。可选的 `controls` 模式仅用于在临时记事本诊断输入法响应，不作为兼容性结论。驱动仅供独立测试，不随便携版分发。

### 1.6.1 已归档记录

下载 [Windows-1.6.1-Checks.zip](https://github.com/FarmerJohnLYH/linshi/blob/ime-review-20261219/ImeSolo/1.6.1/Windows-1.6.1-Checks.zip) 后，在本仓库根目录运行下列命令。原始记录与包的 SHA-256 见[本次结果](results/1.6.1-Windows.md)。无需 Windows、网络或登录信息。

```sh
python -B tests/native/replay-review.py Windows-1.6.1-Checks.zip
```

返回码 0 为全部满足，1 为检查失败或归档有误，2 为有条件未满足。账号同步、界面评审、候选栏截图比对不以重放脚本替代。云端专项会明确区分客户端停麦和断网后持续收音。
