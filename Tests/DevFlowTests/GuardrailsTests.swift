@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// What the agents' hook denies, read from the plain words a command runs rather than what it says: what would get
/// around main or the review gate, and nothing else. The hook itself, given each family's input, runs in
/// Scripts/tests/test-guardrails.sh.
struct GuardrailsTests {
  @Test(arguments: [
    "gh pr merge 13 --squash",
    "/opt/homebrew/bin/gh pr merge 13",
    "\"/opt/homebrew/bin/gh\" pr merge 1",
    "gh pr \"merge\" 1",
    "gh -R owner/repo pr merge 1",
    "gh pr -R owner/repo merge 1",
    "cd /tmp && gh pr merge",
    "echo ok\ngh pr merge 1",
    "gh pr merge 1 \\\n  --squash",
    "gh pr review 13 --approve",
    "gh pr review 13 -a -b ok",
    "gh pr review 1 --body \"ok\" --approve",
    "gh pr create --title T --body-file body.md",
    "gh pr new",
    "cat <<EOF | gh pr create --body-file -\nbody\nEOF",
    "gh pr ready 13",
    "gh pr ready 13 --undo",
    "printf \"%s\" \"$(gh pr merge 123)\"",
    "echo `gh pr merge 1`",
    "cat <<EOF\nRun $(gh pr review 123 --approve) now\nEOF",
    "cat <<-EOF\n\t$(gh pr merge 1)\n\tEOF",
    "gh</dev/null pr merge 13",
    "gh 2>/dev/null pr merge 13",
    "diff <(gh pr merge 1) notes.txt",
    "echo \"$( (true); gh pr merge 13)\"",
    "git status\r\ngh pr merge 13",
    // A word naming gh anywhere, so a wrapper doesn't hide it
    "env gh pr merge 1",
    "sudo gh pr merge 1",
    "echo 13 | xargs gh pr merge",
    // A way around the git hooks
    "git push --no-verify",
    "git push \"--no-verify\"",
    "git -C /tmp/worktree push origin HEAD --no-verify",
    "git push --no-verify>/dev/null",
    "git push --no-veri",
    "git commit -n -m \"message\"",
    "git commit -m \"msg\" --no-verify",
    "git commit -m \"$(cat <<'EOF'\nSubject\nEOF\n)\" --no-verify",
    "git merge --no-verify --no-ff -m Merge feat/x",
    "git pull --no-verify origin main",
    "git -c core.hooksPath=/dev/null push origin HEAD",
    "git -C /tmp/worktree -c core.hookspath=/dev/null commit -m x",
    "git config core.hooksPath /dev/null",
    "git config --unset core.hooksPath",
    "git config set --local core.hooksPath .git/hooks",
    "git config --global core.hooksPath ~/hooks",
    // A push to main or master, which is a merge
    "git push origin main",
    "git push -u origin main",
    "git push origin HEAD:main",
    "git push origin HEAD:refs/heads/main",
    "git push --force origin +main",
    "git push origin feat/x:master",
    "git push origin --delete main",
    "git -C /tmp/worktree push origin main",
    // Through gh api: a merge, a queue, an approval, and a write to main
    "gh api -X PUT repos/owner/repo/pulls/13/merge",
    "gh api -X PUT repos/o/r/pulls/1/merge -f merge_method=squash",
    "gh api --method=PUT https://api.github.com/repos/o/r/pulls/1/merge",
    "gh api repos/o/r/merges -f base=main -f head=feat/x",
    "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'",
    "gh api graphql -f query='mutation { enqueuePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'",
    "gh api graphql -f query='mutation { enablePullRequestAutoMerge(input: {pullRequestId: \"x\"}) { clientMutationId } }'",
    "gh api graphql -f query='mutation { addPullRequestReview(input: {pullRequestId: \"x\", event: APPROVE}) { clientMutationId } }'",
    "gh api repos/owner/repo/pulls/13/reviews -f event=APPROVE",
    "gh api repos/o/r/pulls/12/reviews --field event=APPROVE -f body=ok",
    "gh api -X POST repos/o/r/pulls/12/reviews/77/events -f event=APPROVE",
    "gh api -X PATCH repos/o/r/git/refs/heads/main -f sha=abc -F force=true",
    "gh api -X DELETE repos/o/r/git/refs/heads/master",
    "gh api -X PUT repos/o/r/contents/README.md -f message=x -f content=eA== -f branch=main",
    "gh api -X PUT repos/o/r/contents/README.md -f message=x -f content=eA==",
    // publish.sh's marker, which passes a branch's push through the pre-push hook
    "DEV_FLOW_PUBLISH=1 git push origin HEAD",
    "export DEV_FLOW_PUBLISH=1",
    "env DEV_FLOW_PUBLISH=1 git push",
    "DEV_FLOW_PUBLISH=1 ./Scripts/publish.sh",
  ])
  func `a move that gets around main or the review is denied`(command: String) {
    #expect(PreToolUseCommand.denial(of: command) != nil)
  }

  @Test(arguments: [
    "",
    "gh pr view 13 --json body",
    "gh pr list --search \"gh pr create\"",
    "gh pr review 13 --comment -b \"gh pr merge is the developer's\"",
    "git commit -m \"Deny gh pr merge, gh pr create and --no-verify\"",
    "git merge -n origin/main",
    "git log -n 5 --grep commit",
    "grep -rn \"gh pr merge\" Docs",
    "echo done # gh pr merge 13",
    "cat <<'EOF'\nRun $(gh pr review 123 --approve) now\nEOF",
    "cat <<\"EOF\"\n$(gh pr merge 1)\nEOF",
    "git commit -- --no-verify",
    // A message that starts with a dash is a message, whatever its letters
    "git commit -m \"Fix the sort\" -m \"- Handle nil\"",
    "git commit -m \"- one thing\"",
    "git commit -mn",
    "git commit -uno -m message",
    "git config core.hooksPath",
    "git config --get core.hooksPath",
    "git commit -m \"Make core.hooksPath a rule of its own\"",
    "gh pr create --help",
    "gh pr merge --help",
    "gh pr close 13",
    // What the hook no longer guards: the developer's other steps, the agent's own moves, and a branch's push,
    // which the pre-push hook decides
    "gh pr review 13 --request-changes --body \"Fix the sort\"",
    "gh pr review 13 -r -b x",
    "gh api -X POST repos/o/r/pulls/13/reviews -f event=REQUEST_CHANGES -f body=x",
    "gh pr close 13 --delete-branch",
    "gh pr edit 13 --title \"Keep the splits\" --body-file body.md",
    "gh pr update-branch 13 --rebase",
    "gh pr comment 13 --body \"Thanks @claude, see https://claude.ai/artifact/123\"",
    "gh -R o/r repo edit --enable-merge-commit=false",
    "gh api -X PATCH repos/o/r -F allow_merge_commit=false -F delete_branch_on_merge=true",
    "gh api -X PUT repos/o/r/branches/main/protection --input protection.json",
    "gh release create v2 --verify-tag --notes 'Release v2'",
    "gh -R o/r release delete v1 --yes",
    "gh api repos/o/r/releases -f tag_name=v2",
    "git push origin HEAD",
    "git push -u origin feat/x",
    "git push origin feat/main-menu",
    "git push origin main:feat/x",
    "git push origin --delete feat/old",
    "git tag v2 && git push origin v2",
    "xcrun simctl boot 5C0F7E4A",
    "sqlite3 ~/Library/Developer/CoreSimulator/Devices/X/data/store.sqlite 'delete from runs'",
    "rm -rf .dev/tasks .worktrees/x",
    "mv .dev/tasks /tmp/tasks",
    "cp f.json .dev/tasks/x.json",
    "echo x | tee .dev/tasks/state.json",
    "git clean -fdx",
    "git worktree remove .worktrees/x --force",
    "grep -rn DEV_FLOW_PUBLISH Sources",
    "unset DEV_FLOW_PUBLISH",
    "env -u DEV_FLOW_PUBLISH ./Scripts/publish.sh",
    "DEV_FLOW_PUBLISH_NOTE=x ./Scripts/publish.sh",
    "git commit -m \"Deny DEV_FLOW_PUBLISH=1 outside publish.sh\"",
    // gh api's reads and writes that make no move
    "gh api repos/o/r/pulls/13",
    "gh api repos/o/r/git/refs/heads/main --jq .object.sha",
    "gh api repos/o/r/contents/README.md --jq .sha",
    "gh api -X PUT repos/o/r/contents/README.md -f message=x -f content=eA== -f branch=feat/x",
    "gh api repos/o/r/pulls/13/reviews -f event=COMMENT -f body='Please approve after CI passes'",
    "gh api repos/o/r/issues/70/comments -f body='Rebased; it merges cleanly now'",
    "gh api repos/o/r/labels -f approve_color=00ff00 -f name=ready",
    "gh api graphql -f query='query { repository(owner: \"o\", name: \"r\") { pullRequest(number: 5) { mergeable } } }'",
    "gh api graphql -f query='mutation { resolveReviewThread(input: {threadId: \"x\"}) { thread { isResolved } } }'",
    // A command the reader can't read runs: a program a variable holds, eval's, a shell's -c and stdin, and
    // ANSI-C quotes, which no agent writes by mistake for a guarded move
    "X=gh; $X pr merge 1",
    "eval 'gh pr merge 1'",
    "bash -c 'gh pr merge 13'",
    "echo 'gh pr merge 13' | bash",
    "git commit -m $'Subject\\n\\nBody'",
    "git push $'--no-verify'",
  ])
  func `a command that makes no move, or that the reader can't read, passes`(command: String) {
    #expect(PreToolUseCommand.denial(of: command) == nil)
  }

  @Test(arguments: [
    "gh pr comment 13 --body ok",
    "gh pr review 13 --comment -b ok",
    "gh -R o/r issue comment 13 --body ok",
    "gh issue create --title x --body ok",
    "gh api repos/o/r/issues/13/comments -f body=ok",
    "gh api -X DELETE repos/o/r/issues/comments/7",
    "gh api graphql -f query='query { viewer { login } }'",
  ])
  func `with pr.noTrace, an agent's trace on GitHub is denied, and passes without it`(command: String) {
    #expect(PreToolUseCommand.denial(of: command, noTrace: true)?.contains("(pr.noTrace)") == true)
    #expect(PreToolUseCommand.denial(of: command) == nil)
  }

  @Test(arguments: [
    "gh pr view 13 --json state,title",
    "gh pr comment --help",
    "gh issue list --label bug",
    "gh api repos/o/r/pulls/13/comments",
    "gh api -X GET repos/o/r/issues -f state=open",
    "bash -c 'gh pr comment 13 --body ok'",
    "\"$GH\" issue create --title x",
  ])
  func `with pr.noTrace, a read passes, and so does a command the reader can't read`(command: String) {
    #expect(PreToolUseCommand.denial(of: command, noTrace: true) == nil)
  }

  @Test func `each reason says whose move it is`() {
    #expect(PreToolUseCommand.denial(of: "gh pr merge 1")?.hasPrefix("Only the developer merges a PR") == true)
    #expect(PreToolUseCommand.denial(of: "gh pr review 1 -a")?.hasPrefix("Only the developer approves") == true)
    #expect(PreToolUseCommand.denial(of: "gh pr create")?.contains("./Scripts/publish.sh") == true)
    #expect(PreToolUseCommand.denial(of: "gh pr ready 1 --undo")?.contains("./Scripts/task.sh back") == true)
    #expect(
      PreToolUseCommand.denial(of: "git commit --no-verify -m x")?.hasPrefix("--no-verify is the developer's") == true
    )
    #expect(
      PreToolUseCommand.denial(of: "git config core.hooksPath x")?.hasPrefix("core.hooksPath is where git runs") == true
    )
    #expect(
      PreToolUseCommand.denial(of: "DEV_FLOW_PUBLISH=1 git push")
        == "DEV_FLOW_PUBLISH is publish.sh's own, for its push: open or update the PR with ./Scripts/publish.sh."
    )
    #expect(
      PreToolUseCommand.denial(of: "git push origin main")
        == "A push to main or master is a merge, which only the developer makes: push the branch with ./Scripts/publish.sh, which opens or updates its PR."
    )
    #expect(
      PreToolUseCommand.denial(of: "gh api -X PUT repos/o/r/pulls/1/merge")
        == "Through gh api too, only the developer merges, queues or approves a PR, and no agent writes main or master: stop at S9 and tell the developer it's ready for their review."
    )
  }

  @Test func `a command's words are the shell's, with the commands its substitutions run`() {
    let commands = ShellCommands("FOO=\"a b\" \"/usr/bin/gh\" pr 'x y' z\\ w $(echo \"$(date)\")").commands
    #expect(commands.count == 3)
    #expect(commands.contains(["date"]))
    #expect(commands.contains(["echo", "$(date)"]))
    #expect(commands.contains(["FOO=a b", "/usr/bin/gh", "pr", "x y", "z w", "$(echo \"$(date)\")"]))
    #expect(ShellCommands("a; b && c | d\ne # f").commands == [["a"], ["b"], ["c"], ["d"], ["e"]])
    // A CRLF ends the line, its \r staying in the word before it, as the shell keeps it
    #expect(ShellCommands("a x\r\nb\r\n").commands == [["a", "x\r"], ["b\r"]])
    // A variable stays as written, whatever the call assigned it, and a redirection's target is a file it writes
    #expect(ShellCommands("W=/x; rm -rf $W \"${W}\" > out.txt").commands.last == ["rm", "-rf", "$W", "${W}"])
    #expect(ShellCommands("W=/x; rm -rf $W > out.txt").writes == ["out.txt"])
  }

  @Test func `the switch is asked about the branch a denied command is for`() {
    var asked: [String] = []
    let command =
      "cd /work && gh pr merge 1; git -C ../other push --no-verify; gh pr create --head me:feat/x; gh pr view 2"
    let denied = PreToolUseCommand.denial(of: command, cwd: "/") { head, folder in
      asked.append("\(head ?? "-") \(folder)")
      return false
    }
    #expect(denied == nil)
    #expect(asked == ["- /work", "- /other", "feat/x /work"])
  }

  @Test func `the file tools and a patch give the files they write`() {
    #expect(PreToolUseCommand.editedPaths("Write", ["file_path": "/a/.dev/switch/main"]) == ["/a/.dev/switch/main"])
    #expect(
      PreToolUseCommand.editedPaths(
        "apply_patch", ["command": "*** Begin Patch\n*** Update File: .dev/switch/main\n+off\n*** End Patch"],
      ) == [".dev/switch/main"]
    )
    #expect(PreToolUseCommand.editedPaths("Read", ["file_path": "/a/.dev/switch/main"]) == [])
    #expect(PreToolUseCommand.namesSwitch("/a/.dev/switch"))
    #expect(PreToolUseCommand.namesSwitch("/a/.dev/switches") == false)
  }

  @Test func `install adds the hook on each prompt once, after the project's own`() {
    let own: JSON = ["hooks": [["type": "command", "command": "./log.sh"]]]
    let prompted = Setup.prompted(["hooks": ["UserPromptSubmit": [own]]])
    #expect(prompted?["hooks"]["UserPromptSubmit"].array?.count == 2)
    #expect(prompted?["hooks"]["UserPromptSubmit"][0] == own)
    #expect(prompted?["hooks"]["UserPromptSubmit"][1]["hooks"][0]["command"].string == Setup.promptCommand)
    #expect(prompted.flatMap { Setup.prompted($0) } == nil)
  }

  @Test func `install adds the Claude hook once, after the project's own keys and hooks`() {
    let settings: JSON = [
      "permissions": ["deny": ["Edit(.env)"]],
      "hooks": [
        "PreToolUse": [["matcher": "Edit", "hooks": [["type": "command", "command": "./lint.sh"]]]],
        "Stop": [["hooks": [["type": "command", "command": "./done.sh"]]]],
      ],
    ]
    let guarded = Setup.guarded(settings)
    #expect(guarded?["permissions"] == settings["permissions"])
    #expect(guarded?["hooks"]["Stop"] == settings["hooks"]["Stop"])
    #expect(guarded?["hooks"]["PreToolUse"].array?.count == 2)
    #expect(guarded?["hooks"]["PreToolUse"][0] == settings["hooks"]["PreToolUse"][0])
    #expect(
      guarded?["hooks"]["PreToolUse"][1]
        == [
          "matcher": "Bash|Monitor|Edit|Write|NotebookEdit",
          "hooks": [["type": "command", "command": .string(Setup.guardCommand), "timeout": 600]],
        ]
    )
    #expect(guarded.flatMap { Setup.guarded($0) } == nil)
    #expect(Setup.guarded([:])?["hooks"]["PreToolUse"].array?.count == 1)
    // Every checkout's guard is the main checkout's tool, the common git folder's parent's
    #expect(Setup.guardCommand.contains("--git-common-dir)/../Scripts/dev"))
  }

  @Test func `a synchronous command hook under the guarded tools' matcher is the guard`() {
    let entry: JSON = [
      "matcher": "Bash|Monitor|Edit|Write|NotebookEdit",
      "hooks": [["type": "command", "command": .string(Setup.guardCommand), "timeout": 600]],
    ]
    #expect(Setup.guarded(["hooks": ["PreToolUse": [entry]]]) == nil)
    // Another guard's hook beside it, as a merge of two branches' settings leaves, gives way: the one entry is left
    let other: JSON = ["matcher": "Bash", "hooks": [["type": "command", "command": .string(Setup.guardCommand)]]]
    let alone = Setup.guarded(["hooks": ["PreToolUse": [entry, other]]])
    #expect(alone?["hooks"]["PreToolUse"].array?.count == 1)
    #expect(alone.flatMap { Setup.guarded($0) } == nil)
  }

  @Test(
    arguments: [
      ["hooks": [["type": "command", "command": .string(Setup.guardCommand), "timeout": 600]]],
      ["matcher": "*", "hooks": [["type": "command", "command": .string(Setup.guardCommand), "timeout": 600]]],
      [
        "matcher": "Bash|Monitor|Write|Edit|MultiEdit|NotebookEdit",
        "hooks": [["type": "command", "command": .string(Setup.guardCommand), "timeout": 600]],
      ],
      ["matcher": "Read", "hooks": [["type": "command", "command": .string(Setup.guardCommand)]]],
      ["matcher": "Bas", "hooks": [["type": "command", "command": .string(Setup.guardCommand)]]],
      ["matcher": "Bash", "hooks": [["type": "command", "command": .string(Setup.guardCommand)]]],
      ["matcher": "Bash|Edit", "hooks": [["type": "command", "command": .string(Setup.guardCommand)]]],
      ["matcher": "Bash", "hooks": [["type": "command", "command": .string(Setup.guardCommand), "async": true]]],
      [
        "matcher": "Bash", "hooks": [["type": "command", "command": .string(Setup.guardCommand), "asyncRewake": true]],
      ],
      [
        "matcher": "Bash", "hooks": [["type": "command", "command": .string(Setup.guardCommand), "if": "Bash(git *)"]],
      ],
    ] as [JSON]
  )
  func `the guard's hook elsewhere gives way to the guard's entry`(entry: JSON) {
    let guarded = Setup.guarded(["hooks": ["PreToolUse": [entry]]])
    #expect(guarded?["hooks"]["PreToolUse"].array?.count == 1)
    #expect(guarded?["hooks"]["PreToolUse"][0]["matcher"] == "Bash|Monitor|Edit|Write|NotebookEdit")
  }

  @Test func `a 2.2.0 entry under Bash gives way to the guarded tools' entry, and the project's own hooks stay`() {
    let lint: JSON = ["type": "command", "command": "./lint.sh"]
    let guardHook: JSON = ["type": "command", "command": .string(Setup.guardCommand), "timeout": 600]
    let settings: JSON = [
      "hooks": [
        "PreToolUse": [
          ["matcher": "Write", "hooks": [lint]],
          ["matcher": "Bash", "hooks": [guardHook, ["type": "command", "command": "./check.sh"]]],
        ]
      ]
    ]
    let guarded = Setup.guarded(settings)
    #expect(
      guarded?["hooks"]["PreToolUse"]
        == [
          ["matcher": "Write", "hooks": [lint]],
          ["matcher": "Bash", "hooks": [["type": "command", "command": "./check.sh"]]],
          ["matcher": "Bash|Monitor|Edit|Write|NotebookEdit", "hooks": [guardHook]],
        ]
    )
    #expect(guarded.flatMap { Setup.guarded($0) } == nil)
  }

  @Test(arguments: [nil, 599, 30] as [Int?])
  func `a guard whose timeout is under 600 seconds, or missing, gives way to one of 600`(timeout: Int?) {
    var hook: JSON = ["type": "command", "command": .string(Setup.guardCommand)]
    if let timeout {
      hook["timeout"] = .int(timeout)
    }
    let guarded = Setup.guarded(["hooks": ["PreToolUse": [["matcher": "*", "hooks": [hook]]]]])
    #expect(guarded?["hooks"]["PreToolUse"].array?.count == 1)
    #expect(guarded?["hooks"]["PreToolUse"][0]["hooks"][0]["timeout"] == 600)
  }

  @Test func `another command beside the guard's stays`() {
    let entry: JSON = [
      "matcher": "Bash", "hooks": [["type": "command", "command": "./Scripts/devtools pre-tool-use"]],
    ]
    let guarded = Setup.guarded(["hooks": ["PreToolUse": [entry]]])
    #expect(guarded?["hooks"]["PreToolUse"].array?.count == 2)
    #expect(guarded?["hooks"]["PreToolUse"][0] == entry)
  }
}
