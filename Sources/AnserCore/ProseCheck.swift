import Foundation

/// Text that reads like sentences rather than commands: a pasted email, note or chat
/// message. Run by the shell, its apostrophes and punctuation leave it waiting for a
/// closing quote or run stray words as commands.
public enum ProseCheck {
    /// `isKnown` says whether a word is a command, alias, function or builtin here.
    public static func looksLikeProse(_ text: String, isKnown: (String) -> Bool) -> Bool {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return false }
        var words = 0, sentenceLines = 0, commandLines = 0, proseMarks = 0
        for line in lines {
            let ws = line.split(separator: " ").map(String.init)
            words += ws.count
            let first = ws.first ?? ""
            if isKnown(first) || first.hasPrefix("#") || first.contains("=") || first.hasPrefix("$")
                || first.hasPrefix("./") || first.hasPrefix("/") || first.hasPrefix("~") || first.hasPrefix("-") {
                commandLines += 1
                continue
            }
            let plain = ws.filter { w in w.contains(where: \.isLetter) && w.allSatisfy { $0.isLetter || "'’,.;:!?-\"()".contains($0) } }
            if ws.count >= 3, Double(plain.count) / Double(ws.count) >= 0.75 { sentenceLines += 1 }
            if let last = line.last, ".!?,:".contains(last) { proseMarks += 1 }
            if line.range(of: #"[A-Za-z](['’](s|t|re|ve|ll|d|m))\b"#, options: .regularExpression) != nil { proseMarks += 1 }
        }
        // The very first word must not be a command, or it's a script with comments.
        let firstWord = lines[0].split(separator: " ").first.map(String.init) ?? ""
        guard !isKnown(firstWord), commandLines * 2 < lines.count else { return false }
        return words >= 6 && sentenceLines >= 1 && sentenceLines * 3 >= lines.count && proseMarks >= 1
    }
}
