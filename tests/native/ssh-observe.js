// UI-side observer for a single disposable document. No edit, focus or command APIs.
const vscode = require('vscode')
const fs = require('node:fs')
const path = require('node:path')

exports.activate = context => {
  const meta = JSON.parse(fs.readFileSync(path.join(__dirname, 'test.json'), 'utf8'))
  let previous
  const signals = new Set()
  const signal = name => {
    if (!signals.has(name)) {
      fs.appendFileSync(meta.log + '.status', name + '\n')
      signals.add(name)
    }
  }
  signal('activated')
  const inspect = () => {
    const editor = vscode.window.activeTextEditor
    if (vscode.env.remoteName === 'ssh-remote') signal('remote-session')
    if (!editor) return
    signal('editor-present')
    const doc = editor.document
    const uri = doc.uri
    if (uri.scheme === 'vscode-remote') signal('remote-document')
    if (uri.path.endsWith('/' + meta.name)) signal('fixture-present')
    if (uri.scheme !== 'vscode-remote' || uri.authority !== 'ssh-remote+imeqa' ||
        !uri.path.endsWith('/' + meta.name) || vscode.env.remoteName !== 'ssh-remote') return
    const ssh = vscode.extensions.getExtension('ms-vscode-remote.remote-ssh')
    const state = JSON.stringify({
      scheme: uri.scheme, authority: uri.authority, file: meta.name, remote: vscode.env.remoteName,
      text: doc.getText(), caret: doc.offsetAt(editor.selection.active),
      empty: editor.selection.isEmpty, dirty: doc.isDirty, focused: vscode.window.state.focused,
      extension: ssh && ssh.id, version: ssh && ssh.packageJSON.version
    })
    if (state !== previous) {
      fs.appendFileSync(meta.log, state + '\n')
      previous = state
    }
  }
  const timer = setInterval(inspect, 80)
  context.subscriptions.push({ dispose: () => clearInterval(timer) })
  inspect()
}
