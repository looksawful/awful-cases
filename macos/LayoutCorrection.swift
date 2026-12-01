import AppKit
import Carbon

// Use only the enabled native EN/RU layouts; do not enable or install sources.
struct LayoutCorrection {
    private let english: TISInputSource
    private let russian: TISInputSource
    private let enToRu: [Character: Character]
    private let ruToEn: [Character: Character]
    private static let englishIDs = ["com.apple.keylayout.ABC", "com.apple.keylayout.US"]
    private static let russianIDs = ["com.apple.keylayout.Russian", "com.apple.keylayout.RussianWin"]
    private static let enLetters = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
    private static let ruLetters = Set("абвгдеёжзийклмнопрстуфхцчшщъыьэюяАБВГДЕЁЖЗИЙКЛМНОПРСТУФХЦЧШЩЪЫЬЭЮЯ")

    private static func id(_ source: TISInputSource) -> String {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "" }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    static func enabled() -> LayoutCorrection? {
        let sources = TISCreateInputSourceList(nil, false).takeRetainedValue() as NSArray
        let current = id(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
        func choose(_ ids: [String]) -> TISInputSource? {
            let candidates = sources.map { $0 as! TISInputSource }.filter { ids.contains(id($0)) }
            return candidates.first { id($0) == current } ?? (candidates.count == 1 ? candidates.first : nil)
        }
        guard let en = choose(englishIDs), let ru = choose(russianIDs) else { return nil }
        return LayoutCorrection(english: en, russian: ru)
    }

    init?(english: TISInputSource, russian: TISInputSource) {
        self.english = english
        self.russian = russian
        guard let en = Self.keys(english), let ru = Self.keys(russian) else { return nil }
        var pairs: [(Character, Character)] = []
        for (key, character) in en {
            if let other = ru[key] { pairs.append((character, other)) }
        }
        func unique(_ pairs: [(Character, Character)]) -> [Character: Character] {
            Dictionary(grouping: pairs, by: { $0.0 }).compactMapValues { entries in
                let targets = Set(entries.map { $0.1 })
                return targets.count == 1 ? targets.first : nil
            }
        }
        enToRu = unique(pairs)
        var reverse = unique(pairs.map { ($0.1, $0.0) })
        for letter in Self.ruLetters where reverse[letter] == nil {
            // Prefer the main grave key when an ISO extra key duplicates ё.
            let alternatives = pairs.filter { $0.1 == letter }.map { $0.0 }
            if letter == "ё", alternatives.contains("`") { reverse[letter] = "`" }
        }
        ruToEn = reverse
        guard Self.enLetters.allSatisfy({ enToRu[$0] != nil }),
              Self.ruLetters.allSatisfy({ ruToEn[$0] != nil }) else { return nil }
    }

    private static func keys(_ source: TISInputSource) -> [Int: Character]? {
        guard let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        let layout = UnsafeRawPointer(bytes).assumingMemoryBound(to: UCKeyboardLayout.self)
        var keys: [Int: Character] = [:]
        for shifted in [false, true] {
            let modifiers = shifted ? UInt32(shiftKey >> 8) : 0
            // Main typing area, including ISO key when available. Skip dead/control keys.
            for code in 0...50 {
                var dead: UInt32 = 0
                var buffer = [UniChar](repeating: 0, count: 8)
                var length = 0
                let status = UCKeyTranslate(layout, UInt16(code), UInt16(kUCKeyActionDown),
                                            modifiers, UInt32(LMGetKbdType()),
                                            UInt32(kUCKeyTranslateNoDeadKeysMask), &dead,
                                            buffer.count, &length, &buffer)
                guard status == noErr, dead == 0, length == 1,
                      let scalar = Unicode.Scalar(buffer[0]),
                      !CharacterSet.controlCharacters.contains(scalar) else { continue }
                keys[code + (shifted ? 128 : 0)] = Character(scalar)
            }
        }
        return keys
    }

    // Reject mixed scripts and unrecognized letters rather than guessing the intended language.
    private func direction(_ text: String) -> Bool? {
        var en = false
        var ru = false
        for character in text {
            if Self.enLetters.contains(character) { en = true }
            else if Self.ruLetters.contains(character) { ru = true }
            else if character.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) }) {
                return nil
            }
        }
        return en == ru ? nil : en
    }

    func convert(_ text: String) -> String? {
        let hasLetter = text.unicodeScalars.contains { CharacterSet.letters.contains($0) }
        guard hasLetter else { return text }
        guard let toRussian = direction(text) else { return nil }
        let map = toRussian ? enToRu : ruToEn
        return String(text.map { map[$0] ?? $0 })
    }

    // Switch only after a confirmed edit, and only within the already enabled pair.
    func switchInput(afterConverting original: String) -> Bool {
        guard let toRussian = direction(original) else { return false }
        let current = Self.id(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
        let target = toRussian ? russian : english
        if current == Self.id(target) { return true }
        guard current == Self.id(english) || current == Self.id(russian) else { return false }
        return TISSelectInputSource(target) == noErr
    }
}

// Modifier gesture shared by local and global shortcut handlers. Never consume events or inspect typed characters.
struct LayoutChord {
    private enum State { case idle, candidate, armed, blocked }
    private var state = State.idle
    private let pair: NSEvent.ModifierFlags

    init(pair: NSEvent.ModifierFlags = [.option, .shift]) { self.pair = pair }

    mutating func flags(_ flags: NSEvent.ModifierFlags) -> Bool {
        let held = flags.intersection([.option, .shift, .command, .control, .function])
        if held.isEmpty {
            let fire = state == .armed
            state = .idle
            return fire
        }
        guard held.isSubset(of: pair) else { state = .blocked; return false }
        switch state {
        case .idle: state = held == pair ? .blocked : .candidate
        case .candidate: if held == pair { state = .armed }
        case .armed, .blocked: break
        }
        return false
    }

    mutating func cancel() {
        if state != .idle { state = .blocked }
    }
}

// No selection: only the contiguous token immediately before a caret at its end.
// Do not guess across whitespace, a partial word, or an active IME composition.
func layoutWordRange(in text: String, caret: Int) -> NSRange? {
    guard caret > 0, caret <= text.utf16.count,
          let end = String.Index(text.utf16.index(text.utf16.startIndex, offsetBy: caret), within: text),
          end == text.endIndex || text[end].isWhitespace,
          !text[text.index(before: end)].isWhitespace else { return nil }
    var start = end
    while start > text.startIndex {
        let previous = text.index(before: start)
        guard !text[previous].isWhitespace else { break }
        start = previous
    }
    return NSRange(start..<end, in: text)
}
