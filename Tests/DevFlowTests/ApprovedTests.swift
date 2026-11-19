@testable import DevFlow
import Foundation
import Testing

/// What approved.sh runs and refuses: the steps a developer's yes allows, each read by its own flags, and nothing
/// that names a task's records. The command itself, with its records and its runs, is in Scripts/tests/
/// test-approved.sh
struct ApprovedTests {
  // MARK: Internal

  @Test(arguments: [
    // A size past the limit, by the checkout's bootstrap, up to the count the developer approves, with room for the
    // local review's fixes
    "PR_SIZE_OVERRIDE=\"One PR, the developer's choice\" ./Scripts/dev pr-size --up-to 650",
    "PR_SIZE_OVERRIDE=yes Scripts/dev pr-size --up-to 650 HEAD",
    "PR_SIZE_OVERRIDE=yes ./Scripts/dev pr-size --up-to 750",
    "PR_SIZE_OVERRIDE=yes ./Scripts/dev pr-size --up-to 750 HEAD",
    "gh api -X PATCH repos/o/r -F allow_merge_commit=false -F squash_merge_commit_title=PR_TITLE",
    "gh api --method=PATCH /repos/o/r -f description=x --hostname github.example.com",
    "gh api -XPATCH repos/o/r --field=delete_branch_on_merge=true",
    "gh repo edit --enable-merge-commit=false --delete-branch-on-merge",
    "gh repo edit o/r --description=x",
    "gh release create v9 --verify-tag --title T --notes n",
    "gh release create v9 -t T --verify-tag -d",
    "gh release delete v9 --yes",
    "git push origin --delete feat/old",
    "git push -d origin feat/a feat/b",
    "git push origin :feat/old",
    "git -C . push origin --delete refs/heads/feat/old",
    // A branch named like a tag, which runs as refs/heads/<name>, so the tag stays
    "git push origin --delete v9",
    // A deploy of a release, by the checkout's bootstrap
    "./Scripts/dev deploy --release 2.4.0",
    "Scripts/dev deploy --release 2.4.0",
  ])
  func `a step a yes allows runs`(step: String) {
    #expect(refusal(step) == nil)
  }

  @Test(arguments: [
    // Any other program, wrapper or assignment
    "rm -rf .dev", "env git push origin --delete x", "bash -c 'git push origin --delete x'",
    "DEV_FLOW_PUBLISH=1 git push origin --delete x", "GIT_CONFIG_KEY_0=core.hooksPath git push origin --delete x",
    "python3 -c 'import os'",
    // git: only push, a deletion, to a remote by its name, of a branch that's neither main nor a tag
    "git -c 'alias.x=!gh pr merge 1' x", "git diff --output=.dev/tasks/feat-test.json",
    "git -c core.hooksPath=/dev/null push origin --delete x", "git push origin HEAD", "git push origin feat/x",
    "git push origin --delete main", "git push origin :master", "git push --tags origin",
    "git push origin --delete 'feat/*'", "git push https://example.com/r.git --delete x",
    "git push --receive-pack=sh origin --delete x", "git push --no-verify origin --delete x", "git push -dq origin x",
    "git push origin --delete x --force", "git push origin --delete refs/tags/v9", "git push origin", "git clean -fdx",
    "git worktree remove ../x",
    // gh: the repository's settings, and a release of a tag that exists
    "gh pr merge 1", "gh pr review 1 --approve", "gh pr create", "gh alias set x 'pr merge'",
    "gh api -X PATCH repos/o/r/contents/x -f content=x", "gh api graphql -f query='mutation { x }'",
    "gh api -X PATCH repos/o/r --input settings.json", "gh api -X PATCH repos/o/r -F a=@file",
    "gh api -X PATCH repos/o/r -H 'X-HTTP-Method-Override: DELETE'", "gh api -X PATCH -X DELETE repos/o/r",
    "gh api -X DELETE repos/o/r", "gh api repos/o/r", "gh api -X PATCH repos/o/r -f nofield", "gh repo edit",
    "gh repo edit --description x", "gh repo delete o/r --yes", "gh release create v9",
    "gh release create v9 --verify-tag --verify-tag=false", "gh release create v9 --verify-tag=true",
    "gh release create v9 --verify-tag --verify-tag", "gh release create v9 -t --verify-tag",
    "gh release create v9 -- --verify-tag", "gh release create v9 --verify-tag --target main",
    "gh release create v9 --verify-tag ./asset.zip", "gh release delete v9 --cleanup-tag",
    // A size past the limit: its variable first, then the checkout's bootstrap and pr-size, and nothing else. The
    // shim's call, which a private layer's team may keep as its own script, in every layout
    "PR_SIZE_OVERRIDE= ./Scripts/dev pr-size", "PR_SIZE_OVERRIDE=x ./Scripts/dev publish",
    "PR_SIZE_OVERRIDE=x ./dev pr-size --up-to 750", "PR_SIZE_OVERRIDE=x ./Scripts/pr-size.sh --up-to 750",
    "PR_SIZE_OVERRIDE=x Scripts/pr-size.sh --up-to 650 HEAD",
    "PR_SIZE_OVERRIDE=x ./Scripts/dev pr-size --help", "PR_SIZE_OVERRIDE=x ./Scripts/dev pr-size HEAD extra",
    // --up-to takes a count, a whole number of lines, before the commit, once
    "PR_SIZE_OVERRIDE=x ./Scripts/dev pr-size --up-to", "PR_SIZE_OVERRIDE=x ./Scripts/dev pr-size --up-to many",
    "PR_SIZE_OVERRIDE=x ./Scripts/dev pr-size --up-to 0", "PR_SIZE_OVERRIDE=x ./Scripts/dev pr-size --up-to -5",
    "PR_SIZE_OVERRIDE=x ./Scripts/dev pr-size HEAD --up-to 750",
    "PR_SIZE_OVERRIDE=x ./Scripts/dev pr-size --up-to 750 --up-to 900",
    "PR_SIZE_OVERRIDE=x ./Scripts/dev pr-size --up-to 750 HEAD extra",
    // A size past the limit with no count, which the developer always gives
    "PR_SIZE_OVERRIDE=x ./Scripts/dev pr-size", "PR_SIZE_OVERRIDE=x ./Scripts/dev pr-size HEAD",
    // A deploy: the checkout's own bootstrap, and its release alone after deploy
    "./Scripts/deploy.sh", "./Scripts/dev deploy", "./Scripts/dev deploy now", "./Scripts/dev deploy --help",
    "./Scripts/dev deploy --release", "./Scripts/dev deploy --release 2.4.0 now", "./Scripts/dev publish",
    "./dev deploy --release 2.4.0", "/tmp/Scripts/dev deploy --release 2.4.0",
    "DEV_FLOW_APPROVED=1 ./Scripts/dev deploy --release 2.4.0",
    // A word that names a task's records, alone or joined
    "gh release create v9 --verify-tag -F .dev/tasks/feat-test.json",
    "gh release create v9 --verify-tag --notes-file=.dev/tasks/feat-test.json",
  ])
  func `any other step is refused before it runs`(step: String) {
    #expect(refusal(step) != nil)
  }

  @Test func `each refusal says why, and whose the move is`() {
    #expect(refusal("rm -rf .dev")?.hasPrefix("dev approved runs only the steps a developer's yes allows") == true)
    #expect(refusal("git push origin --delete main")?.contains("only through a merged PR") == true)
    #expect(refusal("git push origin --delete refs/tags/v9")?.contains("isn't a branch") == true)
    #expect(refusal("git push --tags origin")?.contains("it pushes every tag: give the release's alone") == true)
    #expect(refusal("git push origin HEAD")?.contains("dev publish's") == true)
    #expect(refusal("git push --no-verify origin --delete x")?.contains("it skips the git hooks") == true)
    #expect(refusal("gh release create v9 --verify-tag --target main")?.contains("push the tag first") == true)
    #expect(refusal("gh release create v9 --verify-tag=false")?.contains("--verify-tag takes no value") == true)
    #expect(refusal("gh release create v9 -t --verify-tag")?.contains("takes --verify-tag") == true)
    #expect(refusal("gh api -X PATCH repos/o/r --input f")?.contains("can't read") == true)
    #expect(refusal("./dev deploy --release 2.4.0")?.hasPrefix("./dev isn't a checkout's Scripts/dev") == true)
    #expect(
      refusal("PR_SIZE_OVERRIDE=x ./Scripts/pr-size.sh --up-to 750")?.hasPrefix(
        "./Scripts/pr-size.sh isn't a checkout's Scripts/dev pr-size: a size past the limit runs the size check of the "
          + #"worktree it's for by its bootstrap, PR_SIZE_OVERRIDE="<their words>" ./Scripts/dev pr-size --up-to <count>"#
      ) == true
    )
    #expect(
      refusal("./Scripts/dev deploy")?.contains("and a deploy (./Scripts/dev deploy --release <version>)") == true
    )
    #expect(
      refusal("gh release create v9 --verify-tag -F .dev/tasks/feat-test.json")?.contains("a task's records") == true
    )
  }

  @Test func `a branch's removal runs as refs/heads, so a tag of its name on the remote never goes`() {
    #expect(
      step("git push origin --delete feat/old v9") == [
        "git", "push", "origin", "--delete", "refs/heads/feat/old", "refs/heads/v9",
      ]
    )
    #expect(
      step("git -C . push -d origin refs/heads/feat/old") == [
        "git", "-C", ".", "push", "-d", "origin", "refs/heads/feat/old",
      ]
    )
    #expect(step("git push origin :feat/old") == ["git", "push", "origin", ":refs/heads/feat/old"])
    #expect(step("gh repo edit --enable-squash-merge") == ["gh", "repo", "edit", "--enable-squash-merge"])
    #expect(step("git push origin --delete main") == nil)
  }

  @Test
  func `a project's release tag of a main commit goes alone, as refs/tags, and never in dev-flow-work's checkout`()
    throws
  {
    let fixture = Fixture()
    fixture.repository()
    let origin = "\(fixture.root)/home/origin.git"
    fixture.git(["init", "-q", "--bare", origin])
    fixture.git(["--git-dir=\(origin)", "fetch", "-q", fixture.root, "main:main"])
    fixture.git(["remote", "add", "origin", origin])
    fixture.git(["tag", "v1.2.0", "main"])
    fixture.git(["commit", "-q", "--allow-empty", "-m", "Unreleased"])
    fixture.git(["tag", "v1.3.0"])
    let refusal = { (step: String) in
      ApprovedCommand.refusal(of: ShellCommands(step).commands[0], from: fixture.root, ctx: fixture.context)
    }
    #expect(refusal("git push origin v1.2.0") == nil)
    #expect(refusal("git push -q origin refs/tags/v1.2.0") == nil)
    let step = ApprovedCommand.checked(["git", "push", "origin", "v1.2.0"], from: fixture.root, ctx: fixture.context)
    #expect(try step.get() == ["git", "push", "--no-follow-tags", "origin", "refs/tags/v1.2.0"])
    let quiet = ApprovedCommand.checked(
      ["git", "-C", ".", "push", "-q", "origin", "v1.2.0"], from: fixture.root, ctx: fixture.context,
    )
    #expect(try quiet.get() == ["git", "-C", ".", "push", "--no-follow-tags", "-q", "origin", "refs/tags/v1.2.0"])
    // A commit main doesn't have, a tag that doesn't exist, more than one ref, and a ref that isn't v<version>
    #expect(refusal("git push origin v1.3.0")?.contains("isn't on origin/main") == true)
    #expect(refusal("git push origin v2.0.0")?.contains("There's no tag v2.0.0 here") == true)
    #expect(refusal("git push origin v1.2.0 v1.3.0")?.contains("one release tag, with nothing else") == true)
    #expect(refusal("git push origin v1.2.0 :feat/old")?.contains("one release tag, with nothing else") == true)
    for step in ["git push origin release-1.2", "git push origin +v1.2.0", "git push origin v1.2.0:v1.2.0"] {
      #expect(refusal(step)?.contains("A branch push is dev publish's") == true, "\(step)")
    }
    // dev-flow-work's own checkout, whose versions merged.sh tags on a release's merge
    let framework = Fixture()
    framework.write("Sources/DevFlow/Tool.swift", "")
    framework.repository()
    framework.git(["remote", "add", "origin", "https://example.com/dev-flow.git"])
    framework.git(["tag", "v4.0.2"])
    #expect(
      ApprovedCommand.refusal(
        of: ["git", "push", "origin", "v4.0.2"], from: framework.root, ctx: framework.context,
      )?.hasPrefix("dev merged tags dev-flow-work's versions") == true
    )
  }

  @Test func `a gh step runs on origin's repository, as every gh call the flow makes`() throws {
    let fixture = Fixture()
    fixture.fakeTool("gh", #"echo "${GH_REPO:-none}" >> "$(dirname "$0")/../calls.log""#)
    fixture.repository()
    fixture.git(["remote", "add", "origin", "https://github.com/example/app.git"])
    fixture.git(["remote", "add", "upstream", "https://github.com/other/app.git"])
    try ApprovedCommand.run(["--reason", "Yes", "--", "gh", "release", "delete", "v9", "--yes"], ctx: fixture.context)
    #expect(fixture.calls == ["github.com/example/app"])
  }

  // MARK: Private

  /// A checkout with a remote, origin, and a tag, v9, whose Scripts/pr-size.sh is its size check
  private let fixture: Fixture = {
    let fixture = Fixture()
    fixture.write("Scripts/pr-size.sh", "")
    fixture.repository()
    fixture.git(["remote", "add", "origin", "https://example.com/r.git"])
    fixture.git(["tag", "v9"])
    return fixture
  }()

  /// Why approved.sh refuses the step, written as a shell gives its words
  private func refusal(_ step: String) -> String? {
    ApprovedCommand.refusal(of: ShellCommands(step).commands.first ?? [], from: fixture.root, ctx: fixture.context)
  }

  /// The words approved.sh runs for the step, or nil when it refuses it
  private func step(_ step: String) -> [String]? {
    try? ApprovedCommand.checked(ShellCommands(step).commands.first ?? [], from: fixture.root, ctx: fixture.context)
      .get()
  }
}
