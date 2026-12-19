# Windows regression tests

Run `bash tests/build-windows.sh`. The shipping executable is build/ImeSolo.exe. Only the separate build/replay target replaces the microphone with a 16 kHz mono 16-bit PCM input.wav. It still loads the original engine, runs the tray event loop and sends Unicode input to a separate process. Use an isolated test desktop without an existing ImeSolo process.

- Place the matching runtime directory and input.wav beside the replay executable. For focus.exe use two recordings of “立法机关采纳了第二种意见。” separated by one second of silence. Set [Keys] Shortcut=369 in the test ImeSolo.ini (Alt+F2), start replay ImeSolo.exe and launch focus.exe. Exit code 0 requires text before stop, the exact final string between A and B, caret before B, unchanged focus and pointer, and a visible non-activating status popup. The test control subclasses Edit with Chromium class names. This is a regression harness, not a real Electron renderer.
- On native Windows use a clean replay directory without an INI and run tests/ide.ps1 separately with -EditorExe pointing to Code.exe or Kiro.exe, -ReplayDir pointing to that directory, and -Expected equal to the expected text. The script opens a unique disposable document and inserts an X after the result to verify the caret. Use a desktop without first-run dialogs or workspace prompts.
- Run UI.exe to exercise shortcut conflicts, persistence, modifier release, focus recovery and long edits.
- Run UpdateTest.exe in a clean writable directory with the new production exe named fixture.exe. fixture.txt has two lines, v1.6.0 and 12345 followed by byte length and sha256:lowercasehex separated by tabs. The harness stands in for the CLI and replaces its own running image. Compare the fixture to UpdateTest.exe and the original to UpdateTest.exe.previous. Check a sentinel ImeSolo.ini byte-for-byte.

The native observation scripts are for an isolated interactive Windows VM. Never run the desktop automation on a personal or shared workstation. They use real keyboard and mouse input.

- `tests/native/observe.ps1` expects a staged release in `pack/ImeSolo` and the test EXE in that directory. The VM sets up a virtual cable, plays two Mandarin utterances, tests six applications and runs a separate optional polish probe. The live test records a partial prefix, exact final text, caret marker and focus events. The 500 ms silent lead-in starts the virtual audio device. Check each JSON result. A successful collection alone is insufficient.
- `tests/native/vendor.ps1` installs the signed vendor package only on a fresh GitHub Windows VM. Put the built Glass.exe in build/ or the repository root. Default checks include TSF activation, pinyin, native settings, resource backup and byte-for-byte restore. `SHORT_DICT=1` limits navigation to dictionaries. `DICT_INSTALL=1` is an optional, disposable-VM-only computer dictionary test. There is no sign-in. Do not publish login QR codes.
- `tests/native/shortcuts.ps1` drives the shortcut recorder, a real occupied binding, test mode and tray menus. `REVIEW_AI=1` also downloads the optional local polish model on the VM.

For the combined run set CHECK_INSTALLED=1 and DICT_INSTALL=1 on a fresh hosted VM. The IDE checks then require the vendor TSF profile, a Chinese keyboard layout and an installed offline engine. The IME stays applied for this run only. The VM is discarded afterwards. The separate vendor test verifies restoration. Tests with no CHECK_INSTALLED flag use the portable runtime.

## 输入法浮窗与焦点

[原生 Windows 兼容性回归用例、运行步骤和判定规则](native/README.md)。只在隔离的测试桌面执行。
