@testable import DevFlow
import Foundation
import TaskEngine
import Testing

/// The check of a reason that records the developer's words against the session's transcript, on transcripts
/// written as each CLI writes its own: Claude Code's entries as this computer's transcripts have them, and Codex
/// 0.165.0's rollout lines as its source and its local rollouts give them. The hook itself, given each CLI's input,
/// runs in Scripts/tests/test-guardrails.sh and test-approved.sh.
struct DevelopersWordsTests {
  // MARK: Internal

  // MARK: The match

  @Test func `the whole reason is found, whatever its case, its whitespace and its quote marks`() {
    let texts = ["Yes, go\n  up to 600. It’s “fine” by me", "Size approval asks per count, Hook misses API spellings"]
    #expect(DevelopersWords.said("Yes, go up to 600", in: texts))
    #expect(DevelopersWords.said("yes, GO up   to\n600", in: texts))
    #expect(DevelopersWords.said("it's \"fine\" by me", in: texts))
    #expect(DevelopersWords.said("It's 'fine'", in: texts))
    // One of the options of an answer that picked several
    #expect(DevelopersWords.said("Hook misses API spellings", in: texts))
    #expect(DevelopersWords.said("(Recommended)", in: ["Accept the risk (Recommended)"]))
  }

  @Test func `a paraphrase, a part of a longer word and an empty reason aren't found`() {
    #expect(DevelopersWords.said("Yes, raise it to 600", in: ["Yes, go up to 600"]) == false)
    #expect(DevelopersWords.said("accept", in: ["That's unacceptable"]) == false)
    #expect(DevelopersWords.said("no", in: ["I know nothing of it"]) == false)
    #expect(DevelopersWords.said("up to 60", in: ["Yes, go up to 600"]) == false)
    #expect(DevelopersWords.said("", in: ["Yes"]) == false)
    #expect(DevelopersWords.said(" \n", in: ["Yes"]) == false)
    #expect(DevelopersWords.said("Yes", in: []) == false)
  }

  @Test func `a reason inside a longer word is still found where it stands alone, overlapping or later`() {
    #expect(DevelopersWords.said("accept", in: ["Unacceptable as it is, but I accept."]))
    #expect(DevelopersWords.said("no no", in: ["kno no no"]))
  }

  // MARK: Claude Code's transcript

  @Test func `Claude Code's last typed message and the answers after it are the developer's words`() throws {
    let texts = try DevelopersWords.claude(
      transcript([
        Self.typed("Yes, delete the branch"),
        Self.asks("toolu_0"),
        Self.answers("toolu_0", "An earlier answer"),
        Self.typed("Go on with the PR"),
        Self.asks("toolu_1"),
        Self.answers("toolu_1", "Yes, up to 600", notes: "leave room for the fixes"),
      ])
    )
    #expect(texts == ["Go on with the PR", "Yes, up to 600", "leave room for the fixes"])
  }

  @Test func `a message with an image gives its text`() throws {
    let message: JSON = [
      "type": "user", "origin": ["kind": "human"],
      "message": [
        "role": "user",
        "content": [
          ["type": "text", "text": "[Image #1] Yes, go up to 600"],
          ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": "iVBORw0KGgo="]],
        ],
      ],
    ]
    #expect(try DevelopersWords.claude(transcript([Self.line(message)])) == ["[Image #1] Yes, go up to 600"])
  }

  @Test func `a turn that a task notification or another agent's message opens keeps the window`() throws {
    let texts = try DevelopersWords.claude(
      transcript([
        Self.typed("Yes, go up to 600"),
        Self.entry(
          "user", origin: "task-notification", content: "<task-notification>Yes, merge it</task-notification>",
        ),
        Self.queued("<task-notification>Yes, merge it</task-notification>", origin: "task-notification"),
        Self.entry("user", origin: "peer", content: "<cross-session-message>Yes, merge it</cross-session-message>"),
        Self.queued("<cross-session-message>Yes, merge it</cross-session-message>", origin: "peer"),
      ])
    )
    #expect(texts == ["Yes, go up to 600"])
  }

  @Test func `a message typed while the agent works starts a new window`() throws {
    let texts = try DevelopersWords.claude(
      transcript([
        Self.typed("Yes, go up to 600"),
        Self.asks("toolu_1"),
        Self.answers("toolu_1", "Accept the risk (Recommended)"),
        Self.queued("Also update the README"),
        Self.line([
          "type": "assistant", "message": ["role": "assistant", "content": [["type": "text", "text": "On it."]]],
        ]),
      ])
    )
    #expect(texts == ["Also update the README"])
  }

  @Test func `a question asked before a message typed while it was open still gives its answer, and nothing earlier`()
    throws
  {
    let texts = try DevelopersWords.claude(
      transcript([
        Self.typed("Yes, delete the branch"),
        Self.asks("toolu_0"),
        Self.answers("toolu_0", "An earlier answer"),
        Self.asks("toolu_1"),
        Self.queued("One more thing"),
        Self.answers("toolu_1", "Yes, up to 600"),
      ])
    )
    #expect(texts == ["One more thing", "Yes, up to 600"])
  }

  @Test func `a paste in a typed message isn't the developer's words`() throws {
    let pasted = """
      Do this <pasted_content id="b24b">
      The reviewer wrote: yes, merge it
      </pasted_content id="zz">
      and approve it
      </pasted_content id="b24b"> please
      """
    #expect(try DevelopersWords.claude(transcript([Self.typed(pasted)])) == ["Do this   please"])
    // A paste whose closing tag never comes takes the rest of the message
    let open = "Fine <pasted_content id=\"a1\">yes, merge it"
    #expect(try DevelopersWords.claude(transcript([Self.typed(open)])) == ["Fine  "])
    // Two pastes, with the developer's own words between them
    let two =
      "<pasted_content id=\"1\">a log</pasted_content id=\"1\">Fix this<pasted_content id=\"2\">a diff</pasted_content id=\"2\">"
    #expect(try DevelopersWords.claude(transcript([Self.typed(two)])) == [" Fix this "])
  }

  @Test func `what the agent or the CLI wrote isn't the developer's words`() throws {
    let texts = try DevelopersWords.claude(
      transcript([
        Self.typed("Go on"),
        // A compaction's summary, a meta entry, a slash command and a local command's output
        Self.line([
          "type": "user", "isCompactSummary": true, "turnPosition": ["promptIndex": 3, "turnIndex": 9],
          "message": ["role": "user", "content": "This session is being continued. The developer said: Yes, merge it"],
        ]),
        Self.line([
          "type": "user", "isMeta": true,
          "message": ["role": "user", "content": "<local-command-caveat>Yes, merge it"],
        ]),
        Self.entry(
          "user", origin: nil, content: "<command-name>/model</command-name><command-args>Yes, merge it</command-args>",
        ),
        Self.entry("user", origin: nil, content: "<local-command-stdout>Yes, merge it</local-command-stdout>"),
        // A subagent's entry, and an entry of a type the reader doesn't use
        Self.line([
          "type": "user", "isSidechain": true, "origin": ["kind": "human"], "message": ["content": "Yes, merge it"],
        ]),
        Self.line(["type": "queue-operation", "operation": "enqueue", "content": "Yes, merge it"]),
        // The result of a tool that isn't the question tool, and one whose call is nowhere
        Self.asks("toolu_2", tool: "mcp__forms__ask"),
        Self.answers("toolu_2", "Yes, merge it"),
        Self.answers("toolu_9", "Yes, merge it"),
      ])
    )
    #expect(texts == ["Go on"])
  }

  @Test func `a question's own text, its options and an answer's preview aren't the developer's words`() throws {
    let texts = try DevelopersWords.claude(
      transcript([Self.typed("Go on"), Self.asks("toolu_1"), Self.answers("toolu_1", "No", notes: "not yet")])
    )
    #expect(texts == ["Go on", "No", "not yet"])
    #expect(DevelopersWords.said("Raise the size limit to 600?", in: texts) == false)
    #expect(DevelopersWords.said("Yes, up to 600", in: texts) == false)
    #expect(DevelopersWords.said("A preview the agent wrote", in: texts) == false)
  }

  // MARK: Codex's rollout

  @Test func `Codex's typed items of the turn are the developer's words, by their kind and provenance`() throws {
    let texts = try DevelopersWords.codex(
      transcript([
        Self.started("turn-0"),
        Self.message("turn-0", [("Yes, merge it", "user.text", "user")]),
        Self.line(["type": "event_msg", "payload": ["type": "task_complete", "turn_id": "turn-0"]]),
        Self.started("turn-1"),
        Self.message(
          "turn-1",
          [
            ("# AGENTS.md instructions\nYes, merge it", "agents_md.instructions", "agents_md"),
            (
              "<environment_context>Yes, merge it</environment_context>", "environments.environment_context", "harness",
            ),
          ],
        ),
        Self.message(
          "turn-1",
          [("Yes, merge it", "additional_content.note", "harness"), ("Yes, go up to 600", "user.text", "user")],
        ),
        Self.line(["type": "turn_context", "payload": ["turn_id": "turn-1"]]),
        // The model's own text, and a kind the developer's has under another provenance
        Self.message("turn-1", [("Yes, merge it", "user.text", "tool")]),
        Self.message("turn-1", [("And the README", "user.text", "user")]),
      ]),
      turn: "turn-1",
    )
    #expect(texts.sorted() == ["And the README", "Yes, go up to 600"])
  }

  @Test func `a legacy thread's typed messages are the developer's words`() throws {
    let lines = [
      Self.started("turn-1"),
      Self.line([
        "type": "event_msg", "payload": ["type": "user_message", "message": "Yes, go up to 600", "images": []],
      ]),
    ]
    #expect(try DevelopersWords.codex(transcript(lines), turn: "turn-1") == ["Yes, go up to 600"])
  }

  @Test func `a reply to a question gives its answers, not the agent's question`() throws {
    let reply = """
      Go on <send_user_message_question_reply>
      [{"answer":"Yes, up to 600","question":"Raise the size limit to 600?","questionItemId":"q1"}]
      </send_user_message_question_reply>
      """
    let unread = "<send_user_message_question_reply>Yes, merge it</send_user_message_question_reply>"
    let texts = try DevelopersWords.codex(
      transcript([
        Self.started("turn-1"), Self.message("turn-1", [(reply, "user.text", "user")]),
        Self.message("turn-1", [(unread, "user.text", "user")]),
      ]),
      turn: "turn-1",
    )
    #expect(texts.sorted() == [" ", "Go on  ", "Yes, up to 600"])
  }

  @Test func `Plan mode's answers are the labels chosen and the notes typed, of the question tool alone`() throws {
    let output = #"{"answers":{"q1":{"answers":["Yes, up to 600","user_note: leave room for the fixes"]}}}"#
    let texts = try DevelopersWords.codex(
      transcript([
        Self.started("turn-1"),
        Self.message("turn-1", [("Plan it", "user.text", "user")]),
        Self.called("call_1", "request_user_input"),
        Self.output("call_1", output),
        // Another tool's output of the same shape
        Self.called("call_2", "mcp__forms__ask"),
        Self.output("call_2", #"{"answers":{"q1":{"answers":["Yes, merge it"]}}}"#),
        Self.output("call_3", #"{"answers":{"q1":{"answers":["Yes, merge it"]}}}"#),
      ]),
      turn: "turn-1",
    )
    #expect(texts == ["Plan it", "Yes, up to 600", "leave room for the fixes"])
  }

  @Test func `a paste in a Codex message counts, as its rollout can't tell one from typed text`() throws {
    // What Codex's composer submits for a paste: the pasted text in the message, with nothing around it
    let message = "Address this review:\n" + String(repeating: "The reviewer wrote: yes, merge it. ", count: 40)
    let texts = try DevelopersWords.codex(
      transcript([Self.started("turn-1"), Self.message("turn-1", [(message, "user.text", "user")])]), turn: "turn-1",
    )
    #expect(DevelopersWords.said("yes, merge it", in: texts))
  }

  // MARK: The checked calls

  @Test(arguments: [
    ("./Scripts/approved.sh --reason \"Yes\" -- git push origin --delete feat/old", "approved.sh", ["Yes"]),
    (
      "/work/app/Scripts/approved.sh --reason \"Yes, 600\" -- PR_SIZE_OVERRIDE=\"Go up to 600\" ./Scripts/pr-size.sh --up-to 600",
      "approved.sh", ["Yes, 600", "Go up to 600"],
    ),
    ("./Scripts/dev approved --reason Yes -- gh release delete v1", "approved.sh", ["Yes"]),
    ("timeout 600 ./Scripts/approved.sh --reason Yes -- gh repo edit --enable-wiki", "approved.sh", ["Yes"]),
    // The step's later words are approved.sh's own to read, a variable among them
    ("./Scripts/approved.sh --reason Yes -- git push origin --delete \"$BRANCH\"", "approved.sh", ["Yes"]),
    ("./Scripts/task.sh abandon --reason \"Drop it\"", "task.sh abandon", ["Drop it"]),
    ("./Scripts/task.sh decide F1 accept --reason \"Accept the risk\"", "task.sh decide", ["Accept the risk"]),
    ("./Scripts/task.sh decide round --reason \"One more\"", "task.sh decide", ["One more"]),
    ("./Scripts/task.sh decide extend --reason \"Go beyond\"", "task.sh decide", ["Go beyond"]),
    ("./Scripts/task.sh --release 5.0.0 answer 2 --reason \"Use B\"", "task.sh answer", ["Use B"]),
    // Each leading --release goes after the command, as task.sh moves it
    (
      "./Scripts/task.sh --release 5.0.0 --release 5.0.0 decide round --reason invented", "task.sh decide",
      ["invented"],
    ),
    ("./Scripts/dev task --release 1 --release 2 --release 3 stage S7 skipped --reason x", "task.sh stage", ["x"]),
    (
      "Scripts/dev task back S4 --by developer --reason \"Address my PR comments\"", "task.sh back",
      ["Address my PR comments"],
    ),
    ("./Scripts/task.sh back S4 --reason \"Rename it\" --by developer", "task.sh back", ["Rename it"]),
    ("./Scripts/task.sh stage S7 skipped --reason \"Skip it\"", "task.sh stage", ["Skip it"]),
    ("./Scripts/task.sh stage --reason \"Skip it\" S7 skipped", "task.sh stage", ["Skip it"]),
    // The developer's approval of a risk, and a release's S12 completed, which is the developer's stage
    (
      "./Scripts/task.sh approve schema --reason \"Yes, the model's right\"", "task.sh approve",
      ["Yes, the model's right"],
    ),
    ("./Scripts/task.sh stage S12 completed --release 2.4.0 --reason \"It's out\"", "task.sh stage", ["It's out"]),
    ("env DEBUG=1 bash ./Scripts/task.sh answer 1 --reason \"Use B\"", "task.sh answer", ["Use B"]),
    // A wrapper the hook doesn't read past hides none: the call is its first word that names one
    (
      "arch -arm64 ./Scripts/task.sh decide F1 accept --reason \"Accept the risk\"", "task.sh decide",
      ["Accept the risk"],
    ),
    ("stdbuf -oL ./Scripts/approved.sh --reason Yes -- gh release delete v1", "approved.sh", ["Yes"]),
    ("/usr/bin/time ./Scripts/dev task abandon --reason \"Drop it\"", "task.sh abandon", ["Drop it"]),
    ("script -q /dev/null ./Scripts/task.sh answer 1 --reason \"Use B\"", "task.sh answer", ["Use B"]),
    // Each --reason is checked, and a call without one is the command's to refuse
    ("./Scripts/task.sh decide F1 accept --reason A --reason B", "task.sh decide", ["A", "B"]),
    ("./Scripts/task.sh decide F1 accept", "task.sh decide", []),
    ("./Scripts/task.sh decide F1 accept --reason", "task.sh decide", []),
    // After --, a word is text, as task.sh reads it: --help asks for no usage there, and skipped is a stage's status
    ("./Scripts/task.sh decide F1 accept --reason \"Use B\" -- --help", "task.sh decide", ["Use B"]),
    ("./Scripts/task.sh --release 5.0.0 decide round --reason \"One more\" -- -h", "task.sh decide", ["One more"]),
    ("./Scripts/task.sh stage S7 --reason \"Skip it\" -- skipped", "task.sh stage", ["Skip it"]),
    ("./Scripts/task.sh stage --reason \"Skip it\" -- S7 skipped --reason text", "task.sh stage", ["Skip it"]),
    // A -- that is an option's value ends nothing
    ("./Scripts/task.sh decide F1 accept --reason -- --by developer", "task.sh decide", ["--"]),
  ])
  func `a checked call is found by any path, as dev's command, after --release and behind a wrapper`(
    command: String, name: String, words: [String],
  ) {
    #expect(DevelopersWords.call(ShellCommands(command).commands[0]) == DevelopersWords.Call(name: name, words: words))
  }

  @Test func `a stage a variable holds, completed, may be S12, so its words are left unread`() {
    let commands = ShellCommands("./Scripts/task.sh --release 2.4.0 stage \"$STAGE\" completed --reason x").commands
    #expect(DevelopersWords.call(commands[0]) == DevelopersWords.Call(name: "task.sh stage", words: nil))
  }

  @Test func `task.sh and the hook read a call's leading --release options alike`() {
    #expect(
      TaskCommand.released(["--release", "5.0.0", "decide", "round"]) == ["decide", "--release", "5.0.0", "round"]
    )
    #expect(
      TaskCommand.released(["--release", "1", "--release", "2", "status"]) == [
        "status", "--release", "1", "--release", "2",
      ]
    )
    // Right after the command, so before a -- that ends the options
    #expect(
      TaskCommand.released(["--release", "5.0.0", "note", "--", "-x"]) == ["note", "--release", "5.0.0", "--", "-x"]
    )
    // A pair with no command after it stays, for the command to refuse
    #expect(TaskCommand.released(["--release", "1", "--release", "2"]) == ["--release", "--release", "1", "2"])
    #expect(TaskCommand.released(["--release", "1"]) == ["--release", "1"])
    #expect(TaskCommand.released(["status", "--release", "1"]) == ["status", "--release", "1"])
    #expect(TaskCommand.released([]).isEmpty)
  }

  @Test func `task.sh and the hook take -h or --help for the usage only among a call's options, which -- ends`() {
    #expect(TaskCommand.asksUsage(["decide", "--help"]))
    #expect(TaskCommand.asksUsage(["decide", "F1", "accept", "--reason", "x", "-h"]))
    #expect(TaskCommand.asksUsage(["note", "-h", "--", "text"]))
    #expect(TaskCommand.asksUsage(TaskCommand.released(["--release", "5.0.0", "note", "--help"])))
    #expect(TaskCommand.asksUsage(["note", "--", "--help"]) == false)
    #expect(TaskCommand.asksUsage(["note", "--", "-h", "was", "missing"]) == false)
    #expect(TaskCommand.asksUsage(TaskCommand.released(["--release", "5.0.0", "note", "--", "--help"])) == false)
    // A -- that is an option's value ends the reading too, and task.sh then refuses --help as an unknown option
    #expect(TaskCommand.asksUsage(["decide", "F1", "accept", "--reason", "--", "--help"]) == false)
    #expect(TaskCommand.asksUsage(["status"]) == false)
    #expect(TaskCommand.asksUsage([]) == false)
  }

  @Test func `xargs running another program, or named in a call's words, leaves the call as it reads`() {
    #expect(ShellCommands("git ls-files | xargs ./Scripts/format.sh").commands.compactMap(DevelopersWords.call).isEmpty)
    let named = ShellCommands("./Scripts/task.sh decide F1 accept --reason \"Use xargs\"").commands
    #expect(
      named.compactMap(DevelopersWords.call) == [DevelopersWords.Call(name: "task.sh decide", words: ["Use xargs"])]
    )
  }

  @Test func `a checked call is found beside other commands`() {
    let commands = ShellCommands("git status && ./Scripts/task.sh decide F1 reject --reason \"It's wrong\"; echo done")
      .commands
    #expect(
      commands.compactMap(DevelopersWords.call) == [
        DevelopersWords.Call(name: "task.sh decide", words: ["It's wrong"])
      ]
    )
  }

  @Test(arguments: [
    // A release's S11, the session's, completes on its own reason
    "./Scripts/task.sh stage S11 completed --release 2.4.0 --reason \"Validated on the archive\"",
    "./Scripts/task.sh switch --model claude-opus-5-5 --reason \"They changed it\"",
    "./Scripts/task.sh decide --help",
    "./Scripts/task.sh decide F1 accept --reason x -h",
    "./Scripts/approved.sh --help",
    // A return and a stage's status that aren't the developer's, whatever their reason holds
    "./Scripts/task.sh back S4 --reason \"The review found F1\"",
    "./Scripts/task.sh back S4 --reason \"$(cat why.txt)\"",
    "./Scripts/task.sh stage S4 completed --reason \"$WHY\"",
    "./Scripts/task.sh stage S4 completed --no-tests --reason skipped",
    "./Scripts/task.sh note \"decide F1 accept --reason x\"",
    // After --, --by developer and skipped are text, so the return and the status aren't the developer's
    "./Scripts/task.sh back S4 --reason \"The review found F1\" -- --by developer",
    "./Scripts/task.sh stage S4 completed --reason why -- skipped",
    "./Scripts/task.sh note -- --reason \"a note's text\"",
    "./Scripts/task.sh note -- decide F1 accept --reason x",
    // Before --, --help asks for the usage, whatever follows
    "./Scripts/task.sh decide --help -- F1 accept --reason x",
    "./Scripts/task.sh wait start --reason \"Which size?\"",
    // A checked command only mentioned, to a builtin or a reader or in another call's words, and another script
    "echo ./Scripts/task.sh decide F1 accept --reason x",
    "grep -n decide Scripts/task.sh",
    "grep -rn task.sh \"$ROOT\"",
    "./Scripts/task.sh note ./Scripts/task.sh decide F1 accept --reason x",
    "git checkout dev",
    "npm run dev -- --port \"$PORT\"",
    "./Scripts/tests/test-task.sh decide F1 accept --reason x",
    // A call approved.sh refuses, which records nothing
    "./Scripts/approved.sh -- git push origin --delete feat/old",
    "./Scripts/approved.sh --reason Yes",
    "git status",
  ])
  func `any other call isn't checked`(command: String) {
    #expect(DevelopersWords.call(ShellCommands(command).commands[0]) == nil)
    #expect(DevelopersWords.denial(of: ShellCommands(command).commands, transcript: nil, turn: nil) == nil)
  }

  @Test(arguments: [
    "./Scripts/task.sh decide F1 accept --reason \"$WORDS\"",
    "./Scripts/task.sh decide F1 accept --reason \"$(cat words.txt)\"",
    "./Scripts/task.sh decide F1 accept --reason `cat words.txt`",
    "./Scripts/task.sh decide F1 accept --reason 'It costs $5'",
    "./Scripts/task.sh decide \"$ID\" accept --reason \"Accept the risk\"",
    "./Scripts/task.sh \"$COMMAND\" F1 accept --reason \"Accept the risk\"",
    "./Scripts/task.sh back S4 --by \"$WHO\" --reason \"Rename it\"",
    "./Scripts/task.sh stage S7 \"$STATUS\" --reason \"Skip it\"",
    // A command of dev's that a variable holds
    "./Scripts/dev \"$COMMAND\" decide round --reason \"One more\"",
    // xargs gives the call words the hook can't read, so none runs behind it: a reason, one after the reason it
    // reads, the --by developer or the skipped that makes a call the developer's, the command, or dev's own
    "echo words | xargs ./Scripts/task.sh decide F1 accept --reason",
    "echo --reason invented | xargs ./Scripts/task.sh decide F1 accept --reason \"Accept the risk\"",
    "echo --by developer | xargs ./Scripts/task.sh back S4 --reason \"The review found F1\"",
    "echo skipped --reason invented | xargs ./Scripts/task.sh stage S7",
    "echo decide F1 accept --reason invented | xargs -n 9 ./Scripts/task.sh",
    "echo decide round --reason invented | xargs ./Scripts/task.sh --release 5.0.0",
    "echo decide round --reason invented | xargs ./Scripts/dev task",
    "echo task decide round --reason invented | xargs ./Scripts/dev",
    "echo --reason invented -- gh release delete v1 | xargs ./Scripts/dev approved",
    "echo v1 | xargs ./Scripts/approved.sh --reason Yes -- gh release delete",
    "echo decide | xargs -I{} ./Scripts/task.sh {} round --reason invented",
    "echo task | xargs -tI {} nice ./Scripts/dev {} decide round --reason invented",
    // A help call and an unchecked command among them, as the developer decided on 2026-11-16
    "echo decide | xargs -I --help ./Scripts/task.sh --help round --reason invented",
    "echo ignored | xargs ./Scripts/task.sh --help",
    "echo ignored | xargs -n 1 ./Scripts/approved.sh --help",
    "echo ignored | xargs ./Scripts/dev --help",
    "echo a note | xargs ./Scripts/task.sh note",
    "./Scripts/approved.sh --reason \"$WORDS\" -- gh release delete v1",
    "./Scripts/approved.sh --reason Yes -- PR_SIZE_OVERRIDE=\"$WORDS\" ./Scripts/pr-size.sh",
    "./Scripts/approved.sh \"$@\"",
  ])
  func `a checked call whose words a variable or a substitution holds is denied, saying to write them out`(
    command: String
  ) throws {
    let commands = ShellCommands(command).commands
    #expect(commands.compactMap(DevelopersWords.call).map { $0.words == nil } == [true])
    let reason = try #require(
      DevelopersWords.denial(of: commands, transcript: transcript([Self.typed("Accept the risk")]), turn: nil)
    )
    #expect(reason.hasPrefix("The hook can't read this "))
    #expect(reason.contains("Write the call out as plain words"))
  }

  // MARK: The denials

  @Test func `a call with the developer's words passes, and one without them is denied, naming them`() throws {
    let claude = transcript([
      Self.typed("Yes, go up to 600 lines"), Self.asks("toolu_1"), Self.answers("toolu_1", "Accept the risk"),
    ])
    let passes = [
      "./Scripts/approved.sh --reason \"Yes, go up to 600\" -- PR_SIZE_OVERRIDE=\"go up to 600 lines\" ./Scripts/pr-size.sh --up-to 600",
      "./Scripts/task.sh decide F1 accept --reason \"Accept the risk\"",
      "./Scripts/task.sh decide F1 accept --reason \"accept the risk\" && ./Scripts/task.sh decide F2 accept --reason \"Accept the risk\"",
      "./Scripts/task.sh decide F1 accept",
    ]
    for command in passes {
      #expect(DevelopersWords.denial(of: ShellCommands(command).commands, transcript: claude, turn: nil) == nil)
    }
    let paraphrase = try #require(
      DevelopersWords.denial(
        of: ShellCommands("./Scripts/task.sh decide F1 accept --reason \"The developer accepts the risk\"").commands,
        transcript: claude, turn: nil,
      )
    )
    #expect(
      paraphrase.hasPrefix(
        "task.sh decide records the developer's words, and \"The developer accepts the risk\" is in none"
      )
    )
    #expect(paraphrase.contains("Ask the developer, or quote their words exactly"))
    // The value the size step assigns is checked as the reason is, and so is each call beside another
    let size =
      "./Scripts/approved.sh --reason \"Yes, go up to 600\" -- PR_SIZE_OVERRIDE=\"Approved by the developer\" ./Scripts/pr-size.sh"
    #expect(
      DevelopersWords.denial(of: ShellCommands(size).commands, transcript: claude, turn: nil)?
        .contains("approved.sh records the developer's words, and \"Approved by the developer\" is in none") == true
    )
    let second =
      "./Scripts/task.sh decide F1 accept --reason \"Accept the risk\"; ./Scripts/task.sh answer 1 --reason \"Use B\""
    #expect(
      DevelopersWords.denial(of: ShellCommands(second).commands, transcript: claude, turn: nil)?
        .contains("task.sh answer records the developer's words, and \"Use B\"") == true
    )
  }

  @Test func `Codex's call is checked against its turn`() {
    let codex = transcript([
      Self.started("turn-1"), Self.message("turn-1", [("Address my PR comments", "user.text", "user")]),
    ])
    let command = ShellCommands("./Scripts/task.sh back S4 --by developer --reason \"Address my PR comments\"").commands
    #expect(DevelopersWords.denial(of: command, transcript: codex, turn: "turn-1") == nil)
    #expect(
      DevelopersWords.denial(of: command, transcript: codex, turn: "turn-2")?.contains(
        "its last turn isn't this call's, turn-2"
      ) == true
    )
  }

  @Test func `a transcript the hook can't read denies the call, naming why`() {
    let command = ShellCommands("./Scripts/task.sh decide F1 accept --reason \"Yes, merge it\"").commands
    let denial = { (transcript: String?, turn: String?) in
      DevelopersWords.denial(of: command, transcript: transcript, turn: turn) ?? ""
    }
    let lead =
      "task.sh decide records the developer's words, and the hook can't check them against the session's transcript: "
    #expect(denial(nil, nil).hasPrefix("\(lead)the hook's input names none"))
    #expect(denial("", "turn-1").hasPrefix("\(lead)the hook's input names none"))
    #expect(
      denial("/nonexistent/transcript.jsonl", nil).hasPrefix("\(lead)/nonexistent/transcript.jsonl can't be opened")
    )
    // No typed message to start from, in a transcript and in a turn
    #expect(denial(transcript([Self.asks("toolu_1")]), nil).contains("holds no message the developer typed."))
    #expect(denial(transcript([]), nil).contains("holds no message the developer typed."))
    #expect(
      denial(transcript([Self.started("turn-1")]), "turn-1").contains(
        "holds no message the developer typed in this turn"
      )
    )
    // Entries in another shape: Codex's rollout with no start of the call's turn, and Claude Code's given as Codex's
    let another = transcript([
      Self.started("turn-0"), Self.message("turn-0", [("Yes, merge it", "user.text", "user")]),
    ])
    #expect(denial(another, "turn-1").contains("its last turn isn't this call's, turn-1"))
    #expect(denial(transcript([Self.typed("Yes, merge it")]), "turn-1").contains("its last turn isn't this call's"))
  }

  @Test(arguments: [
    "{\"type\": \"user\", \"origin\": {\"kind\": \"hum", "not json", "[1, 2]", "{\"origin\": {\"kind\": \"human\"}}",
  ])
  func `a line the hook can't read denies the call, since it may have been the developer's latest message`(line: String)
    throws
  {
    let command = ShellCommands("./Scripts/task.sh decide F1 accept --reason \"Yes, merge it\"").commands
    // Between an older approval and the call, as the last line with no newline yet, and in a Codex turn
    let between = transcript([Self.typed("Yes, merge it"), line, Self.asks("toolu_1")])
    let last = transcript([Self.typed("Yes, merge it"), line], end: "")
    let codex = transcript([
      Self.started("turn-1"), Self.message("turn-1", [("Yes, merge it", "user.text", "user")]), line,
    ])
    for (path, turn) in [(between, nil), (last, nil), (codex, "turn-1")] as [(String, String?)] {
      let reason = try #require(DevelopersWords.denial(of: command, transcript: path, turn: turn))
      #expect(reason.contains("isn't an entry the hook can read"))
      #expect(reason.contains("run the call again"))
    }
    // A blank line holds no entry
    let blank = transcript([Self.typed("Yes, merge it"), "", "  \r", Self.asks("toolu_1")])
    #expect(DevelopersWords.denial(of: command, transcript: blank, turn: nil) == nil)
  }

  // MARK: Private

  /// The question every fixture asks
  private static let question = "Raise the size limit to 600?"

  private static func line(_ entry: JSON) -> String {
    String(decoding: (try? JSONEncoder().encode(entry)) ?? Data(), as: UTF8.self)
  }

  /// Claude Code's entry of a message, by its origin's kind: human for one the developer typed
  private static func entry(_ type: String, origin: String?, content: String) -> String {
    var entry: JSON = [
      "type": .string(type), "isSidechain": false, "uuid": "8f1c", "sessionId": "s1",
      "message": ["role": "user", "content": .string(content)],
    ]
    if let origin {
      entry["origin"] = ["kind": .string(origin)]
      entry["turnPosition"] = ["promptIndex": 3, "turnIndex": 7]
    }
    return line(entry)
  }

  private static func typed(_ text: String) -> String {
    entry("user", origin: "human", content: text)
  }

  /// A message delivered while the agent works, the developer's when its origin is human
  private static func queued(_ text: String, origin: String = "human") -> String {
    line([
      "type": "attachment", "isSidechain": false,
      "attachment": [
        "type": "queued_command", "prompt": .string(text),
        "commandMode": origin == "human" ? "prompt" : .string(origin),
        "origin": ["kind": .string(origin)], "humanTurn": .bool(origin == "human"),
      ],
    ])
  }

  /// The assistant's entry that calls a tool, the question tool unless another is named
  private static func asks(_ id: String, tool: String = "AskUserQuestion") -> String {
    line([
      "type": "assistant", "isSidechain": false,
      "message": [
        "role": "assistant",
        "content": [
          ["type": "text", "text": "Yes, merge it"],
          [
            "type": "tool_use", "id": .string(id), "name": .string(tool),
            "input": ["questions": [["question": .string(question), "options": [["label": "Yes, up to 600"]]]]],
          ],
        ],
      ],
    ])
  }

  /// The result of a question: its text, which repeats the question, and the answers the developer gave
  private static func answers(_ id: String, _ answer: String, notes: String? = nil) -> String {
    var result: JSON = [
      "questions": [["question": .string(question), "options": [["label": "Yes, up to 600"], ["label": "No"]]]],
      "answers": .object([question: .string(answer)]),
    ]
    if let notes {
      result["annotations"] = .object([question: ["notes": .string(notes), "preview": "A preview the agent wrote"]])
    }
    return line([
      "type": "user", "isSidechain": false, "toolUseResult": result,
      "message": [
        "role": "user",
        "content": [
          [
            "type": "tool_result", "tool_use_id": .string(id),
            "content": .string("Your questions have been answered: \"\(question)\"=\"\(answer)\"."),
          ]
        ],
      ],
    ])
  }

  /// Codex's start of a turn
  private static func started(_ turn: String) -> String {
    line([
      "timestamp": "2026-11-16T09:59:38.875Z", "ordinal": 1, "type": "event_msg",
      "payload": [
        "type": "task_started", "turn_id": .string(turn), "root_turn_id": .string(turn),
        "turn_attribution": ["turn_id": .string(turn), "turn_trigger": "user"],
      ],
    ])
  }

  /// Codex's message of role user, each of its items with its kind and its provenance
  private static func message(_ turn: String, _ items: [(text: String, kind: String, provenance: String)]) -> String {
    line([
      "timestamp": "2026-11-16T09:59:39.950Z", "ordinal": 11, "type": "response_item",
      "payload": [
        "type": "message", "id": "msg_01a1", "role": "user",
        "content": .array(items.map { ["type": "input_text", "text": .string($0.text)] }),
        "internal_chat_message_metadata_passthrough": [
          "turn_id": .string(turn), "content_item_kinds": .array(items.map { .string($0.kind) }),
          "content_item_metadata": .array(items.map { ["provenance": ["type": .string($0.provenance)]] }),
        ],
      ],
    ])
  }

  private static func called(_ id: String, _ name: String) -> String {
    line([
      "type": "response_item",
      "payload": [
        "type": "function_call", "name": .string(name), "call_id": .string(id),
        "arguments": .string("{\"questions\":[{\"id\":\"q1\",\"question\":\"\(question)\"}]}"),
      ],
    ])
  }

  private static func output(_ id: String, _ output: String) -> String {
    line([
      "type": "response_item",
      "payload": ["type": "function_call_output", "call_id": .string(id), "output": .string(output)],
    ])
  }

  /// A transcript of the lines, each ended as the CLIs end theirs, at a path of its own
  private func transcript(_ lines: [String], end: String = "\n") -> String {
    let fixture = Fixture()
    fixture.write("transcript.jsonl", lines.joined(separator: "\n") + end)
    return "\(fixture.root)/transcript.jsonl"
  }
}
