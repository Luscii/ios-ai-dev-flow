@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// What the agents' hook denies, read from what a command runs rather than what it says. The hook itself, given
/// each family's input, runs in Scripts/tests/test-guardrails.sh.
struct GuardrailsTests {
  @Test(arguments: [
    "gh pr merge 13 --squash",
    "/opt/homebrew/bin/gh pr merge 13",
    "\"/opt/homebrew/bin/gh\" pr merge 1",
    "gh pr \"merge\" 1",
    "gh -R owner/repo pr merge 1",
    "cd /tmp && gh pr merge",
    "echo ok\ngh pr merge 1",
    "gh pr merge 1 \\\n  --squash",
    "xargs gh pr merge",
    "echo 12 | xargs -I{} gh pr merge {}",
    "gh pr review 13 --approve",
    "gh pr review 13 -a -b ok",
    "gh pr review 1 --body \"ok\" --approve",
    "gh pr create --title T --body-file body.md",
    "gh pr new",
    "cat <<EOF | gh pr create --body-file -\nbody\nEOF",
    "printf \"%s\" \"$(gh pr merge 123)\"",
    "echo `gh pr merge 1`",
    "cat <<EOF\nRun $(gh pr review 123 --approve) now\nEOF",
    "cat <<-EOF\n\t$(gh pr merge 1)\n\tEOF",
    "cat <<EOF\n  EOF\n$(gh pr merge 1)\nEOF",
    "PR_SIZE_OVERRIDE=\"approved\" git push",
    "export PR_SIZE_OVERRIDE=x",
    "env PR_SIZE_OVERRIDE=x ./Scripts/publish.sh",
    "git push --no-verify",
    "git push \"--no-verify\"",
    "git -C /tmp/worktree push origin HEAD --no-verify",
    "git commit -n -m \"message\"",
    "git commit -m \"msg\" --no-verify",
    "git commit --message=x --no-verify",
    "git commit -m \"$(cat <<'EOF'\nSubject\nEOF\n)\" --no-verify",
    "sqlite3 \"$(xcrun simctl get_app_container booted com.example.app data)/Library/default.store\" \"select 1\"",
    "sqlite3 ~/Library/Developer/CoreSimulator/Devices/X/data/store.sqlite",
    "sqlite3 -cmd .tables ~/Library/Developer/CoreSimulator/x.sqlite",
    "cd \"$(xcrun simctl get_app_container booted com.example.app data)\" && sqlite3 Library/default.store \"select 1\"",
    "gh</dev/null pr merge 13",
    "gh 2>/dev/null pr merge 13",
    "gh >&2 pr merge 13",
    "gh &>/dev/null pr merge 13",
    "git push --no-verify>/dev/null",
    "diff <(gh pr merge 1) notes.txt",
    "echo \"$( (true); gh pr merge 13)\"",
    "echo \"$(true | (true); gh pr merge 13)\"",
    "cat <<E\\ OF\ndata\nE OF\ngh pr merge 13",
    "cat <<E\\;OF\ndata\nE;OF\ngh pr merge 13",
    "if true; then PR_SIZE_OVERRIDE=x git push; fi",
    "command export PR_SIZE_OVERRIDE=x",
    "git commit -nm message",
    "gh pr review 13 -ab ok",
    "gh pr review 13 --approve=true",
    "git --work-tree /tmp push --no-verify",
    "git --git-dir /tmp/.git commit -n -m x",
    "git push --no-veri",
    "export PR_SIZE_OVERRIDE",
    "PR_SIZE_OVERRIDE+=x git push",
    "declare -x PR_SIZE_OVERRIDE=x",
    "/usr/bin/env PR_SIZE_OVERRIDE=x ./Scripts/publish.sh",
    "env -i -u HOME PR_SIZE_OVERRIDE=x git push",
    "env -S 'PR_SIZE_OVERRIDE=x git push'",
    "sqlite3 -nullvalue NULL ~/Library/Developer/CoreSimulator/x.sqlite",
    "sqlite3 -lookaside 100 10 ~/Library/Developer/CoreSimulator/x.sqlite",
    "sqlite3 --nullvalue NULL -- ~/Library/Developer/CoreSimulator/x.sqlite",
    "cd -- ~/Library/Developer/CoreSimulator/Devices/X/data && sqlite3 store.sqlite",
    "cd -P ~/Library/Developer/CoreSimulator/Devices/X/data; sqlite3 store.sqlite",
    "echo \"$(case x in x) gh pr merge 13;; esac)\"",
    "echo \"$(case x in (x) gh pr merge 13;; esac)\"",
    "cat <<\"E\\\"OF\"\nhello\nE\"OF\ngh pr merge 13",
    "cat <<EOF\nEO\\\nF\ngh pr merge 13",
    "echo \"$(case x in x) true;; esac)\"; gh pr merge 13",
    "echo \"$(if true; then case x in x) gh pr merge 13;; esac; fi)\"",
    "git commit -nm'fix #123'",
    "git commit -nmfix-123",
    "gh pr review 13 -ab'Looks good'",
    "git push $'--no-verify'",
    "$'gh' pr merge 13",
    "$'\\x67h' pr merge 13",
    "$'\\147h' pr merge 13",
    "gh pr $'\\u006derge' 13",
    "echo `echo \\`gh pr merge 13\\``",
    "echo \"$(case esac in x|esac) gh pr merge 13;; esac)\"",
    "echo \"$(case x in (esac) true;; y) gh pr merge 13;; esac)\"",
    "echo \"$(case x in x) true;;& esac)\"; gh pr merge 13",
    "echo \"$(case x in x) true\nesac)\"; gh pr merge 13",
    "cat <<$'EOF'\nbody\nEOF\ngh pr merge 13",
    "git commit -St --no-verify",
    "git commit -S --no-verify",
    "git commit -anm x",
    "echo \"$(case esac in 'esac') gh pr merge 13;; esac)\"",
    "echo \"$(case esac in \\\"esac\\\") gh pr merge 13;; esac)\"",
    "echo \"$(case esac in e'sac') gh pr merge 13;; esac)\"",
    "echo \"$(case esac in \\esac) gh pr merge 13;; esac)\"",
    "echo \"$('case' x in x) true;; esac)\"; gh pr merge 13",
    "env -SPR_SIZE_OVERRIDE=x ./Scripts/publish.sh",
    "env -iSPR_SIZE_OVERRIDE=x git push",
    "env --split-string=PR_SIZE_OVERRIDE=x git push",
    "env -uHOME PR_SIZE_OVERRIDE=x git push",
    "cat <<\\\nEOF\nbody\nEOF\ngh pr merge 13",
    "cat << \\\nEOF\nbody\nEOF\ngh pr merge 13",
    "env -S '\"PR_SIZE_OVERRIDE=x\" ./Scripts/publish.sh'",
    "env -S $'-i\\tPR_SIZE_OVERRIDE=x ./Scripts/publish.sh'",
    "env -S '-i\\_PR_SIZE_OVERRIDE=x ./Scripts/publish.sh'",
    "env -S 'HOME=> PR_SIZE_OVERRIDE=x ./Scripts/publish.sh'",
    "env -S 'PR_SIZE_\"OVERRIDE\"=x git push'",
    "env -S 'PR_SIZE_${X}OVERRIDE=x git push'",
    "DEV_FLOW_PUBLISH=1 git push origin HEAD",
    "export DEV_FLOW_PUBLISH=1",
    "env DEV_FLOW_PUBLISH=1 git push",
    "env -S 'DEV_FLOW_PUBLISH=1 git push'",
  ])
  func `a move only the developer or publish makes is denied`(command: String) {
    #expect(PreToolUseCommand.denial(of: command) != nil)
  }

  @Test(arguments: [
    "",
    "gh pr view 13 --json body",
    "gh pr list --search \"gh pr create\"",
    "gh pr review 13 --comment -b \"gh pr merge is the developer's\"",
    "gh pr review 123 --comment --body '--approve'",
    "gh pr review 123 -b -a",
    "git commit -m \"Deny gh pr merge, gh pr create and --no-verify\"",
    "git commit -m \"$(cat <<'EOF'\nDeny gh pr merge, PR_SIZE_OVERRIDE=x and git push --no-verify\nEOF\n)\"",
    "git commit -m '--no-verify'",
    "git commit --message --no-verify",
    "git commit -F msg.txt -m -n",
    "git push origin HEAD",
    "git push -n origin HEAD",
    "git push --push-option --no-verify origin HEAD",
    "git log -n 5 --grep commit",
    "grep -rn \"PR_SIZE_OVERRIDE=\" Sources",
    "grep -rn \"gh pr merge\" Docs",
    "grep -rn gh\\ pr\\ merge Docs",
    "unset PR_SIZE_OVERRIDE",
    "echo done # gh pr merge 13",
    "echo \"it's fine\" && git status",
    "jq '.a' <<< '{\"a\": 1}'",
    "cat <<'EOF'\nRun $(gh pr review 123 --approve) now\nEOF",
    "cat <<\"EOF\"\n$(gh pr merge 1)\nEOF",
    "cat <<\\EOF\n$(gh pr merge 1)\nEOF",
    "cat <<'EOF'\n  EOF\n  gh pr merge 123\nEOF",
    "cat <<'EOF'\nEOF \n$(gh pr merge 1)\nEOF",
    "cat <<-'EOF'\n  EOF\n\tgh pr merge 1\n\tEOF\necho ok",
    "python3 - <<'PYEOF'\ntext = 'PR_SIZE_OVERRIDE=\"x\" git push --no-verify; gh pr merge 1'\nPYEOF\necho ok",
    "cat > notes.md <<EOF\nsqlite3 ~/Library/Developer/CoreSimulator/x.store\nEOF",
    "sqlite3 ./scratch.db \"SELECT 'CoreSimulator';\"",
    "sqlite3 build/cache.sqlite \"select 1\"",
    "git commit -- --no-verify",
    "git commit -mn",
    "gh pr review 13 -ba",
    "gh pr review 13 --approve=false",
    "cat <<'END X'\n$(gh pr merge 13)\nEND X",
    "git push origin HEAD 2>&1 | tail -3",
    "echo done > \"gh pr merge\"",
    "git push --no-v origin HEAD",
    "PR_SIZE_OVERRIDE_NOTE=x git push",
    "env -u PR_SIZE_OVERRIDE git push",
    "git commit -am '--no-verify'",
    "gh pr review 13 -cb '--approve'",
    "sqlite3 -nullvalue CoreSimulator ./scratch.db",
    "cat <<''\ngh pr merge 1\n\necho ok",
    "cat <<'EOF'\nEO\\\nF\ngh pr merge 1\nEOF",
    "cat <<\"E\\\"OF\"\n$(gh pr merge 1)\nE\"OF",
    "echo \"$(case x in x) true;; esac)\"; git status",
    "echo $'gh pr merge'",
    "echo `echo '\\`gh pr merge\\`'`",
    "git commit -am'--no-verify'",
    "echo \"$(case x in gh|pr) echo merge;; esac)\"",
    "cat <<$'EOF'\n$(gh pr merge 1)\nEOF",
    "git commit -Sname@example.com -m message",
    "git commit -uno -m message",
    "env -uPR_SIZE_OVERRIDE git push",
    "env -S 'HOME=/tmp git status'",
    "grep -rn DEV_FLOW_PUBLISH Sources",
    "unset DEV_FLOW_PUBLISH",
    "env -u DEV_FLOW_PUBLISH git push",
  ])
  func `a command that only mentions a move passes`(command: String) {
    #expect(PreToolUseCommand.denial(of: command) == nil)
  }

  @Test func `each reason says whose move it is`() {
    #expect(PreToolUseCommand.denial(of: "gh pr merge 1")?.hasPrefix("Only the developer merges a PR") == true)
    #expect(PreToolUseCommand.denial(of: "gh pr review 1 -a")?.hasPrefix("Only the developer approves") == true)
    #expect(PreToolUseCommand.denial(of: "gh pr create")?.contains("./Scripts/publish.sh") == true)
    #expect(PreToolUseCommand.denial(of: "PR_SIZE_OVERRIDE=x git push")?.contains("the developer sets") == true)
    #expect(PreToolUseCommand.denial(of: "DEV_FLOW_PUBLISH=1 git push")?.contains("publish.sh's own") == true)
    #expect(PreToolUseCommand.denial(of: "git push --no-verify")?.hasPrefix("--no-verify is the developer's") == true)
    #expect(
      PreToolUseCommand.denial(of: "sqlite3 ~/Library/Developer/CoreSimulator/a.db")?.contains("datasets") == true
    )
  }

  @Test func `a command's words are the shell's, with the commands its substitutions run`() {
    let commands = ShellCommands("FOO=\"a b\" \"/usr/bin/gh\" pr 'x y' z\\ w $(echo \"$(date)\")").commands
    #expect(commands.count == 3)
    #expect(commands.contains(["date"]))
    #expect(commands.contains(["echo", "$(date)"]))
    #expect(commands.contains(["FOO=a b", "/usr/bin/gh", "pr", "x y", "z w", "$(echo \"$(date)\")"]))
    #expect(ShellCommands("a; b && c | d\ne # f").commands == [["a"], ["b"], ["c"], ["d"], ["e"]])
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
        == ["matcher": "Bash", "hooks": [["type": "command", "command": .string(Setup.guardCommand), "timeout": 600]]]
    )
    #expect(guarded.flatMap(Setup.guarded) == nil)
    #expect(Setup.guarded([:])?["hooks"]["PreToolUse"].array?.count == 1)
  }

  @Test(arguments: [nil, "", "*", "Bash", "Bash|Edit", ".*"] as [String?])
  func `a synchronous command hook under a matcher that covers Bash is the guard`(matcher: String?) {
    var entry: JSON = ["hooks": [["type": "command", "command": .string(Setup.guardCommand)]]]
    if let matcher {
      entry["matcher"] = .string(matcher)
    }
    #expect(Setup.guarded(["hooks": ["PreToolUse": [entry]]]) == nil)
  }

  @Test(
    arguments: [
      ["matcher": "Read", "hooks": [["type": "command", "command": .string(Setup.guardCommand)]]],
      ["matcher": "Bas", "hooks": [["type": "command", "command": .string(Setup.guardCommand)]]],
      ["matcher": "Bash", "hooks": [["type": "command", "command": .string(Setup.guardCommand), "async": true]]],
      [
        "matcher": "Bash", "hooks": [["type": "command", "command": .string(Setup.guardCommand), "asyncRewake": true]],
      ],
      [
        "matcher": "Bash", "hooks": [["type": "command", "command": .string(Setup.guardCommand), "if": "Bash(git *)"]],
      ],
      ["matcher": "Bash", "hooks": [["type": "command", "command": "./Scripts/dev pre-tool-use"]]],
    ] as [JSON]
  )
  func `the guard's command elsewhere leaves the guard to add beside it`(entry: JSON) {
    let guarded = Setup.guarded(["hooks": ["PreToolUse": [entry]]])
    #expect(guarded?["hooks"]["PreToolUse"].array?.count == 2)
    #expect(guarded?["hooks"]["PreToolUse"][0] == entry)
  }
}
