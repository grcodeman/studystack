# Study Stack

A macOS menu bar app for checking your work on practice material. Snapshot a question you've worked through, then compare your answer with Claude's in a floating glass panel.

Built for study guides and practice problems, not graded work.

![The Stack floating over a study guide, with a completed table, a multiple choice answer and a third question in progress](docs/hero.png)

- **Snapshot from the menu bar.** It opens the same toolbar as Cmd+Shift+5, so you can select just the question.
- **The answer, then a short why.** The original question is one click away on every card.
- **Math gets checked.** Claude is told to verify calculations in Python before answering.
- **Tables stay tables,** both in the question and in the answer.
- **Your study guide stays open.** The Stack floats beside your questions, even when the guide is full screen, so you keep your place. You can resize, minimize or close it.

![Three dark mode panels: a question being checked with Python, a completed table, and an answer with its question open](docs/cards.png)

<sub>Images are rendered from the app's own views with sample questions. The glass effect is approximated.</sub>

## Install

You need:

- macOS 26 or later on Apple silicon
- Xcode
- [uv](https://docs.astral.sh/uv/)
- [Claude Code](https://claude.com/claude-code), logged in. Study Stack uses that login, so solving counts toward your Claude usage.

Then run:

```sh
git clone https://github.com/grcodeman/studystack.git
cd studystack
./build.sh
```

This installs `~/Applications/Study Stack.app` and opens it. Look for the stacked squares in the menu bar.

The first snapshot asks for two permissions:

1. **Screen Recording**, to take the snapshot. Turn it on, then quit and reopen the app.
2. **Your screenshot folder**, because the toolbar always saves there. Study Stack moves each snapshot it takes out of that folder.

## Use

Click the menu bar icon:

| Menu item | What it does |
|---|---|
| Snapshot | Opens the capture toolbar. Select a question and press Capture. |
| Show Stack | Brings the Stack back after you close or minimize it. |
| Clear All | Removes every card and stops anything still running. Also at the bottom of the Stack. |
| Quit Study Stack | Closes the app. Cards aren't saved. |

You can snapshot the next question while earlier ones are still thinking. New cards go at the bottom. If a table is wider than the Stack, scroll it sideways or drag the Stack wider.

## How it works

```
menu bar → capture toolbar → solve.py → Claude ⇄ run_python → card in the Stack
```

| File | Purpose |
|---|---|
| `StudyStack.swift` | The whole app: menu, capture, floating panel and cards |
| `solve.py` | Sends one snapshot to Claude through the Agent SDK and prints the result as JSON |
| `build.sh` | Sets up Python, then builds, signs, installs and opens the app |
| `requirements.txt` | Python libraries for the solver and for checking math |
| `PRODUCT.md` | What the app is for and the decisions behind it |

### Privacy and safety

- Snapshots are sent to Claude to be solved. The local copy is deleted when you dismiss the card, clear the Stack or quit from the menu.
- Claude gets one tool, `run_python`. It can't browse the web, run shell commands or open your files.
- Those Python scripts run in a macOS sandbox with no network. They can't read your home folder, apart from their own workspace and the Python install.

## Change things

Run `./build.sh` again after any change. It restarts the app, which clears the Stack.

- **Model:** `MODEL` at the top of `solve.py`.
- **How answers are written:** `PROMPT` in `solve.py`.
- **Python libraries:** add them to `requirements.txt`, and mention them in `PROMPT` so Claude knows they're there.

To test the Python sandbox without calling Claude:

```sh
"$HOME/Library/Application Support/StudyStack/venv/bin/python" solve.py --check
```

To solve an image without the app, replace `--check` with a path to a PNG.

## If something goes wrong

| Problem | Fix |
|---|---|
| A snapshot shows only your wallpaper, or the app keeps asking for permission | In System Settings, Privacy & Security, turn Screen Recording off and on for Study Stack, then reopen the app. |
| Nothing happens after you press Capture | In the toolbar, click Options and save to a folder such as Documents or Desktop. Screenshots need to be PNG, the macOS default. |
| "The solver isn't installed" | Run `./build.sh` again. |
| A card shows a login error | Run `claude` in Terminal and log in. |

## License

[MIT](LICENSE)
