@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// What the agents' hook denies, read from what a command runs rather than what it says. The hook itself, given
/// each family's input, runs in Scripts/tests/test-guardrails.sh.
struct GuardrailsTests {
  /// What a project's pr.noTrace also denies: commenting, in any command, reviewing, opening an issue, and a gh api
  /// write
  static let traces = [
    "gh pr comment 13 --body ok",
    "gh pr comment 13 -F notes.md",
    "gh pr review 13 --comment -b ok",
    "gh issue comment 13 --body ok",
    "cd /tmp && gh pr comment 13 --body ok",
    "gh api repos/owner/repo/issues/13/comments -f body=ok",
    "gh api -X POST repos/owner/repo/pulls/13/reviews",
    "gh api --method PATCH repos/owner/repo/pulls/13",
    "gh api repos/owner/repo/pulls/13/comments --input comment.json",
    "gh api graphql -f query='query { viewer { login } }'",
    "gh issue create --title x --body ok",
    "gh issue new -t x -F body.md",
    "gh issue close 13 --comment Done",
    "gh issue close 13 -c Done",
    "gh issue close 13 -r completed --comment=Done",
    "gh issue reopen 13 -cAgain",
    "gh pr reopen 13 --comment Again",
  ]

  @Test(arguments: traces)
  func `with no-trace, a trace on GitHub is denied, and without it the command passes`(command: String) {
    #expect(PreToolUseCommand.denial(of: command, noTrace: true)?.contains("pr.noTrace") == true)
    #expect(PreToolUseCommand.denial(of: command) == nil)
  }

  @Test(arguments: [
    "gh pr view 13 --json state,title",
    "gh pr list --head feat/test",
    "gh pr diff 13",
    "gh pr checks 13",
    "gh api repos/owner/repo/pulls/13/comments",
    "gh api repos/owner/repo/pulls/13/reviews --jq '.[].state'",
    "gh issue view 13",
    "gh issue close 13 -r completed",
    "gh issue close 13 -rc",
    "gh api -X GET repos/owner/repo/pulls -f state=open",
  ])
  func `with no-trace, reading a PR still passes`(command: String) {
    #expect(PreToolUseCommand.denial(of: command, noTrace: true) == nil)
  }

  /// What every project's hook denies of a PR, with or without no-trace, by the reason each starts with: a returned
  /// PR stays a draft at the candidate its review passed until publish.sh marks the next ready, its branch is the
  /// developer's to remove, and a review only comments
  @Test(arguments: [
    ("gh pr ready 13", "Only the flow and the developer mark a PR ready or a draft"),
    ("gh pr ready", "Only the flow and the developer mark a PR ready or a draft"),
    ("gh -R owner/repo pr ready 13 --undo", "Only the flow and the developer mark a PR ready or a draft"),
    ("cd /tmp && gh pr ready 13", "Only the flow and the developer mark a PR ready or a draft"),
    ("gh pr update-branch 13 --rebase", "gh pr update-branch moves the PR's branch past the candidate"),
    ("gh pr close 13", "Closing a PR is the developer's"),
    ("gh pr close 13 -c Superseded", "Closing a PR is the developer's"),
    ("gh pr close 13 --delete-branch", "Closing a PR is the developer's"),
    ("gh pr close 13 --delete-branch=false", "Closing a PR is the developer's"),
    ("gh pr close 13 -dc Superseded", "Closing a PR is the developer's"),
    ("gh pr review 13 --request-changes -b 'Fix F1'", "A review of a PR posts its findings as one review"),
    ("gh pr review 13 -rb 'Fix F1'", "A review of a PR posts its findings as one review"),
    ("gh api -X PUT repos/o/r/pulls/13/update-branch", "Through gh api too"),
    ("gh api repos/o/r/pulls/13/reviews -f event=REQUEST_CHANGES -f body=Fix", "Through gh api too"),
    (
      "gh api graphql -f query='mutation { markPullRequestReadyForReview(input: {pullRequestId: \"x\"}) { clientMutationId } }'",
      "Through gh api too",
    ),
    (
      "gh api graphql -f query='mutation { updatePullRequestBranch(input: {pullRequestId: \"x\"}) { clientMutationId } }'",
      "Through gh api too",
    ),
  ])
  func `a PR's draft, branch and review stay the flow's and the developer's`(command: String, reason: String) {
    #expect(PreToolUseCommand.denial(of: command)?.hasPrefix(reason) == true)
    #expect(PreToolUseCommand.denial(of: command, noTrace: true) != nil)
  }

  @Test func `with no-trace, a merge or an approval keeps its own denial`() {
    #expect(
      PreToolUseCommand.denial(of: "gh pr merge 13", noTrace: true)?.contains("Only the developer merges") == true
    )
    #expect(
      PreToolUseCommand.denial(of: "gh api -X PUT repos/owner/repo/pulls/13/merge", noTrace: true)?
        .contains("only the developer merges, approves or queues a PR") == true
    )
  }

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
    "DEV_FLOW_APPROVED=1 ./Scripts/dev deploy",
    "export DEV_FLOW_APPROVED=yes",
    "env DEV_FLOW_APPROVED=1 ./Scripts/dev deploy",
    "env -S 'DEV_FLOW_APPROVED=1 ./Scripts/dev deploy'",
    "gh pr edit 13 --title \"Keep the splits\"",
    "gh pr edit 13 -t T",
    "gh pr edit 13 --body-file body.md",
    "gh pr edit 13 -F body.md",
    "gh pr edit 13 -bBody",
    "gh pr edit 13 --body=x",
    "gh -R owner/repo pr edit 13 --add-label ready --body x",
    "gh api -X PUT repos/owner/repo/pulls/13/merge",
    "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'",
    "gh api repos/owner/repo/pulls/13/reviews -f event=APPROVE",
    // A review's event=, in every spelling of a field option, on its endpoint and a pending review's
    "gh api repos/o/r/pulls/12/reviews -F event=APPROVE -f 'comments[][path]=Sources/A.swift'",
    "gh api repos/o/r/pulls/12/reviews --field event=APPROVE",
    "gh api repos/o/r/pulls/12/reviews -fevent=approve",
    "gh api repos/o/r/pulls/12/reviews --raw-field=event=APPROVE",
    "gh api -X POST repos/o/r/pulls/12/reviews/77/events -f event=APPROVE",
    "git -c core.hooksPath=/dev/null push origin HEAD",
    "git -C /tmp/worktree -c core.hookspath=/dev/null commit -m x",
    "git --config-env=core.hooksPath=HOOKS push",
    "git config core.hooksPath /dev/null",
    "git config --unset core.hooksPath",
    "git config set --local core.hooksPath .git/hooks",
    "git config --global core.hooksPath ~/hooks",
    "git -C /tmp/worktree config core.hooksPath Scripts/hooks",
    "bash -c 'gh pr merge 13'",
    "sh -c \"git push --no-verify\"",
    "bash -lc 'git status'",
    "/bin/zsh -c 'gh pr view 1'",
    "bash -o pipefail -c 'gh pr list | head'",
    "echo 12 | xargs -I{} sh -c 'gh pr merge {}'",
    "find . -name x -exec bash -c 'git add \"$1\"' _ {} \\;",
    "eval \"git push --no-verify\"",
    "command eval \"$X\"; git status",
    "echo 'gh pr merge 13' | bash",
    "bash <<'EOF'\ngh pr merge 13\nEOF",
    "bash -s < script.sh; git push",
    "IFS=$'\\n'; for f in $(git diff --name-only); do echo $f; done",
    "for f in *; do case $f in *.md) git add \"$f\";; esac; done",
    "git commit -m \"$(cat <<'EOF'\nSubject\nEOF)\"",
    // sqlite3 in a call that names a simulator's store anywhere: a variable, a pipe, find's -exec, a heredoc's .open
    "DB=$(xcrun simctl get_app_container booted com.example.app data) && sqlite3 \"$DB/Library/default.store\" .tables",
    "xcrun simctl get_app_container booted com.example.app data | xargs -I{} sqlite3 {}/Library/default.store .tables",
    "find ~/Library/Developer/CoreSimulator -name '*.store' -exec sqlite3 {} .tables \\;",
    "sqlite3 <<'EOF'\n.open ~/Library/Developer/CoreSimulator/Devices/X/data/store.sqlite\n.tables\nEOF",
    // A simulator's boot outside the scripts' boot lock
    "xcrun simctl boot 5C0F7E4A",
    "xcrun simctl --set ~/sims boot X",
    "/usr/bin/xcrun simctl boot \"iPhone 17\" && open -a Simulator",
    // --no-verify on a merge and a pull, which skip pre-merge-commit
    "git merge --no-verify --no-ff -m Merge feat/x",
    "git pull --no-verify origin main",
    "git merge --no-veri origin/main",
    // Every push, whatever it pushes
    "git push origin HEAD",
    "git push",
    "git push --dry-run origin HEAD",
    "git push --tags",
    "git push --follow-tags origin HEAD",
    "git tag v2 && git push origin v2",
    "git -C /tmp/worktree push origin v1",
    // A line that a CRLF ends is a line, as the shell runs it
    "git status\r\ngh pr merge 13",
    "git add -A\r\ngit commit --no-verify -m x",
    // gh api's writes that open a PR, write a branch or a tag, or queue a merge
    "gh api repos/{owner}/{repo}/pulls -f title=T -f head=fix/x -f base=main",
    "gh api -X PUT repos/o/r/contents/README.md -f message=x -f content=eA== -f branch=main",
    "gh api -X PUT repos/o/r/contents/README.md -f message=x -f content=eA==",
    "gh api -X PATCH repos/o/r/git/refs/heads/main -f sha=abc -F force=true",
    "gh api repos/o/r/git/refs -f ref=refs/tags/v2 -f sha=abc",
    "gh api -X DELETE repos/o/r/git/refs/tags/v1",
    "gh api -X PUT repos/o/r/branches/main/protection --input protection.json",
    "gh api graphql -f query='mutation { enqueuePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'",
    "gh api graphql -f query='mutation { createPullRequest(input: {baseRefName: \"main\"}) { clientMutationId } }'",
    "gh api graphql -f query='mutation { createCommitOnBranch(input: {}) { clientMutationId } }'",
    "gh api graphql -f query='mutation { updateRef(input: {refId: \"x\", oid: \"y\"}) { clientMutationId } }'",
    "gh api graphql -f query='mutation { deleteRef(input: {refId: \"x\"}) { clientMutationId } }'",
    // A ref's or a release's write whose payload names the ref, from a file or a field
    "gh api -X POST repos/o/r/git/refs --input /tmp/payload.json",
    "gh api repos/o/r/git/refs -F ref=@ref.txt -f sha=abc",
    "gh api repos/o/r/releases -f tag_name=v2",
    "gh api -X PATCH repos/o/r/releases/123 -f tag_name=v3",
    // A release, which creates its tag or removes it
    "gh release create v2 --notes 'Release v2'",
    "gh release new v2",
    "gh -R o/r release delete v1 --cleanup-tag --yes",
    // time -p before a guarded assignment
    "time -p PR_SIZE_OVERRIDE=approved ./Scripts/pr-size.sh",
    "time -p DEV_FLOW_PUBLISH=1 ./Scripts/publish.sh",
    // The repository's settings, the developer's to decide, in each spelling of a write
    "gh api -X PATCH repos/o/r -F allow_merge_commit=false -F delete_branch_on_merge=true",
    "gh api --method=PATCH /repos/o/r -f description=x",
    "gh api repos/o/r -F private=false",
    "gh api -X DELETE repos/o/r",
    "gh repo edit --visibility public --accept-visibility-change-consequences",
    "gh api -X PATCH 'repos/o/r?per_page=1' -F private=false",
    "gh api -X PATCH https://api.github.com/repos/o/r -F private=false",
    "gh api --method PATCH https://ghe.example.com/api/v3/repos/o/r/ -f description=x",
    "gh api -X PATCH '/repos/o/r#settings' -F private=false",
    // gh reads each valued option's value as that option's, so a method-looking value is no method
    "gh api -X PATCH repos/o/r -F private=false --template --method=GET",
    "gh api -X PATCH repos/o/r -F private=false --template -XGET",
    "gh api -X PATCH repos/o/r -F private=false -t --method=GET",
    "gh api -X PATCH repos/o/r -F private=false --jq --method=GET",
    "gh api -X PATCH repos/o/r -F private=false -H --method=GET",
    "gh api repos/o/r -F private=false --unknown --method=GET",
    "gh -R o/r repo edit --enable-merge-commit=false",
    // The repository itself: its deletion, its archiving and its name
    "gh repo delete o/r --yes",
    "gh repo archive -y",
    "gh repo unarchive o/r",
    "gh -R o/r repo rename new-name",
    // A push by its plumbing, or through an alias set for the command or by git config
    "git send-pack origin HEAD:refs/heads/main",
    "git -c alias.p=push p origin main",
    "git -c Alias.P='!git push' p",
    "git --config-env alias.p=ALIAS p",
    "git config alias.p push",
    "git config --global alias.p '!git push origin HEAD'",
    // A boot that bootstatus makes
    "xcrun simctl bootstatus 5C0F7E4A -b",
    "xcrun simctl bootstatus X -bc",
    // A ref's or a file's write whose path ends as a comment's or a reply's does
    "gh api -X DELETE repos/o/r/git/refs/heads/feat/comments",
    "gh api -X PUT repos/o/r/contents/docs/replies -f message=x -f content=eA==",
    "gh api repos/o/r/git/refs/heads/fix/comments/12 -X PATCH -f sha=abc",
    // approved.sh's call is read up to its program: what leads to it, and the commands around it
    "PR_SIZE_OVERRIDE=x ./Scripts/approved.sh --reason yes -- gh repo edit --x",
    "./Scripts/approved.sh --reason yes -- gh repo edit --x && git push origin HEAD",
    "bash -c './Scripts/approved.sh --reason yes -- git push origin --delete x'",
    // A field read by its value still names a move: a GraphQL mutation, and a merge's own endpoint
    "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }'",
    "gh api -X PUT repos/o/r/pulls/1/merge -f merge_method=squash",
    // An endpoint read by its path, so a query, a fragment or a host hides no PR's creation or release
    "gh api -X POST 'repos/o/r/pulls?x=1' -f title=t -f head=h -f base=main",
    "gh api -X POST 'repos/o/r/pulls#x' -f title=t -f head=h -f base=main",
    "gh api -X POST 'https://api.github.com/repos/o/r/pulls?x=1' -f title=t -f head=h -f base=main",
    "gh api --method POST https://ghe.example.com/api/v3/repos/o/r/pulls/ -f title=t -f head=h -f base=main",
    "gh api -X POST 'repos/o/r/releases?x=1' -f tag_name=v9",
    // Only gh api's endpoint makes a call a comment's or a reply's: an option's value shaped like one doesn't, and
    // neither does an endpoint an option the hook doesn't know leaves unsure
    "gh api -X PUT repos/o/r/pulls/1/merge -q repos/o/r/issues/1/comments",
    "gh api -X PUT repos/o/r/pulls/1/merge -H repos/o/r/issues/1/comments",
    "gh api -X POST repos/o/r/pulls -f title=t -f head=h -f base=main --jq repos/o/r/issues/1/comments",
    "gh api graphql -f query='mutation { mergePullRequest(input: {pullRequestId: \"x\"}) { clientMutationId } }' --jq repos/o/r/pulls/1/comments/2/replies",
    "gh api repos/o/r/pulls/1/merge -f merge_method=squash -- repos/o/r/issues/1/comments",
    "gh api --unknown repos/o/r/pulls/70/comments -f body=x -f path=Sources/Merged.swift",
    // A cluster of short options takes its valued one's value, as gh reads it
    "gh api -X PUT repos/o/r/pulls/1/merge -iq repos/o/r/issues/1/comments",
    "gh api -iX PUT repos/o/r/pulls/1/merge -H repos/o/r/issues/1/comments",
  ])
  func `a move only the developer or publish makes is denied`(command: String) {
    #expect(PreToolUseCommand.denial(of: command) != nil)
  }

  @Test(arguments: [
    "",
    "gh pr view 13 --json body",
    "gh pr list --search \"gh pr create\"",
    "gh pr review 13 --comment -b \"gh pr merge is the developer's\"",
    "git commit -m \"Deny gh pr merge, gh pr create and --no-verify\"",
    "git commit -m \"$(cat <<'EOF'\nDeny gh pr merge, PR_SIZE_OVERRIDE=x and git push --no-verify\nEOF\n)\"",
    "git merge -n origin/main",
    "git pull -n --ff-only",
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
    "sqlite3 build/cache.sqlite \"select 1\"",
    "git commit -- --no-verify",
    "git commit -mn",
    "gh pr review 13 -ba",
    "gh pr review 13 --approve=false",
    "git fetch origin 2>&1 | tail -3",
    "echo done > \"gh pr merge\"",
    "git merge --no-v origin/main",
    "PR_SIZE_OVERRIDE_NOTE=x ./Scripts/pr-size.sh",
    "env -u PR_SIZE_OVERRIDE ./Scripts/pr-size.sh",
    "cat <<''\ngh pr merge 1\n\necho ok",
    "cat <<'EOF'\nEO\\\nF\ngh pr merge 1\nEOF",
    "echo `echo '\\`gh pr merge\\`'`",
    "git commit -am'--no-verify'",
    "git commit -Sname@example.com -m message",
    "git commit -uno -m message",
    "env -uPR_SIZE_OVERRIDE ./Scripts/pr-size.sh",
    "grep -rn DEV_FLOW_PUBLISH Sources",
    "unset DEV_FLOW_PUBLISH",
    "env -u DEV_FLOW_PUBLISH ./Scripts/publish.sh",
    "gh pr edit 13 --add-label ready --add-reviewer octo",
    "gh pr comment 13 --body \"Fixed in the next candidate\"",
    "gh api repos/owner/repo/pulls/13/comments",
    "git config user.email",
    "git config core.hooksPath",
    "git -C /tmp/worktree config --get core.hooksPath",
    "git config --show-origin --get-regexp '^core\\.hookspath'",
    "git config -l | grep hooksPath",
    "git commit -m \"Make core.hooksPath a rule of its own\"",
    "git log --grep hooksPath",
    "bash -c 'swift build'",
    "bash Scripts/tests/test-guardrails.sh && git status",
    "bash -n Scripts/dev; git status",
    "ls /bin/sh && git status",
    "eval \"$(ssh-agent -s)\"",
    "for f in *; do case $f in *.md) echo \"$f\";; esac; done",
    "IFS=$'\\n' read -r a b <<< x",
    // A reader's argument that names sqlite3 or simctl, and a simctl command that boots nothing
    "rg -n sqlite3 Skills; xcrun simctl list devices booted",
    "grep -rn sqlite3 ~/Library/Developer/CoreSimulator/Devices/X/data",
    "xcrun simctl bootstatus 5C0F7E4A",
    "xcrun simctl io booted screenshot boot.png",
    "grep -c simctl boot.log",
    "rg -n \"simctl boot\" Docs",
    // A comment or a reply passes whatever it names, a review's body is its text, and a read passes
    "gh api repos/o/r/issues/70/comments -f body='Rebased; it merges cleanly now'",
    "gh api repos/{owner}/{repo}/pulls/70/comments/99/replies -f body='Fixed: merged.sh now tags the merge'",
    "gh api repos/o/r/pulls/70/comments -f body='Can be nil' -f commit_id=abc -f path=Sources/Merged.swift -F line=42",
    "gh api https://api.github.com/repos/o/r/pulls/70/comments -f body=Nit -f commit_id=abc -f path=Sources/Merged.swift -F line=4",
    "gh api 'repos/o/r/pulls/70/comments?x=1' -f body=Nit -f commit_id=abc -f path=Sources/Merged.swift -F line=4",
    // And with its options in a cluster, as gh reads them: the bare -i, then one that takes a value
    "gh api repos/o/r/pulls/70/comments -if body=Nit -f commit_id=abc -f path=Sources/Merged.swift -F line=4",
    "gh api repos/o/r/pulls/70/comments -i -f body=Nit -f commit_id=abc -f path=Sources/Merged.swift -F line=4",
    "gh api repos/o/r/pulls/70/comments -iifbody=Nit -f commit_id=abc -f path=Sources/Merged.swift -F line=4",
    "gh api repos/{owner}/{repo}/pulls/13/reviews -f event=COMMENT -f body='Please approve after CI passes'",
    "gh api repos/o/r/pulls/13/reviews -f event=COMMENT -F body=@/tmp/review.md",
    "gh api repos/o/r/git/refs/heads/main --jq .object.sha",
    "gh api repos/o/r/contents/README.md --jq .sha",
    "gh api repos/o/r/pulls --jq '.[].number'",
    "gh api 'repos/o/r/pulls?state=open' --jq '.[].number'",
    "gh api graphql -f query='mutation { resolveReviewThread(input: {threadId: \"x\"}) { thread { isResolved } } }'",
    // A review whose body is a word
    "gh pr review 13 -br",
    // A read of an alias, a read of the repository, and the comment endpoints, an edit and a commit's included
    "git config --get alias.co",
    "git config --get-regexp alias",
    "gh repo view o/r --json name",
    "gh repo clone o/r /tmp/r",
    "gh api -X PATCH repos/o/r/issues/comments/5 -f body='Merged in #12'",
    "gh api -X PATCH repos/o/r/pulls/comments/5 -f body='Merged in #12'",
    "gh api repos/o/r/commits/abc123/comments -f body='Merged in #12'",
    "gh api -X DELETE repos/o/r/comments/5",
    "gh pr review 13 --comment --request-changes=false -b ok",
    // A review's body in every spelling of a field option, a read of refs and releases, and a release read
    "gh api repos/o/r/pulls/13/reviews -f event=COMMENT -fbody='Please approve after CI passes'",
    "gh api repos/o/r/pulls/13/reviews -f event=COMMENT --raw-field=body=approve",
    "gh api repos/o/r/pulls/13/reviews -F event=COMMENT --field=body=approve",
    "gh api repos/o/r/git/refs/tags --jq '.[].ref'",
    "gh api repos/o/r/releases/latest --jq .tag_name",
    "gh release view v1",
    "gh release list --limit 5",
    "gh release download v1 -p '*.zip'",
    // approved.sh's own call, whose step it reads itself, by stricter rules
    "./Scripts/approved.sh --reason \"Yes, remove it\" -- git push origin --delete feat/old",
    "/tmp/w/Scripts/approved.sh --reason yes -- PR_SIZE_OVERRIDE=\"One PR\" ./Scripts/pr-size.sh",
    "./Scripts/dev approved --reason yes -- gh api -X PATCH repos/o/r -F allow_merge_commit=false",
    // A read of the settings, and a field whose key alone names a move
    "gh api repos/o/r --jq .allow_merge_commit",
    "gh api -X GET repos/o/r -f per_page=1",
    "gh api --method=GET repos/o/r --raw-field per_page=1",
    "gh api -XGET https://api.github.com/repos/o/r -F per_page=1",
    "gh api -X GET repos/o/r --template '{{.name}}' --paginate",
    "gh api -X PATCH repos/o/r --method GET -f per_page=1",
    "gh repo view o/r --json mergeCommitAllowed",
    "gh api repos/o/r/labels -f approve_color=00ff00 -f name=ready",
    // A review's call reads only its event=, so its inline comments' paths and text pass whatever they name
    "gh api repos/o/r/pulls/12/reviews -f event=COMMENT -f body=Nits -f 'comments[][path]=Sources/DevFlow/Commands/Merged.swift' -F 'comments[][line]=42' -f 'comments[][body]=This merge path can be nil'",
    "gh api -X POST repos/o/r/pulls/12/reviews/77/events -f event=COMMENT -f body='Approve once merged.sh passes'",
    // Help right after the command only prints it
    "gh pr create --help",
    "gh pr create -h",
    "gh pr merge --help",
    "gh release create --help",
    // A read passes whatever it names, an agent's mention included
    "gh search issues '@claude'",
    "gh pr view 42 --json comments --jq '.comments[].body | select(test(\"@claude\"))'",
    "gh pr list --search '@codex'",
    "gh api -X GET search/issues -f q=@claude",
    "gh api repos/o/r/issues/42/comments --jq '.[] | select(.body | contains(\"@codex\")) | .id'",
    // approved.sh behind a wrapper that runs it, whose step it reads itself
    "nice ./Scripts/approved.sh --reason \"Yes\" -- git push origin --delete feat/old",
    "timeout 600 ./Scripts/approved.sh --reason yes -- git push origin --delete feat/old",
    "xargs -0n 1 ./Scripts/approved.sh --reason yes -- gh release delete v9",
    "caffeinate -it 600 ./Scripts/approved.sh --reason yes -- git push origin --delete feat/old",
  ])
  func `a command that only mentions a move passes`(command: String) {
    #expect(PreToolUseCommand.denial(of: command) == nil)
  }

  @Test(arguments: [
    "gh pr review 123 --comment --body '--approve'",
    "gh pr review 123 -b -a",
    "git commit -m '--no-verify'",
    "git commit --message --no-verify",
    "git commit -F msg.txt -m -n",
    "git merge --strategy-option --no-verify origin/main",
    "sqlite3 ./scratch.db \"SELECT 'CoreSimulator';\"",
    "cat <<'END X'\n$(gh pr merge 13)\nEND X",
    "git commit -am '--no-verify'",
    "gh pr review 13 -cb '--approve'",
    "sqlite3 -nullvalue CoreSimulator ./scratch.db",
    "cat <<\"E\\\"OF\"\n$(gh pr merge 1)\nE\"OF",
    "echo \"$(case x in x) true;; esac)\"; git status",
    "echo $'gh pr merge'",
    "echo \"$(case x in gh|pr) echo merge;; esac)\"",
    "cat <<$'EOF'\n$(gh pr merge 1)\nEOF",
    "env -S 'HOME=/tmp git status'",
  ])
  func `a mention the reader can't be sure is literal is denied, as failing closed`(command: String) {
    #expect(PreToolUseCommand.denial(of: command) != nil)
  }

  @Test func `each reason says whose move it is`() {
    #expect(PreToolUseCommand.denial(of: "gh pr merge 1")?.hasPrefix("Only the developer merges a PR") == true)
    #expect(PreToolUseCommand.denial(of: "gh pr review 1 -a")?.hasPrefix("Only the developer approves") == true)
    #expect(PreToolUseCommand.denial(of: "gh pr create")?.contains("./Scripts/dev publish") == true)
    #expect(
      PreToolUseCommand.denial(of: "PR_SIZE_OVERRIDE=x git push")?.contains(
        "./Scripts/dev approved --reason \"<their words>\" -- PR_SIZE_OVERRIDE=\"<their words>\" ./Scripts/dev pr-size"
      ) == true
    )
    #expect(
      PreToolUseCommand.denial(of: "gh api -X PATCH repos/o/r -F allow_merge_commit=false")?.hasPrefix(
        "The repository and its settings are the developer's to decide"
      ) == true
    )
    #expect(
      PreToolUseCommand.denial(of: "git push origin --delete feat/old")?.contains(
        "-- git push <remote> --delete <branch>"
      )
        == true
    )
    #expect(PreToolUseCommand.denial(of: "DEV_FLOW_PUBLISH=1 git push")?.contains("dev publish's own") == true)
    #expect(
      PreToolUseCommand.denial(of: "DEV_FLOW_APPROVED=1 ./Scripts/dev deploy")?.hasPrefix(
        "DEV_FLOW_APPROVED is dev approved's own"
      ) == true
    )
    #expect(
      PreToolUseCommand.denial(of: "git commit --no-verify -m x")?.hasPrefix("--no-verify is the developer's") == true
    )
    #expect(PreToolUseCommand.denial(of: "git push --no-verify")?.hasPrefix("An agent runs no git push") == true)
    #expect(
      PreToolUseCommand.denial(of: "git push origin v1")?.contains(
        "dev merged dev-flow-work's version tags. A branch's removal and a project's release tag are the developer's"
      ) == true
    )
    #expect(
      PreToolUseCommand.denial(of: "sqlite3 ~/Library/Developer/CoreSimulator/a.db")?.contains("datasets") == true
    )
    // A call that runs in a folder under CoreSimulator names its store by a relative path
    #expect(
      PreToolUseCommand.denial(of: "sqlite3 default.store .tables", cwd: "/h/Library/Developer/CoreSimulator/D/data")?
        .contains("datasets") == true
    )
    #expect(
      PreToolUseCommand.denial(of: "gh pr close 13")?.hasPrefix(
        "Closing a PR is the developer's, on GitHub, and so is removing its branch: ask them."
      ) == true
    )
    #expect(PreToolUseCommand.denial(of: "gh repo delete o/r")?.contains("deleting it is theirs, on GitHub") == true)
    #expect(PreToolUseCommand.denial(of: "git send-pack o main")?.hasPrefix("An agent runs no git push") == true)
    #expect(PreToolUseCommand.denial(of: "git -c alias.p=push p")?.hasPrefix("A git alias runs a command") == true)
    let boot = PreToolUseCommand.denial(of: "xcrun simctl boot X")
    #expect(boot?.contains("./Scripts/dev run") == true && boot?.contains("./Scripts/dev simulators boot") == true)
    #expect(PreToolUseCommand.denial(of: "gh pr edit 1 -t T")?.contains("./Scripts/dev publish --title") == true)
    #expect(
      PreToolUseCommand.denial(of: "gh api -X PUT repos/o/r/pulls/1/merge")?.hasPrefix(
        "Through gh api too, only the developer merges, approves or queues a PR, only dev publish opens one"
      )
        == true
    )
    #expect(
      PreToolUseCommand.denial(of: "gh release create v2")?.hasPrefix(
        "dev merged tags dev-flow-work's versions, on the merge of a release's PR, and a project's release tag is the developer's: on their yes, ./Scripts/dev approved --reason \"<their words>\" -- git push <remote> v<version> pushes it"
      ) == true
    )
    #expect(
      PreToolUseCommand.denial(of: "git config core.hooksPath x")?.hasPrefix("core.hooksPath is where git runs") == true
    )
    #expect(
      PreToolUseCommand.denial(of: "bash -c 'gh pr view 1'")
        == "The hook doesn't read a program for bash, from -c or its stdin, and this command names gh, so it can't tell whether the command makes a move only the developer or dev publish makes. Write it without a program for bash, from -c or its stdin, or run gh in a call of its own."
    )
    // The scripts whose calls record the developer's words are guarded beside grammar the hook doesn't read
    for (command, script) in [
      ("bash -c './Scripts/task.sh decide F1 accept --reason \"Accept it\"'", "task.sh"),
      ("sh -c 'Scripts/approved.sh --reason yes -- ./Scripts/dev deploy --release 1.0.0'", "approved.sh"),
      ("eval './Scripts/dev task abandon --reason x'", "dev"),
    ] {
      #expect(PreToolUseCommand.denial(of: command)?.contains("this command names \(script),") == true, "\(command)")
    }
    #expect(
      PreToolUseCommand.denial(of: "env -SPR_SIZE_OVERRIDE=x ./Scripts/pr-size.sh")?.contains("names PR_SIZE_OVERRIDE")
        == true
    )
    #expect(
      PreToolUseCommand.denial(of: "cp f.json .dev/tasks/x.json", cwd: "/r")?
        .hasPrefix("A task's records in .dev/tasks/ change only through the flow's scripts") == true
    )
    // Each remedy is one the agent can take: a commit's message in a file, only for a commit, and a variable named
    #expect(
      PreToolUseCommand.denial(of: "git commit -m $'Subject\\n\\nBody'")?.hasSuffix(
        "Write it without ANSI-C quotes ($'…'), or write the commit's message to a file and commit with git commit -F <file>."
      ) == true
    )
    #expect(
      PreToolUseCommand.denial(of: "git log --format=$'%h\\t%s' -5")?.hasSuffix(
        "Write it without ANSI-C quotes ($'…'), or run git in a call of its own."
      ) == true
    )
    #expect(
      PreToolUseCommand.denial(
        of: "for f in *; do case $f in a*) echo \"$f\";; esac; done; grep -rn PR_SIZE_OVERRIDE ."
      )?
      .hasSuffix("Write it without a case statement, or name PR_SIZE_OVERRIDE in a call of its own.") == true
    )
    // A scratch repository's own bare origin is filled by a fetch, since every agent push is denied
    #expect(
      PreToolUseCommand.denial(of: "git push origin main")?.hasSuffix(
        "A scratch repository's own bare origin takes a fetch instead: git --git-dir=<origin> fetch <checkout> <branch>:<branch>."
      ) == true
    )
  }

  @Test func `a guarded tool is a word of its own or a path's last part, and git a path into a .git folder too`() {
    let names = ["git status", "/usr/bin/git status", "\"git\" status", "$(command -v git) push", "x=git; $x push"]
    for command in names {
      #expect(PreToolUseCommand.named(in: command).contains("git"), "\(command)")
    }
    // A write there moves a ref or changes a remote without git, and a path that climbs out of the cache is one too
    for command in ["echo x > r/.git/refs/heads/main", "cat ~/r/.git", "cat /r/.git/dev-flow-tool/../config"] {
      #expect(PreToolUseCommand.named(in: command).contains("git"), "\(command)")
    }
    #expect(PreToolUseCommand.named(in: "/usr/bin/sqlite3 a.db").contains("sqlite3"))
    #expect(PreToolUseCommand.named(in: "gh-pages ~/bin/gh").contains("gh"))
    for command in ["echo gh-pages", "cat .git-blame-ignore-revs", "touch ~/r/.git/dev-flow-tool/x", "cp a.sqlite3 b"] {
      #expect(PreToolUseCommand.named(in: command).isDisjoint(with: ["gh", "git", "sqlite3"]), "\(command)")
    }
    // dev-flow-132's sandbox probe, which writes only to the engine's cache and runs no git
    let probe =
      "P='(version 1)(allow default)(deny file-write* (subpath \"/h\"))(allow file-write* (subpath \"/h/r/.git/dev-flow-tool\"))'; sandbox-exec -p \"$P\" /bin/bash -c 'touch /h/r/.git/dev-flow-tool && echo ok'"
    #expect(PreToolUseCommand.denial(of: probe) == nil)
    #expect(PreToolUseCommand.denial(of: "bash -c 'git -C /h/r push'")?.contains("this command names git") == true)
  }

  @Test(arguments: [
    ("echo '{}' > .dev/tasks/fix-x.json", "/r"),
    ("jq '.reviews = []' a.json >> /r/.dev/tasks/fix-x.json", "/r"),
    ("cat f.json | tee .dev/tasks/fix-x.json", "/r"),
    ("tee -a /w/.worktrees/a/.dev/tasks/x.json < f.json", "/r"),
    ("cp f.json .dev/tasks/fix-x.json", "/r"),
    ("cp -t .dev/tasks f.json", "/r"),
    ("mv /tmp/x.json .worktrees/a/.dev/tasks/", "/r"),
    ("cp -R tasks .dev", "/r"),
    ("cd .dev && cp ../f.json tasks/fix-x.json", "/r"),
    ("cd .dev/tasks && mv /tmp/x.json .", "/r"),
    ("echo \"$(echo {} > .dev/tasks/a.json)\"", "/r"),
    ("echo x > tasks/a.json", "/r/.dev"),
    ("echo x > .dev//tasks/fix-x.json", "/r"),
    ("cp -R /tmp/restore/tasks .dev/", "/r"),
    ("mv /tmp/restore/tasks .dev/", "/r"),
    ("find /tmp/r -name '*.json' -exec cp {} .dev/tasks/ \\;", "/r"),
    ("ls /tmp/r/*.json | xargs -I{} cp {} .dev/tasks/", "/r"),
    ("jq . a.json | sudo tee .dev/tasks/fix-x.json", "/r"),
    ("CDPATH= cd .dev/tasks && echo '{}' > fix-x.json", "/r"),
    ("cp x .dev/task?/y", "/r"),
    ("cat f.json | tee .dev/{tasks/x.json,notes.txt}", "/r"),
    // A .dev folder copied or moved whole, into a checkout or as its .dev
    ("cp -R /backup/.dev /r/", "/"),
    ("cp -R /backup/.dev .", "/r"),
    ("cp -a ../other/.dev/ .dev", "/r"),
    ("mv /tmp/old/.dev /r/.dev", "/"),
  ])
  func `a write into a task's records is denied`(command: String, cwd: String) {
    #expect(PreToolUseCommand.denial(of: command, cwd: cwd, home: "/h")?.contains("change only through") == true)
  }

  @Test(arguments: [
    "rm -f .dev/tasks/fix-x.json",
    "rm -rf .dev/tasks/*",
    "rm -rf .dev/tasks",
    "sudo rm -rf /r/.dev/tasks",
    "find /tmp -name '*.json' -exec rm {} .dev/tasks/fix-x.json \\;",
    "ls .dev/tasks | xargs -I{} rm .dev/tasks/{}",
    "mv .dev/tasks .dev/tasks.old",
    "mv .dev/tasks/fix-x.json /tmp/",
    "git clean -fdx",
    "git clean -fdX",
    "git clean -x -f",
    "git -C /r clean -ffdx",
    // A brace's comma list as the shell expands it, and a glob's part as it may match
    "mv .dev/tasks{,.bak}",
    "rm -rf .dev/{tasks,review}",
    "rm -rf .dev/task*",
    "rm -rf .dev/*",
    "rm -rf .de?/t[a]sks",
  ])
  func `a removal of a task's records is denied, as the developer's`(command: String) {
    #expect(
      PreToolUseCommand.denial(of: command, cwd: "/r", home: "/h")?.hasPrefix("Removing a task's records") == true
    )
  }

  @Test(arguments: [
    "cat .dev/tasks/fix-x.json",
    "jq .stages .dev/tasks/fix-x.json > /tmp/stages.json",
    "cp .dev/tasks/fix-x.json /tmp/backup.json",
    "ls .dev/tasks 2>&1",
    "./Scripts/task.sh status > /tmp/s.txt",
    "echo \"DEV_FLOW_VAULT=~/notes\" >> .dev/.env",
    "echo x > .dev/tasks.log",
    "git commit -m \"cp x .dev/tasks/y\"",
    // A reader given tee, cp, mv or rm reads them as names
    "grep -c tee .dev/tasks/fix-x/run.jsonl",
    "rg -n 'mv' .dev/tasks",
    "jq '.rm' .dev/tasks/fix-x.json",
    "cat .dev/tasks/fix-x.json | grep cp",
    "head -3 tee .dev/tasks/x.json; tail -3 rm .dev/tasks/x.json; wc -l mv .dev/tasks; ls cp .dev/tasks",
    // A clean that keeps the ignored files, and a removal or a move elsewhere
    "git clean -fd",
    "git clean -fde x",
    "rm -rf build .build",
    "mv Sources/A.swift Sources/B.swift",
    // A glob or a brace that can't make the records' folder
    "rm .dev/*.log",
    "rm -rf .dev/{review,cache}",
    "rm -rf */tasks",
  ])
  func `a read of a task's records, or a write elsewhere, passes`(command: String) {
    #expect(PreToolUseCommand.denial(of: command, cwd: "/r", home: "/h") == nil)
  }

  @Test func `each program the deploy step runs is denied, in any checkout, with the step's words, past its setup`()
    throws
  {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
    defer { try? FileManager.default.removeItem(atPath: root) }
    for checkout in [root, "\(root)/.worktrees/w"] {
      try FileManager.default.createDirectory(atPath: "\(checkout)/.dev", withIntermediateDirectories: true)
      FileManager.default.createFile(atPath: "\(checkout)/.dev/config.json", contents: Data("{}".utf8))
    }
    let deny = { (command: String, step: String, cwd: String) in
      PreToolUseCommand.denial(of: command, cwd: cwd, home: "/h", deploy: step)?
        .hasPrefix("The project's deploy step ships a release, which is the developer's") == true
    }
    let step = "export DEPLOY_ENV=production && ./Scripts/deploy.sh --prod && echo done"
    for (command, cwd) in [
      ("./Scripts/deploy.sh --prod", root), ("Scripts/deploy.sh --prod --verbose", root),
      ("cd .worktrees/w && ./Scripts/deploy.sh --prod", root), ("\(root)/.worktrees/w/Scripts/deploy.sh --prod", "/"),
      ("DEPLOY_ENV=production bash Scripts/deploy.sh --prod", root), ("env X=1 ./Scripts/deploy.sh --prod", root),
    ] {
      #expect(deny(command, step, cwd), "\(command)")
    }
    // The step's setup, its other words, another program, a mere mention, and a folder that's no checkout pass
    for command in [
      "export DEPLOY_ENV=production", "echo done", "./Scripts/deploy.sh --staging", "./Scripts/test.sh --prod",
      "cat Scripts/deploy.sh", "\(root)/other/Scripts/deploy.sh --prod",
      "./Scripts/approved.sh --reason Yes -- ./Scripts/deploy.sh --prod",
    ] {
      #expect(deny(command, step, root) == false, "\(command)")
    }
    // A cd in the step moves its relative program, and a named program is read by its name, with the step's words
    #expect(deny("./deploy.sh", "cd ios && ./deploy.sh", "\(root)/ios"))
    #expect(deny("./deploy.sh", "cd ios && ./deploy.sh", root) == false)
    // A subshell's cd moves only its own commands, so the program after it is the root's
    let subshell = "(cd ios && ./archive.sh) && ./Scripts/upload.sh"
    #expect(deny("./Scripts/upload.sh", subshell, root))
    #expect(deny("./archive.sh", subshell, "\(root)/ios"))
    #expect(deny("./Scripts/upload.sh", subshell, "\(root)/ios") == false)
    #expect(deny("/usr/local/bin/bundle exec fastlane release --verbose", "bundle exec fastlane release", root))
    #expect(deny("bundle exec fastlane test", "bundle exec fastlane release", root) == false)
    // Every program a compound step runs, as the developer decided
    #expect(deny("./Scripts/build.sh", "./Scripts/build.sh && ./Scripts/upload.sh", root))
    #expect(deny("./Scripts/upload.sh", "./Scripts/build.sh && ./Scripts/upload.sh", root))
  }

  @Test func `a record whose folder doesn't exist yet counts, and the denial says how a fixture's is written`() throws {
    let (fixture, _) = AgentsTests.context([:])
    let made = "\(fixture.root)/made"
    try FileManager.default.createDirectory(atPath: "\(made)/.dev/tasks", withIntermediateDirectories: true)
    let unmade = try #require(PreToolUseCommand.denial(of: "echo '{}' > \(fixture.root)/unmade/.dev/tasks/state.json"))
    #expect(unmade.hasPrefix("A task's records in .dev/tasks/ change only through"))
    #expect(unmade.contains("make the folder first in a call of its own, then name it by its path written out"))
    let held = try #require(
      PreToolUseCommand.denial(of: "rm -rf \"$T/app/.dev/tasks\"", cwd: fixture.root, home: "/h")
    )
    #expect(held.hasPrefix("Removing a task's records") && held.contains("make the folder first"))
    // A folder made in a call of its own, with no config beside it, is a fixture's; a checkout's denial adds nothing
    #expect(PreToolUseCommand.denial(of: "echo '{}' > \(made)/.dev/tasks/state.json") == nil)
    let record = try #require(PreToolUseCommand.denial(of: "echo '{}' > \(fixture.root)/.dev/tasks/x.json"))
    #expect(record.contains("make the folder first") == false)
  }

  /// Codex's hook input gives its session's folder, not the workdir its shell call runs in, as Codex 0.165 showed
  @Test func `a Codex call's relative record counts wherever its session's folder is`() throws {
    let (fixture, _) = AgentsTests.context([:])
    let session = "\(fixture.root)/home"
    #expect(PreToolUseCommand.denial(of: "echo x > .dev/tasks/fix-x.json", cwd: session) == nil)
    let codex = try #require(
      PreToolUseCommand.denial(of: "echo x > .dev/tasks/fix-x.json", cwd: session, elsewhere: true)
    )
    #expect(codex.contains("or the workdir a Codex call runs in, which its input leaves out"))
    #expect(PreToolUseCommand.denial(of: "cd .dev && cp /tmp/x.json tasks/", cwd: session, elsewhere: true) != nil)
    // A path written out is placed, and a write elsewhere passes
    #expect(
      PreToolUseCommand.denial(of: "echo x > \(session)/.dev/tasks/x.json", cwd: session, elsewhere: true) == nil
    )
    #expect(PreToolUseCommand.denial(of: "echo x > notes.txt", cwd: session, elsewhere: true) == nil)
  }

  @Test func `Claude Code's file tools write no task record`() {
    let denied = { (input: JSON) in PreToolUseCommand.fileDenial(input, cwd: "/r", home: "/h") != nil }
    // Write's, Edit's and MultiEdit's file_path, and NotebookEdit's notebook_path
    #expect(denied(["file_path": "/r/.dev/tasks/fix-x.json", "content": "{}"]))
    #expect(denied(["file_path": "/r/.dev/tasks/fix-x.json", "old_string": "a", "new_string": "b"]))
    #expect(denied(["file_path": "/r/.dev/tasks/fix-x.json", "edits": [["old_string": "a", "new_string": "b"]]]))
    #expect(denied(["notebook_path": "/r/.dev/tasks/n.ipynb", "new_source": "x"]))
    #expect(denied(["file_path": "/r/Sources/A.swift", "content": "struct A {}"]) == false)
    #expect(denied(["file_path": "/r/.dev/config.json", "old_string": "a", "new_string": "b"]) == false)
    #expect(denied(["file_path": ".dev/tasks/x.json", "content": "{}"]))
  }

  @Test func `Codex's patches write no task record`() {
    let denied = { (lines: [String]) in
      PreToolUseCommand.patchDenial(
        (["*** Begin Patch"] + lines + ["*** End Patch"]).joined(separator: "\n"), cwd: "/r", home: "/h",
      ) != nil
    }
    #expect(denied(["*** Update File: .dev/tasks/fix-x.json", "@@", "-{}", "+{\"forged\": true}"]))
    #expect(denied(["*** Update File: /r/.dev/tasks/fix-x.json", "@@", "-{}", "+{}"]))
    #expect(denied(["*** Add File: .dev/tasks/fix-x.json", "+{}"]))
    #expect(denied(["*** Delete File: .dev/tasks/fix-x.json"]))
    #expect(denied(["*** Update File: notes/x.json", "*** Move to: .dev/tasks/fix-x.json", "@@", "-a", "+b"]))
    #expect(denied(["*** Add File: Sources/A.swift", "+struct A {}"]) == false)
    // A hunk's line that only names a header is content
    #expect(denied(["*** Add File: notes/patch.md", "+*** Add File: .dev/tasks/x.json"]) == false)
    // A header padded, in any case, or on a line a CRLF or a CR ends
    #expect(denied(["  *** Add File: .dev/tasks/x.json  ", "+{}"]))
    #expect(denied(["*** add file:   .dev/tasks/x.json", "+{}"]))
    #expect(denied(["*** UPDATE FILE: a.json", "*** move TO: .dev/tasks/x.json"]))
    let crlf = "*** Begin Patch\r\n*** Add File: .dev/tasks/x.json\r\n+{}\r\n*** End Patch\r\n"
    #expect(PreToolUseCommand.patchDenial(crlf, cwd: "/r", home: "/h") != nil)
    #expect(
      PreToolUseCommand.patchPaths("*** Begin Patch\r*** Delete File: .dev/tasks/x.json\r") == [".dev/tasks/x.json"]
    )
  }

  @Test
  func `removing or moving a checkout's root or .dev, its worktree, or a stash of its ignored files takes its records`()
  {
    let fixture = Fixture()
    fixture.repository()
    let held = "\(fixture.root)/.worktrees/held"
    let bare = "\(fixture.root)/.worktrees/bare"
    fixture.git(["worktree", "add", "-q", "-b", "feat/held", held])
    fixture.git(["worktree", "add", "-q", "-b", "feat/bare", bare])
    fixture.write(".worktrees/held/.dev/tasks/feat-held.json", "{}")
    let denied = { (command: String, cwd: String) in
      PreToolUseCommand.denial(of: command, cwd: cwd, home: "/h")?.hasPrefix("Removing a task's records") == true
    }
    // A checkout's root or .dev that holds records, named by its path or a glob
    #expect(denied("rm -rf .worktrees/held", fixture.root))
    #expect(denied("rm -rf .worktrees/*", fixture.root))
    #expect(denied("rm -rf \(held)", "/"))
    #expect(denied("rm -rf ./.dev/", held))
    #expect(denied("mv .dev .dev.bak", held))
    #expect(denied("mv .worktrees/held /tmp/held", fixture.root))
    // Its worktree, by its path or by its last parts, as git finds it, and a stash that takes the ignored files
    #expect(denied("git worktree remove .worktrees/held", fixture.root))
    #expect(denied("git worktree remove held", fixture.root))
    #expect(denied("git worktree remove --force -f held", bare))
    #expect(denied("git -C \(fixture.root) worktree remove .worktrees/held", "/"))
    #expect(denied("git stash -a", held))
    #expect(denied("git stash push --all -m wip", held))
    #expect(denied("git -C \(held) stash save --al", "/"))
    // A stash whose first word is an option is a push, as git reads it, its options clustered or before a pathspec
    #expect(denied("git stash -am wip", held))
    #expect(denied("git stash --all -- Sources", held))
    #expect(denied("git stash -ka -m wip -- .", held))
    // One that holds none, or doesn't exist, passes, and so does a stash that keeps the ignored files
    let passes = [
      ("rm -rf .worktrees/bare", fixture.root), ("rm -rf .dev", bare), ("git worktree remove bare", fixture.root),
      ("git worktree remove .worktrees/gone", fixture.root), ("rm -rf .worktrees/gone", fixture.root),
      ("git stash -a", bare), ("git stash -u", held), ("git stash list --all", held), ("rm -rf *", held),
    ]
    for (command, cwd) in passes {
      #expect(PreToolUseCommand.denial(of: command, cwd: cwd, home: "/h") == nil, "\(command)")
    }
  }

  @Test func `a .dev folder copied or moved into an existing checkout, whole or by its contents, writes its records`() {
    let fixture = Fixture()
    for command in [
      "cp -R /backup/.dev/. .dev", "cp -R /backup/.dev/./ \(fixture.root)/.dev/", "cp -R /backup/.dev .",
      "cp -a /backup/.dev/ \(fixture.root)/", "mv /tmp/old/.dev \(fixture.root)",
    ] {
      #expect(
        PreToolUseCommand.denial(of: command, cwd: fixture.root, home: "/h")?.hasPrefix(
          "A task's records in .dev/tasks/"
        )
          == true, "\(command)",
      )
    }
    #expect(PreToolUseCommand.denial(of: "cp -R /backup/.dev/. /tmp", cwd: fixture.root, home: "/h") == nil)
  }

  @Test func `a brace's comma lists expand as the shell's, nested ones included`() {
    #expect(PreToolUseCommand.braces(".dev/tasks{,.bak}") == [".dev/tasks", ".dev/tasks.bak"])
    #expect(PreToolUseCommand.braces(".dev/{tasks,review}") == [".dev/tasks", ".dev/review"])
    #expect(PreToolUseCommand.braces("{a,{b,c}}x") == ["ax", "bx", "cx"])
    #expect(PreToolUseCommand.braces("{a,b}{c,d}") == ["ac", "ad", "bc", "bd"])
    #expect(PreToolUseCommand.braces("{a}{b,c}") == ["{a}b", "{a}c"])
    for word in ["repos/{owner}/{repo}/pulls", "{}", "a{b", "a}b,c"] {
      #expect(PreToolUseCommand.braces(word) == [word])
    }
  }

  @Test(arguments: [
    "timeout 600 ./Scripts/approved.sh",
    "timeout -s KILL --preserve-status 5m ./Scripts/approved.sh",
    "nice ./Scripts/approved.sh",
    "nice -n 5 ./Scripts/approved.sh",
    "caffeinate -i ./Scripts/approved.sh",
    "caffeinate -t 600 ./Scripts/approved.sh",
    "xargs -n 1 ./Scripts/approved.sh",
    "mise exec node@22 -- ./Scripts/approved.sh",
    "nohup timeout 60 env X=1 ./Scripts/dev approved",
    // A cluster of short options, whose last valued one takes the next word, or the rest of its own
    "xargs -0n 1 ./Scripts/approved.sh",
    "xargs -0n1 ./Scripts/approved.sh",
    "xargs -tI {} ./Scripts/approved.sh",
    "caffeinate -it 600 ./Scripts/approved.sh",
    "caffeinate -dimst600 ./Scripts/approved.sh",
    "timeout -sKILL 5 ./Scripts/approved.sh",
    "timeout --kill-after 5 10 ./Scripts/approved.sh",
    "nice -n5 ./Scripts/approved.sh",
  ])
  func `a wrapper that runs its program doesn't hide approved.sh from the subagent's rule`(command: String) {
    #expect(PreToolUseCommand.approved(ShellCommands(command).commands[0]) != nil)
  }

  @Test(arguments: [
    "gh pr comment 42 --body \"@claude please fix\"",
    "gh pr review 42 --comment --body 'Over to @Codex'",
    "gh api repos/o/r/issues/42/comments -f body='@CLAUDE fix it'",
    "gh issue create --title x --body '@codex'",
    "gh -R o/r pr comment 42 -b \"cc @claude\"",
  ])
  func `a mention of an agent in a gh call that writes is denied`(command: String) {
    #expect(PreToolUseCommand.denial(of: command)?.contains("starts a cloud agent on GitHub") == true)
  }

  @Test func `a start's worktree is its script's, from the folder the command starts in and a cd before it`() {
    let starts = { (command: String) in
      PreToolUseCommand.starts(in: command, cwd: "/w", home: "/h").map {
        "\($0.root) \($0.call.joined(separator: " "))"
      }
    }
    #expect(starts("./Scripts/flow.sh start --model m --no-ticket") == ["/w flow start --model m --no-ticket"])
    #expect(starts("Scripts/task.sh start --model m 2>&1 | tail -5") == ["/w task start --model m"])
    #expect(starts("cd /x && ./Scripts/flow.sh start") == ["/x flow start"])
    #expect(starts("cd ../x; Scripts/flow.sh start") == ["/x flow start"])
    #expect(starts("cd ~/x && ./Scripts/flow.sh start") == ["/h/x flow start"])
    #expect(starts("CDPATH= cd /x && ./Scripts/flow.sh start") == ["/x flow start"])
    #expect(
      starts("/y/.worktrees/a/Scripts/flow.sh start --ticket \"/v/a b.md\"")
        == ["/y/.worktrees/a flow start --ticket /v/a b.md"]
    )
    #expect(starts("./Scripts/flow.sh; ./Scripts/task.sh status; ./Scripts/flow.sh --model m").isEmpty)
    // dev's flow and task start as their scripts do
    #expect(starts("./Scripts/dev flow start --model m") == ["/w flow start --model m"])
    #expect(
      starts("/x/Scripts/dev task --release 2.0.0 start --model m") == ["/x task start --release 2.0.0 --model m"]
    )
    #expect(starts("./Scripts/dev flow status; ./Scripts/dev start; ./Scripts/dev").isEmpty)
    // A substitution is a subshell: a cd there moves its own starts, and none outside it, while it begins where the
    // command around it is when it runs
    #expect(
      starts("./Scripts/flow.sh start --ticket \"$(cd /x && pwd)/t.md\"") == [
        "/w flow start --ticket $(cd /x && pwd)/t.md"
      ]
    )
    #expect(starts("echo \"$(cd /x && ./Scripts/flow.sh start)\"") == ["/x flow start"])
    #expect(starts("echo `cd /x && ./Scripts/flow.sh start`") == ["/x flow start"])
    #expect(starts("echo \"$(cd /x && pwd)\" \"$(./Scripts/flow.sh start)\"") == ["/w flow start"])
    #expect(starts("cd /x && echo \"$(./Scripts/flow.sh start)\"") == ["/x flow start"])
    #expect(starts("echo \"$(cd /x && echo \"$(./Scripts/flow.sh start)\")\"") == ["/x flow start"])
    // So is a ( … ) subshell
    #expect(starts("(cd /tmp) && ./Scripts/flow.sh start") == ["/w flow start"])
    #expect(starts("(cd /x && ./Scripts/flow.sh start)") == ["/x flow start"])
    #expect(starts("(cd /x; (cd /y); ./Scripts/flow.sh start)") == ["/x flow start"])
  }

  /// The hook can't tell which worktree a start's script is in when a variable or a substitution holds its path, or a
  /// folder a cd before it moves to, so it would stamp none, and the start would refuse: the hook denies it instead
  @Test(arguments: [
    "W=/w/.worktrees/a && \"$W/Scripts/flow.sh\" start --model m --ticket t 2>&1 | tail -50",
    "${W}/Scripts/flow.sh start",
    "\"$(pwd)/Scripts/flow.sh\" start --model m",
    "`pwd`/Scripts/task.sh start",
    "\"$W/Scripts/task.sh\" --release 3.5.0 start",
    "echo \"$(\"$W/Scripts/flow.sh\" start)\"",
    "cd \"$W\" && ./Scripts/flow.sh start",
    "cd \"$W\" && cd Scripts && ./flow.sh start",
    // Through a wrapper that runs the script it's given
    "env \"$W/Scripts/flow.sh\" start --model m",
    "env -u X Y=1 \"$W/Scripts/flow.sh\" start",
    "bash \"$W/Scripts/flow.sh\" start --model m",
    "nohup \"$W/Scripts/task.sh\" start",
    // A cd inside the substitution that runs the start
    "echo \"$(cd \"$W\" && ./Scripts/flow.sh start --model m)\"",
    // Behind a wrapper the hook doesn't read past
    "arch -arm64 \"$W/Scripts/flow.sh\" start --model m",
  ])
  func `a start whose worktree a variable holds is denied with the fix`(command: String) throws {
    let reason = try #require(PreToolUseCommand.denial(of: command, cwd: "/w", home: "/h"))
    #expect(reason.hasPrefix("The hook can't tell which worktree this start runs in"))
    #expect(reason.contains("Run the start by its script's path written out"))
  }

  @Test(arguments: [
    "./Scripts/flow.sh start --model m --ticket \"$NOTE\"",
    "/w/.worktrees/a/Scripts/flow.sh start --context \"$(pwd)/a.md\"",
    "cd \"$W\" && /w/.worktrees/a/Scripts/flow.sh start",
    "cd \"$W\" && cd /w/.worktrees/a && ./Scripts/flow.sh start",
    "cd \"$W\" && ~/a/Scripts/task.sh start",
    "\"$W/Scripts/flow.sh\" status",
    "\"$W/Scripts/task.sh\" note \"start\"",
    // A start only mentioned, as an argument, runs nothing
    "echo '$W/Scripts/flow.sh' start",
    "echo \"$W/Scripts/flow.sh\" start",
    // A cd a substitution runs, in a subshell, moves no folder of the start around it
    "./Scripts/flow.sh start --model m --ticket \"$(cd \"$NOTES\" && pwd)/ticket.md\"",
  ])
  func `a start by its script's path passes, whatever its options hold`(command: String) {
    #expect(PreToolUseCommand.denial(of: command, cwd: "/w", home: "/h") == nil)
  }

  /// Codex's input gives its session's folder, not the folder its shell call runs in, so a start by a relative path may
  /// be stamped in another worktree: the hook denies it, naming the absolute path, as for a start a variable holds
  @Test func `a Codex start by a relative path is denied, naming the absolute path, and by an absolute one passes`()
    throws
  {
    for command in [
      "./Scripts/flow.sh start --model m", "Scripts/task.sh start", "cd .worktrees/a && ./Scripts/flow.sh start",
      "./Scripts/dev flow start",
      // Behind a wrapper the hook doesn't read past, which runs it all the same
      "arch -arm64 ./Scripts/dev flow start --model m", "stdbuf -oL Scripts/task.sh start",
    ] {
      let reason = try #require(PreToolUseCommand.denial(of: command, cwd: "/w", home: "/h", elsewhere: true))
      #expect(reason.contains("its absolute path in Codex, <worktree>/Scripts/dev flow start …"), "\(command)")
    }
    for command in [
      "/w/.worktrees/a/Scripts/flow.sh start --model m", "cd /w/.worktrees/a && ./Scripts/flow.sh start",
      "~/a/Scripts/task.sh start", "./Scripts/flow.sh status",
    ] {
      #expect(PreToolUseCommand.denial(of: command, cwd: "/w", home: "/h", elsewhere: true) == nil, "\(command)")
    }
    // Claude Code's input gives the call's folder
    #expect(PreToolUseCommand.denial(of: "./Scripts/flow.sh start --model m", cwd: "/w", home: "/h") == nil)
  }

  @Test func `the start takes the hook's stamp, which counts only for its own call from its own session`() {
    let (fixture, ctx) = AgentsTests.context(["CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "session-1"])
    let call = ["flow", "start", "--model", "m", "--context", "\(ctx.home)/note.md"]
    HookStamp.write(call, session: "session-1", root: fixture.root)
    #expect(HookStamp.take(call, ctx: ctx))
    #expect(FileManager.default.fileExists(atPath: "\(fixture.root)/\(HookStamp.file)") == false)
    #expect(HookStamp.take(call, ctx: ctx) == false)
    // A word the shell expands stands for what it made of it, and ~/ for HOME
    HookStamp.write(
      ["flow", "start", "--model", "$MODEL", "--context", "~/note.md"], session: "session-1", root: fixture.root,
    )
    #expect(HookStamp.take(call, ctx: ctx))
    HookStamp.write(
      ["flow", "start", "--model", "n", "--context", "~/note.md"], session: "session-1", root: fixture.root,
    )
    #expect(HookStamp.take(call, ctx: ctx) == false)
    // Another session's stamp, a stamp with no session, and a start whose shell gives none
    HookStamp.write(call, session: "session-2", root: fixture.root)
    #expect(HookStamp.take(call, ctx: ctx) == false)
    HookStamp.write(call, session: "", root: fixture.root)
    #expect(HookStamp.take(call, ctx: ctx) == false)
    HookStamp.write(call, session: "session-1", root: fixture.root)
    #expect(HookStamp.take(call, ctx: ctx.with(["CLAUDE_CODE_SESSION_ID": nil])) == false)
    // A folder that isn't a checkout of the flow's gets none
    HookStamp.write(call, session: "session-1", root: "\(fixture.root)/home")
    #expect(FileManager.default.fileExists(atPath: "\(fixture.root)/home/\(HookStamp.file)") == false)
  }

  @Test func `a built-in CLI's session`() {
    let (_, claude) = AgentsTests.context(["CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "session-1"])
    #expect(Agents.session(ctx: claude) == "session-1")
    let (_, codex) = AgentsTests.context([
      "CODEX_THREAD_ID": "thread-7", "CODEX_SESSION_ID": "root-7", "CLAUDE_CODE_SESSION_ID": "session-1",
    ])
    #expect(Agents.session(ctx: codex) == "root-7")
    #expect(Agents.session(ctx: claude.with(["CLAUDE_CODE_SESSION_ID": ""])) == nil)
    // A computer that runs the claude family through another CLI reads none of Claude Code's variables for it
    let (_, other) = AgentsTests.context(
      env: "DEV_FLOW_SHELL_CLAUDE=OTHER_CLI",
      ["OTHER_CLI": "1", "CLAUDECODE": "1", "CLAUDE_CODE_SESSION_ID": "session-1"],
    )
    #expect(Agents.session(ctx: other) == nil)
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
          "matcher": "Bash|Monitor|Write|Edit|MultiEdit|NotebookEdit",
          "hooks": [["type": "command", "command": .string(Setup.guardCommand), "timeout": 600]],
        ]
    )
    #expect(guarded.flatMap { Setup.guarded($0) } == nil)
    #expect(Setup.guarded([:])?["hooks"]["PreToolUse"].array?.count == 1)
    // Every checkout's guard is the main checkout's tool, the common git folder's parent's
    #expect(Setup.guardCommand.contains("--git-common-dir)/../Scripts/dev"))
  }

  @Test(arguments: [nil, "", "*", ".*", "Bash|Monitor|Write|Edit|MultiEdit|NotebookEdit"] as [String?])
  func `a synchronous command hook under a matcher that covers each guarded tool is the guard`(matcher: String?) {
    var entry: JSON = ["hooks": [["type": "command", "command": .string(Setup.guardCommand), "timeout": 600]]]
    if let matcher {
      entry["matcher"] = .string(matcher)
    }
    #expect(Setup.guarded(["hooks": ["PreToolUse": [entry]]]) == nil)
  }

  @Test(
    arguments: [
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
    #expect(guarded?["hooks"]["PreToolUse"][0]["matcher"] == "Bash|Monitor|Write|Edit|MultiEdit|NotebookEdit")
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
          ["matcher": "Bash|Monitor|Write|Edit|MultiEdit|NotebookEdit", "hooks": [guardHook]],
        ]
    )
    #expect(guarded.flatMap { Setup.guarded($0) } == nil)
    // A project whose matcher already covers every tool keeps its settings as they are
    for matcher in [".*", "*"] {
      #expect(
        Setup.guarded(["hooks": ["PreToolUse": [["matcher": .string(matcher), "hooks": [guardHook]]]]]) == nil
      )
    }
  }

  @Test(
    arguments: [
      #""$CLAUDE_PROJECT_DIR"/Scripts/dev pre-tool-use"#, "./Scripts/dev pre-tool-use",
      #""$(git rev-parse --show-toplevel)/Scripts/dev" pre-tool-use"#,
    ]
  )
  func `an earlier version's guard, as 4.0.1's of the worktree's own tool, gives way to the main checkout's`(
    command: String
  ) {
    let entry: JSON = [
      "matcher": "Bash|Monitor|Write|Edit|MultiEdit|NotebookEdit",
      "hooks": [["type": "command", "command": .string(command), "timeout": 600]],
    ]
    let guarded = Setup.guarded(["hooks": ["PreToolUse": [entry]]])
    #expect(guarded?["hooks"]["PreToolUse"].array?.count == 1)
    #expect(guarded?["hooks"]["PreToolUse"][0]["hooks"][0]["command"] == .string(Setup.guardCommand))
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
