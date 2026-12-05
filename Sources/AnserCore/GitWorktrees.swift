import Foundation

/// A repository's worktrees, read from its .git folder (no git process, so a
/// repo's config can't run anything), and the commands to add or remove one.
public enum GitWorktrees {
    public struct Worktree: Sendable, Equatable {
        public var path: String
        /// The checked-out branch, or nil when HEAD is detached.
        public var branch: String?
        /// The short commit when detached.
        public var detachedAt: String?
        /// The repository's own folder (not a linked worktree).
        public var isMain: Bool
        public var locked: Bool
        /// Its folder is gone (`git worktree prune` would drop it).
        public var missing: Bool

        public init(path: String, branch: String?, detachedAt: String? = nil, isMain: Bool, locked: Bool = false, missing: Bool = false) {
            self.path = path; self.branch = branch; self.detachedAt = detachedAt; self.isMain = isMain; self.locked = locked; self.missing = missing
        }

        /// The branch, or "detached at abc1234".
        public var title: String { branch ?? "detached at \(detachedAt ?? "?")" }
    }

    /// The shared .git folder for a (possibly linked) worktree's git folder.
    public static func commonDir(gitDir: String) -> String {
        let file = (gitDir as NSString).appendingPathComponent("commondir")
        guard let txt = try? String(contentsOfFile: file, encoding: .utf8) else { return gitDir }
        let p = txt.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = p.hasPrefix("/") ? p : (gitDir as NSString).appendingPathComponent(p)
        return (full as NSString).standardizingPath
    }

    /// Whether a git folder belongs to a linked worktree (not the main one).
    public static func isLinked(gitDir: String) -> Bool {
        commonDir(gitDir: gitDir) != (gitDir as NSString).standardizingPath
    }

    /// Every worktree of the repository a git folder belongs to, the main one first.
    public static func list(gitDir: String) -> [Worktree] {
        let fm = FileManager.default
        let common = commonDir(gitDir: gitDir)
        var out: [Worktree] = []
        func head(_ dir: String) -> (branch: String?, sha: String?) {
            guard let h = try? String(contentsOfFile: (dir as NSString).appendingPathComponent("HEAD"), encoding: .utf8) else { return (nil, nil) }
            let t = h.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.hasPrefix("ref: refs/heads/") { return (String(t.dropFirst(16)), nil) }
            return (nil, String(t.prefix(7)))
        }
        // The main worktree: the folder holding a non-bare repository's .git.
        if (common as NSString).lastPathComponent == ".git" {
            let h = head(common)
            out.append(Worktree(path: (common as NSString).deletingLastPathComponent, branch: h.branch, detachedAt: h.sha, isMain: true))
        }
        let wtRoot = (common as NSString).appendingPathComponent("worktrees")
        let names = ((try? fm.contentsOfDirectory(atPath: wtRoot)) ?? []).sorted()
        for name in names {
            let dir = (wtRoot as NSString).appendingPathComponent(name)
            guard let g = try? String(contentsOfFile: (dir as NSString).appendingPathComponent("gitdir"), encoding: .utf8) else { continue }
            var dotGit = g.trimmingCharacters(in: .whitespacesAndNewlines)
            if !dotGit.hasPrefix("/") { dotGit = ((dir as NSString).appendingPathComponent(dotGit) as NSString).standardizingPath }
            let path = (dotGit as NSString).deletingLastPathComponent
            let h = head(dir)
            out.append(Worktree(path: path, branch: h.branch, detachedAt: h.sha, isMain: false,
                                locked: fm.fileExists(atPath: (dir as NSString).appendingPathComponent("locked")),
                                missing: !fm.fileExists(atPath: path)))
        }
        return out
    }

    /// The worktree that holds `cwd`, if any.
    public static func containing(_ cwd: String, in list: [Worktree]) -> Worktree? {
        let c = (cwd as NSString).standardizingPath
        return list.filter { c == $0.path || c.hasPrefix($0.path + "/") }.max { $0.path.count < $1.path.count }
    }

    /// Whether a local branch exists.
    public static func branchExists(_ name: String, gitDir: String) -> Bool {
        let common = commonDir(gitDir: gitDir)
        if FileManager.default.fileExists(atPath: (common as NSString).appendingPathComponent("refs/heads/" + name)) { return true }
        guard let packed = try? String(contentsOfFile: (common as NSString).appendingPathComponent("packed-refs"), encoding: .utf8) else { return false }
        return packed.split(separator: "\n").contains { $0.hasSuffix(" refs/heads/" + name) }
    }

    /// Why a branch name won't do, or nil when it's fine (a short version of git's rules).
    public static func branchNameProblem(_ name: String) -> String? {
        if name.isEmpty { return "Type a branch name." }
        if name.hasPrefix("-") || name.hasPrefix("/") || name.hasSuffix("/") || name.hasSuffix(".") || name.hasSuffix(".lock") { return "That isn't a valid branch name." }
        if name.contains("..") || name.contains("//") || name.contains("@{") { return "That isn't a valid branch name." }
        let bad = CharacterSet(charactersIn: " ~^:?*[\\").union(.controlCharacters).union(.whitespacesAndNewlines)
        if name.unicodeScalars.contains(where: { bad.contains($0) }) { return "Branch names can't have spaces or ~ ^ : ? * [ \\." }
        return nil
    }

    /// Where a new worktree goes by default: next to the repository, named after it and the branch
    /// (`~/code/app` + `fix/login` → `~/code/app-fix-login`).
    public static func suggestedPath(mainRoot: String, branch: String) -> String {
        let parent = (mainRoot as NSString).deletingLastPathComponent
        let repo = (mainRoot as NSString).lastPathComponent
        let slug = branch.map { $0 == "/" || $0 == " " ? "-" : $0 }
        return (parent as NSString).appendingPathComponent(repo + "-" + String(slug))
    }

    /// `git worktree add …` for an existing branch, or a new one started from `base`.
    public static func addCommand(path: String, branch: String, newBranch: Bool, base: String?) -> String {
        let p = ShellLexer.escape(path)
        if newBranch {
            let b = base.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
            return "git worktree add -b \(ShellLexer.escape(branch)) \(p)" + (b.map { " " + ShellLexer.escape($0) } ?? "")
        }
        return "git worktree add \(p) \(ShellLexer.escape(branch))"
    }

    public static func removeCommand(path: String) -> String {
        "git worktree remove \(ShellLexer.escape(path))"
    }

    /// Files a fresh checkout won't have but a project usually needs to run (`.env`, `.env.local`…).
    public static func localFilesToCopy(mainRoot: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: mainRoot)) ?? []
        return names.filter { $0 == ".env" || ($0.hasPrefix(".env.") && !$0.hasSuffix(".example") && !$0.hasSuffix(".sample") && !$0.hasSuffix(".template")) }.sorted()
    }
}
