// Qwen Autofocus - reveal the Qwen chat view once, after a restart armed a resume.
//
// WHY AN EXTENSION AND NOT A SCRIPT. The wrapper relaunches the window and it comes back with the right
// saved layout and the right persisted conversation, yet no qwen daemon starts - the first view resolve
// attaches over ACP and never spawns `serve`. Driving the command palette from OUTSIDE VS Code does not
// do it either: on the 2026-12-11 23:25 fire both palette commands were "sent" to a live window handle
// and neither reached the editor, because a background process cannot reliably take the foreground and a
// just-started WSL window is not ready to answer. So the reveal happens inside the extension host, where
// there is no foreground question at all.
//
// It acts ONLY when the marker exists, which bin + the restart arm write and this deletes afterwards, so
// an ordinary window start is never disturbed.
const vscode = require('vscode');
const fs = require('fs');
const os = require('os');
const path = require('path');

const STATE_DIR = process.env.TAC_SESSION_RESUME_DIR || path.join(os.homedir(), '.llm', 'session-resume');
const MARKER = path.join(STATE_DIR, 'resume-armed');
const LOG = path.join(STATE_DIR, 'autofocus.log');
const ATTEMPTS = 12;   // 12 x 5 s: a minute of poking, which covers a slow WSL load
const GAP_MS = 5000;

function log(line) {
    try {
        fs.appendFileSync(LOG, `[${new Date().toISOString()}] ${line}\n`);
    } catch (e) {
        // A log that cannot be written must not break the resume; the editor is the evidence.
    }
}

async function activate() {
    if (!fs.existsSync(MARKER)) {
        return;
    }
    log('marker present: revealing the Qwen chat view');
    // Two commands: VS Code's OWN container command reveals the sidebar view that hosts the chat, and the
    // extension's focusChat then targets the view itself. A fresh WSL window registers either slowly, so
    // the pair is repeated rather than sent once.
    for (let i = 1; i <= ATTEMPTS; i += 1) {
        for (const cmd of ['workbench.view.extension.qwen-code-sidebar', 'qwen-code.focusChat']) {
            try {
                await vscode.commands.executeCommand(cmd);
                log(`attempt ${i}: ${cmd} ok`);
            } catch (e) {
                log(`attempt ${i}: ${cmd} failed: ${e && e.message ? e.message : e}`);
            }
        }
        await new Promise((resolve) => setTimeout(resolve, GAP_MS));
    }
    try {
        fs.unlinkSync(MARKER);
        log('marker cleared');
    } catch (e) {
        log(`marker could not be cleared: ${e && e.message ? e.message : e}`);
    }
}

function deactivate() {}

module.exports = { activate, deactivate };
