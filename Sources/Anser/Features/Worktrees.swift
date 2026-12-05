import AppKit
import AnserCore

extension PaneView {
    /// Git → New Tab in New Worktree…: check out a branch in its own folder and open a tab there.
    func promptNewWorktree() {
        guard !session.isRemote, session.gitBranch != nil, let gd = GitInfo.gitDir(for: session.cwd) else {
            flash("This folder isn't in a git repository"); return
        }
        guard let w = window else { return }
        let list = GitWorktrees.list(gitDir: gd)
        guard let main = list.first(where: \.isMain) else { flash("Worktrees need a repository with a working folder"); return }
        let current = session.gitBranch ?? ""
        let envFiles = GitWorktrees.localFilesToCopy(mainRoot: main.path)
        var fields: [FormSheet.Field] = [
            .init("branch", "Branch", .text(placeholder: "e.g. fix/login, or an existing branch", mono: true),
                  help: "A branch that exists is checked out as it is; a new name starts a new branch."),
            .init("base", "Start from", .text(placeholder: current, mono: true), value: current, help: "For a new branch."),
            .init("path", "Folder", .text(placeholder: "next to the repository", mono: true)),
        ]
        if !envFiles.isEmpty {
            fields.append(.init("copyEnv", "", .check(title: "Copy \(envFiles.joined(separator: ", ")) (git doesn't track \(envFiles.count == 1 ? "it" : "them"))"), value: "1"))
        }
        let f = FormSheet(title: "New worktree", message: "Work on another branch in its own folder, without stashing or switching here. It opens in a new tab.",
                          fields: fields, ok: "Create")
        func plan(_ v: [String: String]) -> (path: String, command: String, newBranch: Bool)? {
            let b = v["branch", default: ""].trimmingCharacters(in: .whitespaces)
            guard GitWorktrees.branchNameProblem(b) == nil else { return nil }
            var p = v["path", default: ""].trimmingCharacters(in: .whitespaces)
            if p.isEmpty { p = GitWorktrees.suggestedPath(mainRoot: main.path, branch: b) }
            p = (p as NSString).expandingTildeInPath
            if !p.hasPrefix("/") { p = ((main.path as NSString).appendingPathComponent(p) as NSString).standardizingPath }
            let isNew = !GitWorktrees.branchExists(b, gitDir: gd)
            return (p, GitWorktrees.addCommand(path: p, branch: b, newBranch: isNew, base: isNew ? v["base"] : nil), isNew)
        }
        f.validate = { v in
            let b = v["branch", default: ""].trimmingCharacters(in: .whitespaces)
            if let problem = GitWorktrees.branchNameProblem(b) { return problem }
            if let other = list.first(where: { $0.branch == b }) { return "“\(b)” is already checked out in \(PathDisplay.short(other.path))." }
            if let p = plan(v)?.path, FileManager.default.fileExists(atPath: p) { return "\(PathDisplay.short(p)) already exists. Choose another folder." }
            return nil
        }
        f.preview = { v in
            guard let p = plan(v) else { return nil }
            return (p.newBranch ? "New branch. " : "Existing branch. ") + p.command
        }
        f.present(over: w, focus: "branch") { [weak self] v in
            guard let self, let v, let p = plan(v) else { return }
            var cmd = p.command
            if v["copyEnv"] == "1", !envFiles.isEmpty {
                let from = envFiles.map { ShellLexer.escape((main.path as NSString).appendingPathComponent($0)) }.joined(separator: " ")
                cmd += " && cp -n \(from) \(ShellLexer.escape(p.path))/"
            }
            cmd += " && cd \(ShellLexer.escape(p.path))"
            Services.shared.record("git.worktree.add")
            // Its own tab, so git's output (and any checkout hooks) are there to see.
            AppDelegate.shared.openTab(cwd: main.path, run: cmd)
            _ = self
        }
    }
}
