# Manual EN/RU layout correction

Scope: macOS layout correction, shared external replacement and shortcut settings.

## Research and decision

- [Yandex Punto Switcher for Mac](https://yandex.ru/soft/punto/mac/) and [Mac launch announcement](https://yandex.ru/company/news/2009-0702): manual correction of wrong-layout text is distinct from automatic language detection. Implement the manual action only.
- [Apple UCKeyTranslate](https://developer.apple.com/documentation/coreservices/1390584-uckeytranslate): physical key code, modifiers, keyboard type and Unicode layout data determine characters. Apple discourages using it for ordinary key events, but this operation must translate historical text between two layouts rather than handle a current key event. Read TIS layout data; do not activate or install layouts during lookup.
- [Apple event monitoring](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/EventOverview/MonitoringEvents/MonitoringEvents.html): local monitors observe events in this app; global monitors have different scope/permission requirements. Do not equate local gesture support with a free global shortcut.
- [Apple Services provider](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/SysServices/Articles/providing.html): return the transformed selection through the service pasteboard, not the general clipboard.

## Implemented

ABC/U.S. and Russian/Russian PC, from enabled sources. Physical key mapping for unshifted and shifted main keys; unsupported or mixed-script selections are refused. ISO duplicate lowercase ё uses the grave key as its canonical reverse mapping; ambiguous punctuation without a unique mapping is unchanged. No dictionary, global typing history, telemetry, or external dependency. The built-in editor converts a selection or the contiguous token immediately before a caret at its end. Option+Shift (default), Command+Shift, or Off is a saved choice for local and opt-in global use. The pair must be released without a third modifier, ordinary keypress or mouse/scroll action; events are passed through. Input source switches only after verified replacement in the local or supported external editor, and only between the existing enabled pair. The RTF service corrects selected text and does not change the active input source because host insertion cannot be confirmed.

## Acceptance

Run `sh tools/test-macos.sh` and `sh tools/build-macos.sh`. Native mapping, modifier state, last-token selection, styles and private RTF handler are covered. The opt-in external handler uses the same gesture and a guarded copy/transform/paste transaction for all five actions. It checks AX selection/focus, supports plain text, HTML, RTF and text-only RTFD, and verifies replacement before restoring the clipboard. It never consumes global events; other apps may also react to the same shortcuts. WASD shares a saved modifier preset: Control+Command+Shift (provisional default), Control+Shift (known app conflicts), Fn+Control (physical delivery unverified), or Off. Layout remains independent. Unconfirmed paste leaves a manual clipboard recovery option. Actual GUI gesture, Undo, system input-source switching, external editor compatibility and physical global delivery still require interactive acceptance. Use `sh tools/test-macos.sh --clipboard-live` with an active desktop for the disposable-editor copy/paste check. No changes to system shortcut or input-source configuration. Track in #49.

## Desktop gate

For clipboard changes, run the private-board regression suite and test the installed build in a disposable Notes document and a browser/editor. Compare bold, links, paragraphs, Undo and the previous clipboard; a correct text value alone is not evidence of formatting fidelity. Refuse attachments, unsupported rich payloads and plain-only copies from known rich editors. For shortcut changes, check the whole WASD chord against documented and configured shortcuts, then physically test all four keys with one hand. Keep two modifiers where possible and never exceed three. Verify installed bundle build number and binary hash against the tested build after each update. Report blocked live checks separately from automated passes.
