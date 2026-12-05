import Foundation
import XCTest
@testable import AnserCore

final class BuildProblemsTests: XCTestCase {
    func testTSC() throws {
        let out = """
        src/app.ts(12,5): error TS2322: Type 'string' is not assignable to type 'number'.
        src/util.ts:3:10 - error TS2304: Cannot find name 'foo'.

        Found 2 errors in 2 files.
        """
        let r = try XCTUnwrap(BuildProblems.report(command: "npx tsc --noEmit", output: out))
        XCTAssertEqual(r.tool, "tsc")
        XCTAssertEqual(r.problems.count, 2)
        XCTAssertEqual(r.problems[0], .init(file: "src/app.ts", line: 12, column: 5, message: "Type 'string' is not assignable to type 'number'.", code: "TS2322"))
        XCTAssertEqual(r.problems[1].location, "src/util.ts:3:10")
        XCTAssertEqual(r.summary, "2 errors")
    }

    func testRust() throws {
        let out = """
        \u{1B}[1m\u{1B}[31merror[E0425]\u{1B}[0m: cannot find value `x` in this scope
         --> src/main.rs:4:13
          |
        4 |     println!("{}", x);
          |                    ^ not found in this scope

        warning: unused variable: `y`
         --> src/lib.rs:2:9

        error: could not compile `demo` (bin "demo") due to 1 previous error; 1 warning emitted
        """
        let r = try XCTUnwrap(BuildProblems.report(command: "cargo build", output: out))
        XCTAssertEqual(r.tool, "cargo")
        XCTAssertEqual(r.problems.map(\.location), ["src/main.rs:4:13", "src/lib.rs:2:9"])
        XCTAssertEqual(r.problems[0].code, "E0425")
        XCTAssertEqual(r.problems[1].severity, .warning)
        XCTAssertEqual(r.summary, "1 error, 1 warning")
    }

    func testGo() throws {
        let out = """
        # example.com/app
        ./main.go:7:2: undefined: foo
        ./main.go:9:6: declared and not used: bar
        """
        let r = try XCTUnwrap(BuildProblems.report(command: "go build ./...", output: out))
        XCTAssertEqual(r.problems.count, 2)
        XCTAssertEqual(r.problems[0].file, "./main.go")
        // Found by its package header even through make.
        XCTAssertEqual(BuildProblems.report(command: "make", output: out)?.problems.count, 2)
    }

    func testESLint() throws {
        let out = """

        /Users/me/app/src/index.js
           3:7   error    'unused' is assigned a value but never used  no-unused-vars
          10:1   warning  Unexpected console statement                 no-console

        ✖ 2 problems (1 error, 1 warning)
        """
        let r = try XCTUnwrap(BuildProblems.report(command: "npm run lint", output: out))
        XCTAssertEqual(r.problems.count, 2)
        XCTAssertEqual(r.problems[0], .init(file: "/Users/me/app/src/index.js", line: 3, column: 7, message: "'unused' is assigned a value but never used", code: "no-unused-vars"))
        XCTAssertEqual(r.problems[1].severity, .warning)
    }

    func testClangSwiftMypyRuff() throws {
        let swift = "/Users/me/p/Sources/App/main.swift:12:5: error: cannot find 'x' in scope\n/Users/me/p/Sources/App/a.swift:3:1: warning: var never mutated"
        let s = try XCTUnwrap(BuildProblems.report(command: "swift build", output: swift))
        XCTAssertEqual(s.tool, "swift build")
        XCTAssertEqual(s.problems.map(\.line), [12, 3])

        let mypy = "app/models.py:42: error: Argument 1 to \"f\" has incompatible type \"int\"; expected \"str\"  [arg-type]\nFound 1 error in 1 file"
        let m = try XCTUnwrap(BuildProblems.report(command: "mypy .", output: mypy))
        XCTAssertEqual(m.problems[0].code, "arg-type")
        XCTAssertNil(m.problems[0].column)

        let ruff = "app.py:3:8: F401 [*] `os` imported but unused\nFound 1 error."
        let r = try XCTUnwrap(BuildProblems.report(command: "ruff check", output: ruff))
        XCTAssertEqual(r.problems[0], .init(file: "app.py", line: 3, column: 8, message: "`os` imported but unused", code: "F401"))
    }

    func testNothingToList() {
        XCTAssertNil(BuildProblems.report(command: "ls nope", output: "ls: nope: No such file or directory"))
        XCTAssertNil(BuildProblems.report(command: "curl x", output: "curl: (6) Could not resolve host: x"))
        // Go-style lines aren't taken from programs that aren't Go.
        XCTAssertNil(BuildProblems.report(command: "python x.py", output: "notes.go:1:2: something"))
    }

    func testBuildCommands() {
        XCTAssertTrue(BuildProblems.isBuildCommand("npm run build"))
        XCTAssertTrue(BuildProblems.isBuildCommand("pnpm lint"))
        XCTAssertTrue(BuildProblems.isBuildCommand("cargo check"))
        XCTAssertTrue(BuildProblems.isBuildCommand("make"))
        XCTAssertFalse(BuildProblems.isBuildCommand("npm start"))
        XCTAssertFalse(BuildProblems.isBuildCommand("ls"))
    }
}

final class GitWorktreesTests: XCTestCase {
    func testListAndContaining() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("anser-wt-\(UUID().uuidString)").path
        defer { try? fm.removeItem(atPath: base) }
        let main = base + "/app", wt = base + "/app-fix-login"
        let git = main + "/.git"
        try fm.createDirectory(atPath: git + "/worktrees/app-fix-login", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: git + "/refs/heads/fix", withIntermediateDirectories: true)
        try fm.createDirectory(atPath: wt, withIntermediateDirectories: true)
        try "ref: refs/heads/main\n".write(toFile: git + "/HEAD", atomically: true, encoding: .utf8)
        try "abc\n".write(toFile: git + "/refs/heads/fix/login", atomically: true, encoding: .utf8)
        try "0123456789abcdef refs/heads/old\n".write(toFile: git + "/packed-refs", atomically: true, encoding: .utf8)
        let linkedDir = git + "/worktrees/app-fix-login"
        try "ref: refs/heads/fix/login\n".write(toFile: linkedDir + "/HEAD", atomically: true, encoding: .utf8)
        try (wt + "/.git\n").write(toFile: linkedDir + "/gitdir", atomically: true, encoding: .utf8)
        try "../..\n".write(toFile: linkedDir + "/commondir", atomically: true, encoding: .utf8)
        try "gitdir: \(linkedDir)\n".write(toFile: wt + "/.git", atomically: true, encoding: .utf8)

        let fromLinked = GitWorktrees.list(gitDir: linkedDir)
        XCTAssertEqual(fromLinked.map(\.title), ["main", "fix/login"])
        XCTAssertTrue(fromLinked[0].isMain)
        XCTAssertEqual(fromLinked[1].path, wt)
        XCTAssertFalse(fromLinked[1].missing)
        XCTAssertEqual(GitWorktrees.list(gitDir: git), fromLinked)
        XCTAssertTrue(GitWorktrees.isLinked(gitDir: linkedDir))
        XCTAssertFalse(GitWorktrees.isLinked(gitDir: git))
        XCTAssertEqual(GitWorktrees.containing(wt + "/src", in: fromLinked)?.branch, "fix/login")
        XCTAssertEqual(GitWorktrees.containing(main + "/src", in: fromLinked)?.branch, "main")
        XCTAssertTrue(GitWorktrees.branchExists("fix/login", gitDir: linkedDir))
        XCTAssertTrue(GitWorktrees.branchExists("old", gitDir: git))
        XCTAssertFalse(GitWorktrees.branchExists("nope", gitDir: git))
    }

    func testCommandsAndNames() {
        XCTAssertEqual(GitWorktrees.suggestedPath(mainRoot: "/code/app", branch: "fix/login"), "/code/app-fix-login")
        XCTAssertEqual(GitWorktrees.addCommand(path: "/code/app-x", branch: "x", newBranch: true, base: "main"), "git worktree add -b x /code/app-x main")
        XCTAssertEqual(GitWorktrees.addCommand(path: "/code/my app", branch: "x", newBranch: false, base: nil), "git worktree add /code/my\\ app x")
        XCTAssertNil(GitWorktrees.branchNameProblem("feature/new-ui"))
        XCTAssertNotNil(GitWorktrees.branchNameProblem("has space"))
        XCTAssertNotNil(GitWorktrees.branchNameProblem("-x"))
        XCTAssertNotNil(GitWorktrees.branchNameProblem("a..b"))
    }
}
