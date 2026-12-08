# Product

<!-- impeccable:product-schema 1 -->

## Platform

macOS (native, menu bar)

## Stack
SwiftUI + AppKit app, Python helper running the Claude Agent SDK on the user's local Claude login.

## Users
One student working through study guides on a MacBook, with the guide open in another window.

## Product Purpose
Turn "screenshot a question, ask Claude, read the answer" into one menu bar action. Success is getting a checked answer without leaving the study guide.

## Operating Context
Snapshot from the menu bar, system Cmd+Shift+5 capture, then the answer lands in a floating panel (the Stack) over whatever is on screen.

## Capabilities and Constraints
- Reads question number, question text, details, tables and answer choices from the snapshot.
- Shows tables as tables, both in the question and when the answer is one.
- Each card shows the answer and a short why. The question is one click away.
- Anything involving math is checked by running Python before it is shown.
- Snapshot only: the agent has no access to files, the web or the shell.
- New cards go in the next spot at the end. Any card can be dismissed, and Clear All removes them all.
- The Stack can be minimized, closed and reopened from the menu bar.
- Assumption: the Stack is not saved after quitting.

## Product Principles
- The study guide stays the main window. The Stack never takes focus on its own.
- Answer first, reasoning second, source question on demand.
- Always show what state a question is in: thinking, checking, solved or failed.

## Accessibility & Inclusion
Assumption: follow system settings for appearance, Reduce Motion, Reduce Transparency and VoiceOver.
