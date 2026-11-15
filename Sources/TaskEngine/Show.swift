import Foundation

extension TaskState {
  /// A step approved.sh ran on the developer's yes, as the checklist and the PR's report give it: its stage, the
  /// command, its exit status, and the developer's words
  public static func approvedLine(_ step: JSON) -> String {
    let command = step["command"].elements.compactMap(\.string).joined(separator: " ")
    let status = step["status"].int.map { "exit \($0)" } ?? "no exit status recorded"
    return
      "Ran on the developer's yes at \(step["stage"].string ?? "no stage"): `\(command)`, \(status): \(step["reason"].string ?? "")"
  }

  /// The checklist: one line per stage, [x] completed, [>] active, [-] skipped, [!] blocked, [ ] pending, with
  /// who works it when that isn't the session on the settings the header gives, and the findings with what became
  /// of each
  public func show() -> String {
    var lines: [String] = []
    let session = Settings(json["session"])?.at ?? ""
    let reviewer = Settings(json["reviewer"])?.at ?? ""
    // A routine task's skips of S2 and S3 give its classification's reason, which its own line gives once
    let classification = json["classification"]
    let routine = classification["design"] == false ? "Routine: \(classification["reason"].string ?? "")" : nil
    lines.append("\(json["task"].string ?? "") (\(kind), started \(json["created"].string ?? ""))")
    let reason = json["reviewer"]["reason"].string.map { ", of the session's own family: \($0)" } ?? ""
    lines.append("Session: \(session). Reviewer: \(reviewer)\(reason).")
    if let none = json["hook"]["none"].string {
      lines.append("Started without the agents' hook seeing it: \(none)")
    }
    if classification != .null {
      var line = "Classification: \(classification["design"].bool == true ? "design" : "routine")"
      let risks = classification["risks"].elements.compactMap(\.string)
      if risks.isEmpty == false {
        line += ", for \(risks.joined(separator: ", "))"
      }
      let amended = classification["amendments"].elements.isEmpty ? "" : " (amended)"
      lines.append(line + "\(amended): \(classification["reason"].string ?? "")")
      let unchanged = classification["unchanged"].elements.compactMap(\.string)
      if unchanged.isEmpty == false {
        lines.append(
          "Logic unchanged in the paths of \(titles(of: unchanged)): the reviewer checks that their changes keep their behavior"
        )
      }
    }
    if design != .null {
      lines.append("Design: v\(design["version"].int ?? 0), from \(design["file"].string ?? "")")
    }
    if json["waiting"] != .null {
      lines.append("Waiting on the developer in the chat: \(json["waiting"]["reason"].string ?? "")")
    }
    if json["pr"] != .null {
      lines.append("PR: #\(json["pr"]["number"].int ?? 0), \(json["pr"]["url"].string ?? "")")
    }
    if sizeApproval != .null {
      lines.append(
        "Size: past the \(sizeApproval["limit"].int ?? 0)-line limit, approved by the developer up to \(sizeApproval["count"].int ?? 0) counted lines: \(sizeApproval["reason"].string ?? "")"
      )
    }
    lines += approvedSteps.map(Self.approvedLine)
    if json["directed"] != .null {
      lines.append(
        "Next candidate: the change the developer asked for, exactly as asked, which passes S7 without a review: \(json["directed"]["reason"].string ?? "")"
      )
    }
    let marks = ["completed": "[x]", "active": "[>]", "skipped": "[-]", "blocked": "[!]", "pending": "[ ]"]
    for stage in stages {
      let id = stage["id"].string ?? ""
      let status = stage["status"].string ?? "pending"
      var line =
        "  \(marks[status] ?? "[ ]") \(id)\(String(repeating: " ", count: max(4 - id.count, 0)))\(stage["title"].string ?? "")"
      if status == "skipped" || status == "blocked" {
        let why = stage["reason"].string ?? ""
        line += " · \(status): \(status == "skipped" && why == routine ? "routine" : why)"
      } else if let who = who(stage, session: session, reviewer: reviewer) {
        line += " · \(who)"
      }
      if let candidate = stage["candidate"].string {
        line += " · \(candidate.prefix(7))"
      }
      if let none = stage["tests"]["none"].string {
        line += " · no tests: \(none)"
      }
      if let shared = stage["sharedPR"]["reason"].string {
        line += " · shared PR: \(shared)"
      }
      let review = stage["review"]
      if review["design"] != .null {
        line +=
          " · review \(review["id"].int ?? 0): \((review["outcome"].string ?? "").replacing("-", with: " ")), design v\(review["design"].int ?? 0)"
      } else if review != .null {
        let outcome = { (part: String) in (review[part]["outcome"].string ?? "").replacing("-", with: " ") }
        line += " · review \(review["id"].int ?? 0): code \(outcome("code")), UI/UX \(outcome("ui"))"
      } else if stage["directed"] != .null {
        line +=
          " · candidate \(stage["directed"]["candidate"].int ?? 0): the change the developer asked for, not independently reviewed"
      }
      // Only what a return really invalidated: a stage it found active or blocked held a result only if it has a
      // review, and the PR stage's result for the candidate it shows again still stands
      let history = stage["history"].elements.count { entry in
        (entry["status"].isIn("active", "blocked") == false || entry["review"] != .null)
          && (stage["id"] != "PR" || entry["candidate"] != stage["candidate"])
      }
      if history > 0 {
        line += " · earlier results invalidated: \(history)"
      }
      lines.append(line)
    }
    let findings = json["findings"].elements
    if findings.isEmpty == false {
      lines.append("Findings, after \(rounds) of \(allowedRounds) rounds of fixes:")
    }
    // The design review's follow the code's, under their own rounds, which are revisions
    let revisions = 2 + json["grants"].elements.count(where: { $0["stage"] == "S3" })
    for (index, finding) in (findings + json["designFindings"].elements).enumerated() {
      if index == findings.count {
        lines.append("Design findings, after \(designRounds) of \(revisions) rounds of revisions:")
      }
      var line =
        "  \(finding["id"].string ?? "") \(finding["severity"].string ?? "") \(finding["part"].string ?? "") · \(finding["location"].string ?? "") · "
      if finding["status"].string == "fixed" {
        line += "fixed"
      } else if finding["decision"] != .null {
        line +=
          "\(finding["decision"]["kind"].string ?? "") by the developer: \(finding["decision"]["reason"].string ?? "")"
      } else if finding["severity"].string == "Low" {
        line += "deferred"
      } else {
        line += "open"
      }
      if let attempts = finding["attempts"].int, attempts > 0 {
        line += " · unsuccessful fixes: \(attempts)"
      }
      lines.append(line)
    }
    return lines.joined(separator: "\n")
  }

  /// Who works a stage, unless it's the session on the settings the header gives: the reviewer and the developer by
  /// role, and a stage worked on other settings than its worker's now, as one done before a switch, with those
  private func who(_ stage: JSON, session: String, reviewer: String) -> String? {
    let owner = stage["owner"].string ?? ""
    if let by = Settings(stage["by"])?.at, by != (owner == "reviewer" ? reviewer : session) {
      return "\(owner): \(by)"
    }
    return owner == "session" ? nil : owner
  }
}
