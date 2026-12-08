# Study Stack

A macOS menu bar app for working through study guides. Snapshot a question and Claude's answer lands in a floating glass panel called the Stack.

## Install

Needs macOS 26 or later on Apple silicon, Xcode, [uv](https://docs.astral.sh/uv/), and a logged-in [Claude Code](https://claude.com/claude-code).

```sh
./build.sh
```

This installs `~/Applications/Study Stack.app` and opens it. The first snapshot asks for Screen Recording permission. Turn it on, then reopen the app. It also asks for access to the folder where macOS saves your screenshots, because the toolbar always saves there. Study Stack moves each snapshot it takes out of that folder and deletes it when you dismiss the card.

## Use

Click the stack icon in the menu bar:

- **Snapshot** opens the Cmd+Shift+5 toolbar. Select a question and press Capture.
- **Show Stack** brings the panel back after you close or minimize it.
- **Clear All** removes every card and stops anything still running. It's also at the bottom of the Stack.

The Stack isn't saved when you quit.

## How it works

- `StudyStack.swift` is the whole app: menu, capture and panel.
- `solve.py` sends one snapshot to Claude through the Agent SDK. The model is set at the top of the file.
- The agent's only tool is `run_python`, which it uses to check math. Scripts run in a sandbox with numpy, sympy, scipy and pandas, no network, and no access to your home folder beyond their own workspace.
- The Python environment lives in `~/Library/Application Support/StudyStack`. To add a library, put it in `requirements.txt` and run `build.sh` again.

`python solve.py --check` tests the sandbox without calling Claude.
