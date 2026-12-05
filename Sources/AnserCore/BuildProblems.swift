import Foundation

/// Finds compiler and linter errors in a failed command's output, so Anser can
/// list them and open each at its line.
///
/// Knows the TypeScript compiler, rustc/cargo, `go build`/`go vet`, ESLint,
/// Ruff/flake8 and every tool that prints `file:line:col: error: message`
/// (clang, gcc, swiftc/`swift build`, mypy and many more). Works through
/// wrappers like `npm run build` or `make` too.
public enum BuildProblems {
    public enum Severity: String, Sendable { case error, warning }

    public struct Problem: Sendable, Equatable {
        /// File as printed (often relative to the folder the command ran in).
        public var file: String
        public var line: Int
        public var column: Int?
        public var severity: Severity
        public var message: String
        /// The tool's code for it ("TS2322", "E0425", "no-unused-vars", "F401").
        public var code: String?

        public init(file: String, line: Int, column: Int? = nil, severity: Severity = .error, message: String, code: String? = nil) {
            self.file = file; self.line = line; self.column = column; self.severity = severity; self.message = message; self.code = code
        }

        /// "file:line:col" for opening.
        public var location: String { "\(file):\(line)" + (column.map { ":\($0)" } ?? "") }
    }

    public struct Report: Sendable, Equatable {
        /// What printed them ("tsc", "cargo", "ESLint"…), for headings.
        public var tool: String
        public var problems: [Problem]
        public init(tool: String, problems: [Problem]) { self.tool = tool; self.problems = problems }

        public var errors: Int { problems.filter { $0.severity == .error }.count }
        public var warnings: Int { problems.count - errors }

        /// "3 errors", "1 error, 2 warnings", "4 warnings".
        public var summary: String {
            func n(_ c: Int, _ w: String) -> String { "\(c) \(w)\(c == 1 ? "" : "s")" }
            switch (errors, warnings) {
            case (0, let w): return n(w, "warning")
            case (let e, 0): return n(e, "error")
            case (let e, let w): return n(e, "error") + ", " + n(w, "warning")
            }
        }
    }

    /// The most problems kept from one run.
    public static let limit = 500

    /// The problems in a failed command's output, or nil when there are none.
    public static func report(command: String, output: String) -> Report? {
        let text = TestFailures.stripANSI(output)
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        // `go build` heads each package's errors with "# example.com/pkg".
        let go = isGo(command) || lines.contains { $0.hasPrefix("# ") && $0.count > 2 && $0.count < 200 && !$0.dropFirst(2).contains(" ") }
        var found: [Problem] = []
        var tools: [String] = []
        func add(_ p: [Problem], _ tool: String) {
            guard !p.isEmpty else { return }
            found += p
            if !tools.contains(tool) { tools.append(tool) }
        }
        add(parseTSC(lines), "tsc")
        add(parseRust(lines), "cargo")
        add(parseESLint(lines), "ESLint")
        add(parseGCCStyle(lines), toolName(command) ?? "compiler")
        add(parseRuff(lines), "Ruff")
        if go { add(parseGo(lines), "go") }
        var seen = Set<String>(), out: [Problem] = []
        for p in found where seen.insert(p.location + "\u{0}" + p.message).inserted {
            out.append(p)
            if out.count >= limit { break }
        }
        guard !out.isEmpty else { return nil }
        // Errors first, in the order they were printed.
        out = out.filter { $0.severity == .error } + out.filter { $0.severity == .warning }
        return Report(tool: toolName(command) ?? tools.first ?? "build", problems: out)
    }

    /// Whether a command builds, type-checks or lints (so a passing run clears the list).
    public static func isBuildCommand(_ command: String) -> Bool {
        if toolName(command) != nil { return true }
        let words = command.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        let scripts: Set<String> = ["build", "lint", "typecheck", "type-check", "check", "tsc", "compile"]
        if let first = words.first.map({ ($0 as NSString).lastPathComponent }), ["make", "ninja", "xcodebuild", "gradle", "./gradlew", "gradlew", "mvn", "bazel"].contains(first) { return true }
        if let i = words.firstIndex(where: { ["npm", "pnpm", "yarn", "bun"].contains(($0 as NSString).lastPathComponent) }) {
            let rest = words[(i + 1)...].filter { $0 != "run" && !$0.hasPrefix("-") }
            if let s = rest.first, scripts.contains(s) || s.hasPrefix("build") || s.hasPrefix("lint") { return true }
        }
        return false
    }

    /// The tool a command clearly runs, if it's one Anser knows.
    public static func toolName(_ command: String) -> String? {
        let words = command.split(whereSeparator: { $0 == " " || $0 == "\t" }).map { ($0 as NSString).lastPathComponent.lowercased() }
        func next(_ prog: String) -> String? {
            guard let i = words.firstIndex(of: prog), i + 1 < words.count else { return nil }
            return words[i + 1]
        }
        if words.contains("tsc") || words.contains("vue-tsc") { return "tsc" }
        if words.contains("eslint") { return "ESLint" }
        if words.contains("ruff") { return "Ruff" }
        if words.contains("flake8") { return "flake8" }
        if words.contains("mypy") { return "mypy" }
        if words.contains("pyright") { return "pyright" }
        if let n = next("cargo"), ["build", "check", "clippy", "run", "b", "c"].contains(n) { return "cargo" }
        if words.contains("rustc") { return "rustc" }
        if let n = next("go"), ["build", "vet", "run", "install"].contains(n) { return "go" }
        if let n = next("swift"), ["build", "run"].contains(n) { return "swift build" }
        if words.contains("swiftc") { return "swiftc" }
        if words.contains(where: { ["clang", "clang++", "gcc", "g++", "cc", "c++"].contains($0) }) { return "compiler" }
        return nil
    }

    static func isGo(_ command: String) -> Bool { toolName(command) == "go" }

    // MARK: Parsers

    private static func match(_ pattern: String, _ s: String) -> [String?]? {
        guard let re = cache(pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } }
    }

    nonisolated(unsafe) private static var regexes: [String: NSRegularExpression] = [:]
    private static let lock = NSLock()
    private static func cache(_ p: String) -> NSRegularExpression? {
        lock.lock(); defer { lock.unlock() }
        if let r = regexes[p] { return r }
        let r = try? NSRegularExpression(pattern: p)
        regexes[p] = r
        return r
    }

    private static func sev(_ s: String?) -> Severity { s?.lowercased() == "warning" ? .warning : .error }

    /// `src/a.ts(12,5): error TS2322: …` and the pretty `src/a.ts:12:5 - error TS2322: …`.
    static func parseTSC(_ lines: [String]) -> [Problem] {
        lines.compactMap { l in
            if let m = match(#"^(\S[^()]*?\.[A-Za-z]{1,5})\((\d+),(\d+)\): (error|warning) (TS\d+): (.+)$"#, l)
                ?? match(#"^(\S.*?\.[A-Za-z]{1,5}):(\d+):(\d+) - (error|warning) (TS\d+): (.+)$"#, l),
               let f = m[1], let line = m[2].flatMap({ Int($0) }) {
                return Problem(file: f, line: line, column: m[3].flatMap { Int($0) }, severity: sev(m[4]), message: m[6] ?? "", code: m[5])
            }
            return nil
        }
    }

    /// rustc: `error[E0425]: message` then `  --> src/main.rs:4:5`.
    static func parseRust(_ lines: [String]) -> [Problem] {
        var out: [Problem] = []
        for (i, l) in lines.enumerated() {
            guard let m = match(#"^(error|warning)(?:\[([A-Za-z0-9_:]+)\])?: (.+)$"#, l), let msg = m[3] else { continue }
            for j in (i + 1)..<min(i + 4, lines.count) {
                if let loc = match(#"^\s*--> (.+?):(\d+):(\d+)\s*$"#, lines[j]), let f = loc[1], let line = loc[2].flatMap({ Int($0) }) {
                    out.append(Problem(file: f, line: line, column: loc[3].flatMap { Int($0) }, severity: sev(m[1]), message: msg, code: m[2]))
                    break
                }
                if match(#"^(error|warning)"#, lines[j]) != nil { break }
            }
        }
        return out
    }

    /// ESLint's default output: a file name line, then `  12:5  error  message  rule`.
    static func parseESLint(_ lines: [String]) -> [Problem] {
        var out: [Problem] = []
        var file: String?
        for l in lines {
            if !l.hasPrefix(" "), !l.isEmpty, match(#"^(/|\.{0,2}/?)\S*\.(js|jsx|ts|tsx|mjs|cjs|mts|cts|vue|svelte|astro)$"#, l) != nil {
                file = l
                continue
            }
            guard let f = file else { continue }
            if l.trimmingCharacters(in: .whitespaces).isEmpty { file = nil; continue }
            if let m = match(#"^\s+(\d+):(\d+)\s+(error|warning)\s+(.+?)(?:\s{2,}(\S+))?\s*$"#, l), let line = m[1].flatMap({ Int($0) }) {
                out.append(Problem(file: f, line: line, column: m[2].flatMap { Int($0) }, severity: sev(m[3]), message: m[4] ?? "", code: m[5]))
            }
        }
        return out
    }

    /// `file:line:col: error: message` (clang, gcc, swiftc, mypy without a column…).
    static func parseGCCStyle(_ lines: [String]) -> [Problem] {
        lines.compactMap { l in
            guard let m = match(#"^(\S[^:]*?\.[A-Za-z0-9+]{1,6}):(\d+)(?::(\d+))?: (?:fatal )?(error|warning): (.+?)\s*$"#, l),
                  let f = m[1], let line = m[2].flatMap({ Int($0) }), var msg = m[5] else { return nil }
            var code: String?
            // mypy puts its code at the end: "…  [arg-type]"
            if let c = match(#"^(.*?)\s+\[([a-z][a-z0-9-]+)\]$"#, msg), let body = c[1] { msg = body; code = c[2] }
            return Problem(file: f, line: line, column: m[3].flatMap { Int($0) }, severity: sev(m[4]), message: msg, code: code)
        }
    }

    /// Ruff and flake8: `app.py:3:8: F401 [*] message`.
    static func parseRuff(_ lines: [String]) -> [Problem] {
        lines.compactMap { l in
            guard let m = match(#"^(\S.*?\.pyi?):(\d+):(\d+): ([A-Z]+[0-9]+) (?:\[\*\] )?(.+)$"#, l),
                  let f = m[1], let line = m[2].flatMap({ Int($0) }) else { return nil }
            return Problem(file: f, line: line, column: m[3].flatMap { Int($0) }, message: m[5] ?? "", code: m[4])
        }
    }

    /// The Go compiler and vet: `./main.go:7:2: undefined: x`.
    static func parseGo(_ lines: [String]) -> [Problem] {
        lines.compactMap { l in
            guard let m = match(#"^(?:vet: )?(\S+\.go):(\d+):(\d+): (.+)$"#, l),
                  let f = m[1], let line = m[2].flatMap({ Int($0) }), let msg = m[4],
                  !msg.hasPrefix("error:"), !msg.hasPrefix("warning:") else { return nil }
            return Problem(file: f, line: line, column: m[3].flatMap { Int($0) }, message: msg)
        }
    }
}
