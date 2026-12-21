// Local UI test extension. No insert, replace, command submission or simulated speech.
const vscode = require('vscode')
const fs = require('node:fs')
const path = require('node:path')
const meta = require('./fixture.json')
const base = '/home/imeqa/fixture/'
exports.activate = context => {
  const seen = new Set()
  function note(label) {
    if (seen.has(label)) return
    fs.appendFileSync(meta.events, label + '\n')
    seen.add(label)
  }
  note('ui-started')
  let previous, terminal
  const poll = () => {
    if (vscode.env.remoteName !== 'kiro-ssh') return
    note('kiro-ssh')
    const edit = vscode.window.activeTextEditor
    if (!edit) return
    const {document: doc, selection} = edit
    if (doc.uri.scheme !== 'vscode-remote' || doc.uri.authority !== meta.authority ||
        doc.uri.path !== base + meta.name) return
    note('fixture-active')
    const state = JSON.stringify({
      authority: doc.uri.authority, scheme: doc.uri.scheme, remote: vscode.env.remoteName,
      text: doc.getText().slice(0, 160), caret: doc.offsetAt(selection.active),
      empty: selection.isEmpty, dirty: doc.isDirty, focused: vscode.window.state.focused
    })
    if (state !== previous) {
      fs.appendFileSync(meta.log, state + '\n')
      previous = state
    }
    if (!terminal && fs.existsSync(meta.request)) {
      // The terminal accepts inert bytes only, never shell commands or a newline.
      terminal = vscode.window.createTerminal({
        name: 'ImeSolo test', cwd: doc.uri.with({path: base}),
        shellPath: '/bin/bash', shellArgs: ['-c', 'stty -icanon min 1 time 0 && exec cat > terminal.txt'],
        isTransient: true
      })
      context.subscriptions.push(terminal)
      terminal.show(false)
      note('terminal-requested')
    }
    if (terminal && terminal === vscode.window.activeTerminal) note('terminal-active')
  }
  const timer = setInterval(poll, 90)
  context.subscriptions.push({dispose: () => clearInterval(timer)})
  poll()
}
