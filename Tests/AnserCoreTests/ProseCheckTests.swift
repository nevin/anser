import XCTest
@testable import AnserCore

final class ProseCheckTests: XCTestCase {
    private let known: Set<String> = ["git", "echo", "ls", "cd", "npm", "make", "for", "do", "done", "if", "then", "fi", "export", "brew", "docker", "curl"]
    private func prose(_ s: String) -> Bool { ProseCheck.looksLikeProse(s, isKnown: { known.contains($0) }) }

    func testPastedLetterIsProse() {
        XCTAssertTrue(prose("""
        Hi Sam,
        Thanks for sending the survey. We've read it and we'd like to talk about the roof before we agree.
        Could you ask the sellers whether they have the guarantee?
        Kind regards,
        Alex
        """))
    }

    func testOneLongSentenceIsProse() {
        XCTAssertTrue(prose("Please check whether the build passed before you merge it."))
        XCTAssertTrue(prose("I don't think this is the right folder for the project"))
    }

    func testCommandsAreNotProse() {
        XCTAssertFalse(prose("git commit -m \"Fix the login page, it's broken again.\""))
        XCTAssertFalse(prose("echo It's done, we can go home now."))
        XCTAssertFalse(prose("ls -la"))
        XCTAssertFalse(prose("gti status"))
        XCTAssertFalse(prose("npm run build && npm test"))
        XCTAssertFalse(prose(""))
    }

    func testScriptsWithCommentsAreNotProse() {
        XCTAssertFalse(prose("""
        # Build the app, then run the tests.
        make build
        make test
        """))
        XCTAssertFalse(prose("""
        export HF_HOME=/tmp/hf
        for f in *.txt; do
          echo "Processing $f, please wait."
        done
        """))
    }

    func testUnknownToolWithFlagsIsNotProse() {
        // A command that isn't installed yet still looks like a command.
        XCTAssertFalse(prose("kubectx --list --verbose prod-cluster eu-west-1 staging"))
        XCTAssertFalse(prose("terraform plan -out=plan.tfplan -var-file=prod.tfvars"))
    }

    func testContinuationEventParses() {
        XCTAssertEqual(ShellEvent.parse("cont\tquote"), .continuation("quote"))
        XCTAssertEqual(ShellEvent.parse("cont\tcmdsubst dquote"), .continuation("cmdsubst dquote"))
        XCTAssertEqual(ShellEvent.parse("cont"), .continuation("more"))
    }
}
