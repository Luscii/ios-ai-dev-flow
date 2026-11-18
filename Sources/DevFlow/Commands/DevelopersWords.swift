import Foundation
import TaskEngine

// MARK: - DevelopersWords

/// The agents' hook's check of a `--reason` that records the developer's words: approved.sh's, with the value its size
/// step gives PR_SIZE_OVERRIDE, and task.sh's abandon, answer, decide, approve, back --by developer, a stage's skip
/// and a release's S12 completed. The whole reason
/// must be in what the developer typed or answered in the session's current turn, as its transcript holds it, Claude
/// Code's or Codex 0.165.0's, or the call is denied, and so is one whose words or transcript the hook can't read.
/// Tests: Tests/DevFlowTests/DevelopersWordsTests.swift, and the hook's cases in Scripts/tests/test-guardrails.sh and
/// test-approved.sh
enum DevelopersWords {
  // MARK: Internal

  /// A checked call: its command, as a denial names it, and the words it records as the developer's, or nil when the
  /// hook can't read them
  struct Call: Equatable {
    let name: String
    let words: [String]?
  }

  /// Why the hook denies a command's checked calls, or nil: one whose words it can't read, a transcript it can't
  /// read, and a reason that's in none of the developer's messages or answers of the turn. Codex's input names its
  /// turn, and Claude Code's doesn't
  static func denial(of commands: [[String]], transcript: String?, turn: String?) -> String? {
    let calls = commands.compactMap(call)
    if let held = calls.first(where: { $0.words == nil }) {
      return
        "The hook can't read this \(held.name) call, which may record the developer's words: a variable or a command substitution holds one of its words, or xargs runs it, which gives it words. Write the call out as plain words, in a call of its own, with the developer's words quoted exactly. A $ or a backtick reads as a variable or a substitution, so quote a part of their words without one."
    }
    guard let first = calls.first(where: { $0.words?.isEmpty == false }) else {
      return nil
    }

    do {
      let texts = try turn.map { try codex(transcript, turn: $0) } ?? claude(transcript)
      for call in calls {
        if let missing = call.words?.first(where: { said($0, in: texts) == false }) {
          return
            "\(call.name) records the developer's words, and \"\(missing)\" is in none of their messages or answers of this turn. Ask the developer, or quote their words exactly, as they gave them in this turn: a part of a message they typed, an option they picked, or a note they added. Their words of an earlier turn, a paste, a question's own text and a subagent's report don't count."
        }
      }
      return nil
    } catch {
      return
        "\(first.name) records the developer's words, and the hook can't check them against the session's transcript: \(error)"
    }
  }

  /// The checked call a simple command runs, or nil: approved.sh in the one shape it runs, and task.sh's abandon,
  /// answer, decide, approve, back --by developer, stage <id> skipped and stage S12 completed, each by any path or as
  /// dev's command, as the first word from the program it runs on that names one, so no wrapper hides it, though a
  /// reader's words and a builtin's, such as echo's, are only names. A word a variable or a substitution holds, where
  /// the hook reads whether the call is checked, reads as checked, and anywhere in a checked call leaves its words
  /// unread. xargs leaves every call it runs unread, a help call included, as the developer decided on 2026-11-16: it
  /// gives a call words the hook can't read
  static func call(_ words: [String]) -> Call? {
    let runs = PreToolUseCommand.executed(words)
    let program = runs < words.count ? (words[runs] as NSString).lastPathComponent : ""
    guard PreToolUseCommand.readers.contains(program) == false, PreToolUseCommand.builtins.contains(program) == false,
      let script = words.indices.dropFirst(runs).first(where: { index in
        let name = (words[index] as NSString).lastPathComponent
        // dev as a word of another call's names it only with a command after it
        return ["approved.sh", "task.sh"].contains(name) || name == "dev" && (index == runs || index + 1 < words.count)
      })
    else {
      return nil
    }

    var arguments = Array(words[(script + 1)...])
    var name = (words[script] as NSString).lastPathComponent
    let held = { (word: String) in word.contains("$") || word.contains("`") }
    // xargs gives the program it runs words the hook can't read, its command, its reason or a --help among them, so
    // none of the three runs behind it
    if ["approved.sh", "dev", "task.sh"].contains(name),
      words[..<script].contains(where: { ($0 as NSString).lastPathComponent == "xargs" })
    {
      return Call(name: name, words: nil)
    }
    if name == "dev", let command = arguments.first {
      // Its command, which a variable may hold as it may hold task.sh's
      if held(command) {
        return Call(name: name, words: nil)
      }
      name = "\(command).sh"
      arguments.removeFirst()
    }
    switch name {
    case "approved.sh":
      // --reason <words> -- <step>, the only call it runs: its words, and the value a size step's first word assigns.
      // The step's later words are approved.sh's own to read
      if Usage.asked(arguments) {
        return nil
      }
      if arguments.prefix(4).contains(where: held) {
        return Call(name: name, words: nil)
      }
      guard arguments.count > 3, arguments[0] == "--reason", arguments[2] == "--" else {
        return nil
      }

      let size =
        arguments[3].hasPrefix("PR_SIZE_OVERRIDE=") ? [String(arguments[3].drop { $0 != "=" }.dropFirst())] : []
      return Call(name: name, words: [arguments[1]] + size)

    case "task.sh":
      // Read as TaskCommand.run reads it: each leading --release <version> after the command, a -h or --help among
      // the options only printing the usage, each valued option taking the next word, and -- ending the options
      arguments = TaskCommand.released(arguments)
      guard let command = arguments.first, TaskCommand.asksUsage(arguments) == false else {
        return nil
      }

      var positional: [String] = []
      var reasons: [String] = []
      var by: [String] = []
      var rest = arguments.dropFirst()[...]
      while let argument = rest.popFirst() {
        if TaskCommand.valued.contains(argument) {
          let value = rest.popFirst()
          reasons += argument == "--reason" ? [value].compactMap(\.self) : []
          by += argument == "--by" ? [value].compactMap(\.self) : []
        } else if argument == "--" {
          positional += rest
          break
        } else if argument.hasPrefix("-") == false {
          positional.append(argument)
        }
      }
      let checked =
        switch command {
        case "abandon",
          "answer",
          "approve",
          "decide":
          true

        case "back":
          by.contains { $0 == "developer" || held($0) }

        case "stage":
          // A skip, and a release's S12 completed, the developer's stage
          positional.dropFirst().first.map { status in
            status == "skipped" || held(status)
              || status == "completed" && positional.first.map { $0 == "S12" || held($0) } == true
          } == true

        default:
          held(command)
        }
      // Every --reason is checked, though task.sh records the last
      return checked
        ? Call(name: "task.sh \(command)", words: arguments.contains(where: held) ? nil : reasons) : nil

    default:
      return nil
    }
  }

  /// Whether the whole reason is in one of the texts, at word boundaries, so accept isn't found in unacceptable,
  /// ignoring case, runs of whitespace and the kind of quote marks. An empty reason is in none
  static func said(_ reason: String, in texts: [String]) -> Bool {
    let plain = { (text: String) in
      text.lowercased().replacing(/[‘’“”"]/, with: "'").split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    let wordy = { (character: Character?) in character.map { $0.isLetter || $0.isNumber } == true }
    let needle = plain(reason)
    return needle.isEmpty == false
      && texts.map(plain).contains { text in
        // Each place it starts at, as one inside a longer word may overlap one that stands alone
        var from = text.startIndex
        while let found = text[from...].range(of: needle) {
          let before = found.lowerBound > text.startIndex ? text[text.index(before: found.lowerBound)] : nil
          let after = found.upperBound < text.endIndex ? text[found.upperBound] : nil
          if (wordy(needle.first) && wordy(before)) == false, (wordy(needle.last) && wordy(after)) == false {
            return true
          }
          from = text.index(after: found.lowerBound)
        }
        return false
      }
  }

  /// The developer's texts of the current turn in Claude Code's transcript: their last typed message, without its
  /// pastes, and the answers they gave after it
  static func claude(_ transcript: String?) throws -> [String] {
    var typed: String?
    var answers: [(question: String, texts: [String])] = []
    var asked = Set<String>()
    try scan(transcript) { entry in
      let message = entry["message"]
      let attachment = entry["attachment"]
      switch entry["type"].string {
      case _ where entry["isSidechain"].bool == true:
        break

      case "assistant":
        // The questions the session asked, by their calls' ids
        asked.formUnion(
          message["content"]
            .elements
            .filter { $0["type"].string == "tool_use" && $0["name"].string == "AskUserQuestion" }
            .compactMap { $0["id"].string }
        )

      case "user" where typed == nil && entry["origin"]["kind"].string == "human":
        typed = text(message["content"])

      // A message typed while the agent works, which Claude Code queues and never writes as a user entry
      case "attachment"
      where typed == nil && attachment["type"].string == "queued_command"
        && attachment["origin"]["kind"].string == "human":
        typed = text(attachment["prompt"])

      // An answer: the options picked or the text typed, and the notes. The result's own text repeats the question,
      // and an annotation's preview is the agent's
      case "user" where typed == nil:
        if let given = entry["toolUseResult"]["answers"].object {
          let notes = entry["toolUseResult"]["annotations"].fields.values.compactMap { $0["notes"].string }
          let texts = given.values.compactMap(\.string) + notes
          answers += message["content"].elements.compactMap { $0["tool_use_id"].string }.map { ($0, texts) }
        }

      default:
        break
      }
      // Past the typed message, only the question of an answer still without one is looked up, as one asked before
      // a message typed while it was open is: no text is taken from there
      return typed == nil || answers.contains { asked.contains($0.question) == false }
    }
    guard let typed else {
      throw Failure(
        "it holds no message the developer typed. Ask the developer in the chat, and record their words once they answer."
      )
    }

    // A paste may hold other people's words: each block goes, up to its closing tag of the same id, or to the
    // message's end when that never comes
    var own = typed
    while let open = own.firstMatch(of: /<pasted_content([^>]*)>/) {
      let close = own[open.range.upperBound...].range(of: "</pasted_content\(open.1)>")
      own.replaceSubrange(open.range.lowerBound..<(close?.upperBound ?? own.endIndex), with: " ")
    }
    return [own] + answers.filter { asked.contains($0.question) }.flatMap(\.texts)
  }

  /// The developer's texts of the hook's turn in Codex 0.165.0's rollout: the messages they typed, with the answers a
  /// reply block holds in place of it, and Plan mode's answers. A paste counts, as the rollout can't tell one from
  /// typed text, which the developer accepted on 2026-11-16
  static func codex(_ transcript: String?, turn: String) throws -> [String] {
    var typed: [String] = []
    var outputs: [(call: String, output: String)] = []
    var asked = Set<String>()
    var started = false
    try scan(transcript) { entry in
      let payload = entry["payload"]
      switch (entry["type"].string, payload["type"].string) {
      // The turn's start, where its window ends: a thread runs one turn at a time
      case ("event_msg", "task_started"):
        started = payload["turn_id"].string == turn
        return false

      // A legacy thread's typed message
      case ("event_msg", "user_message"):
        typed += [payload["message"].string].compactMap(\.self)

      // Each item the developer typed, by its kind and provenance: AGENTS.md's and the environment's have others
      case ("response_item", "message") where payload["role"].string == "user":
        let metadata = payload["internal_chat_message_metadata_passthrough"]
        typed += payload["content"].elements.enumerated().compactMap { index, item in
          metadata["content_item_kinds"][index].string == "user.text"
            && metadata["content_item_metadata"][index]["provenance"]["type"].string == "user"
            ? item["text"].string : nil
        }

      case ("response_item", "function_call") where payload["name"].string == "request_user_input":
        asked.formUnion([payload["call_id"].string].compactMap(\.self))

      case ("response_item", "function_call_output"):
        if let call = payload["call_id"].string, let output = payload["output"].string {
          outputs.append((call, output))
        }

      default:
        break
      }
      return true
    }
    guard started else {
      throw Failure(
        "its last turn isn't this call's, \(turn), as Codex 0.165.0 starts one. Run the call again, and tell the developer when it's denied again: Codex's transcript may have changed, which a newer dev-flow-work reads."
      )
    }
    guard typed.isEmpty == false else {
      throw Failure(
        "it holds no message the developer typed in this turn. Ask the developer in the chat, and record their words once they answer."
      )
    }

    // The default mode's reply to a question holds the agent's question too: only its answers count
    let reply = /<send_user_message_question_reply>([\s\S]*?)<\/send_user_message_question_reply>/
    let replies = typed.flatMap { $0.matches(of: reply) }.flatMap { json(String($0.1)).elements }
    // Plan mode's output: the labels chosen, and the text typed after user_note:
    let chosen = outputs.filter { asked.contains($0.call) }
      .flatMap { json($0.output)["answers"].fields.values.flatMap { $0["answers"].elements.compactMap(\.string) } }
    return typed.map { $0.replacing(reply, with: " ") } + replies.compactMap { $0["answer"].string }
      + chosen.map { $0.hasPrefix("user_note: ") ? String($0.dropFirst("user_note: ".count)) : $0 }
  }

  // MARK: Private

  /// Reads a transcript's entries from its last line to its first, until the visitor returns false. A blank line
  /// holds none. Any other line must be an object with a type: the hook can't tell what one that isn't was, the
  /// developer's latest message among them, so it reads no further, the last line included, which may be mid-write
  private static func scan(_ transcript: String?, _ visit: (JSON) -> Bool) throws {
    guard let transcript, transcript.isEmpty == false else {
      throw Failure(
        "the hook's input names none. Tell the developer: the session's CLI gave the hook no transcript, as Codex gives none for an ephemeral run, or its hook input changed, which a newer dev-flow-work reads."
      )
    }
    guard let data = try? Data(contentsOf: URL(fileURLWithPath: transcript), options: .mappedIfSafe) else {
      throw Failure("\(transcript) can't be opened. Tell the developer.")
    }

    let decoder = JSONDecoder()
    var end = data.endIndex
    while end > data.startIndex {
      let start = data[..<end].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
      let line = data[start..<end]
      end = max(start - 1, data.startIndex)
      if line.allSatisfy({ [0x20, 0x09, 0x0D].contains($0) }) {
        continue
      }
      guard let entry = try? decoder.decode(JSON.self, from: line), entry["type"].string != nil else {
        throw Failure(
          "a line of \(transcript) isn't an entry the hook can read, a JSON object with a type, so it can't tell which message is the developer's last. The line may be mid-write: run the call again, and tell the developer when it's denied again, as the CLI's transcript may have changed, which a newer dev-flow-work reads."
        )
      }

      if visit(entry) == false {
        return
      }
    }
  }

  /// A message's text: a string, or its text blocks, as one with an image has
  private static func text(_ content: JSON) -> String {
    content.string
      ?? content.elements.compactMap { $0["type"].string == "text" ? $0["text"].string : nil }.joined(separator: "\n")
  }

  /// A text read as JSON, or null
  private static func json(_ text: String) -> JSON {
    (try? JSONDecoder().decode(JSON.self, from: Data(text.utf8))) ?? .null
  }
}
