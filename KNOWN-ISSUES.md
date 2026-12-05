# Known issues — macOS alpha

Global shortcuts are opt-in. Choose a WASD modifier preset in the Aa menu. No shortcut is guaranteed free in every app.

Things to watch for:

- Formatting loss was reported in Apple Notes. The HTML/RTF/RTFD fix still needs desktop testing in Notes and other rich editors. Unsupported formats are refused.
- VS Code and Cursor can copy the whole line when nothing is selected.
- Browser editors and large selections may need more time to process.
- Layout correction may not handle mixed English/Russian text or punctuation as expected.
- Undo and clipboard restoration still need real-world testing. If a paste cannot be confirmed, use Restore Previous Clipboard in the Aa menu.
- Terminals, read-only documents and password fields are not supported targets for now.

These are limitations and potential issues, not all confirmed bugs.
