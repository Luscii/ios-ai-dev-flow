@testable import DevFlow
import Testing

/// The repository gh's calls run on: origin's, named to gh in a clone with another remote beside it
struct GitHubTests {
  @Test func `a remote's URL names its repository, in each form git takes for GitHub`() {
    #expect(Context.githubRepository("git@github.com:example/summit-ios.git") == "github.com/example/summit-ios")
    #expect(Context.githubRepository("https://github.com/example/summit-ios") == "github.com/example/summit-ios")
    #expect(Context.githubRepository("https://github.com/example/summit-ios.git") == "github.com/example/summit-ios")
    #expect(
      Context.githubRepository("ssh://git@github.com/example/summit-ios.git") == "github.com/example/summit-ios"
    )
    #expect(
      Context.githubRepository("ssh://git@github.example.com:2222/team/app.git/") == "github.example.com/team/app"
    )
  }

  @Test func `an ssh URL's host is the one ssh connects to, and another URL's is its own`() {
    let hosts = ["work": "github.com"]
    let sshHost = { (name: String) in hosts[name] ?? name }
    #expect(
      Context.githubRepository("git@work:example/summit-ios.git", sshHost: sshHost) == "github.com/example/summit-ios"
    )
    #expect(
      Context.githubRepository("ssh://git@work/example/summit-ios", sshHost: sshHost) == "github.com/example/summit-ios"
    )
    #expect(Context.githubRepository("https://work/example/summit-ios", sshHost: sshHost) == "work/example/summit-ios")
  }

  @Test func `ssh's config gives an alias its host, and GitHub's own for its port 443 host`() {
    let fixture = Fixture()
    fixture.fakeTool(
      "ssh",
      #"case "$1 $2" in "-G work") echo "user git"; echo "hostname github.com" ;; "-G github.com") echo "hostname ssh.github.com" ;; "-G none") exit 255 ;; *) echo "hostname $2" ;; esac"#,
    )
    #expect(fixture.context.sshHost("work") == "github.com")
    #expect(fixture.context.sshHost("github.com") == "github.com")
    #expect(fixture.context.sshHost("github.example.com") == "github.example.com")
    #expect(fixture.context.sshHost("none") == "none")
  }

  @Test func `a path names no repository`() {
    #expect(Context.githubRepository("/Users/test/origin.git") == nil)
    #expect(Context.githubRepository("../origin.git") == nil)
    #expect(Context.githubRepository("file:///Users/test/origin.git") == nil)
  }

  @Test func `gh is told origin's repository only in a clone with another remote`() {
    let fixture = Fixture()
    fixture.fakeTool("gh", #"echo "${GH_REPO:-none}""#)
    fixture.fakeTool("ssh", #"[ "$2" = work ] && echo "hostname github.com" || echo "hostname $2""#)
    fixture.repository()
    fixture.git(["remote", "add", "origin", "git@work:example/summit-ios.git"])
    #expect(fixture.context.capture(["gh", "pr", "view", "151"]).text == "none")

    fixture.git(["remote", "add", "upstream", "git@github.com:example/upstream-ios.git"])
    #expect(fixture.context.capture(["gh", "pr", "view", "151"]).text == "github.com/example/summit-ios")
    #expect(fixture.context.capture(["echo", "gh"]).text == "gh")

    fixture.git(["remote", "set-url", "origin", "\(fixture.root)/origin.git"])
    #expect(fixture.context.capture(["gh", "pr", "view", "151"]).text == "none")
  }
}
