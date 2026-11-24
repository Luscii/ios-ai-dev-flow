import Foundation

// MARK: - Project's development flags

extension Project {
  // MARK: Public

  /// The names of the cases the declaration of the enum named type has in the source, none when it doesn't declare
  /// it: the case declarations directly in the enum's body, with comments and string literals read as no code
  public static func flagCases(in source: String, type: String) -> Set<String> {
    let code = code(source)
    let pattern = #"\benum\s+"# + NSRegularExpression.escapedPattern(for: type) + #"\b"#
    guard let declaration = code.range(of: pattern, options: .regularExpression),
      let open = code[declaration.upperBound...].firstIndex(of: "{")
    else {
      return []
    }

    // The body's own lines, without what nested braces hold, such as a computed property's switch
    var body = ""
    var depth = 0
    for character in code[code.index(after: open)...] {
      if character == "{" {
        depth += 1
      } else if character == "}" {
        if depth == 0 {
          break
        }
        depth -= 1
      } else if depth == 0 || character == "\n" {
        body.append(character)
      }
    }
    var cases = Set<String>()
    // A declaration over several lines, as `case` alone on its line or a list broken after its commas, on one
    let declarations = body.replacingOccurrences(of: #"\bcase\s*\n\s*"#, with: "case ", options: .regularExpression)
      .replacingOccurrences(of: #",\s*\n"#, with: ", ", options: .regularExpression)
    for line in declarations.split(separator: "\n") {
      guard let range = line.range(of: #"^\s*(indirect\s+)?case\s+"#, options: .regularExpression) else {
        continue
      }

      // Each element of `case a, b(Int, String) = 1`, split where no parenthesis is open
      var parentheses = 0
      var element = ""
      for character in line[range.upperBound...] + "," {
        if character == "(" {
          parentheses += 1
        } else if character == ")" {
          parentheses -= 1
        } else if character == ",", parentheses == 0 {
          if let name = element.range(of: #"^\s*[A-Za-z_][A-Za-z0-9_]*"#, options: .regularExpression) {
            cases.insert(element[name].trimmingCharacters(in: .whitespaces))
          }
          element = ""
          continue
        }
        element.append(character)
      }
    }
    return cases
  }

  // MARK: Private

  /// The source with its comments and string literals left out, line breaks kept: a `//` comment to the end of
  /// its line, a `/* */` one with Swift's nesting, and a string, `"`, `"""` or raw with any number of `#`
  private static func code(_ source: String) -> String {
    let characters = Array(source)
    func at(_ index: Int) -> Character? {
      if index < characters.count {
        characters[index]
      } else {
        nil
      }
    }

    func matches(_ text: String, _ index: Int) -> Bool {
      text.enumerated().allSatisfy { at(index + $0.offset) == $0.element }
    }
    func opensString(_ index: Int) -> Bool {
      var index = index
      while at(index) == "#" {
        index += 1
      }
      return at(index) == "\""
    }

    var code = ""
    // The index past the comment that opens at the index, a `//` one to its line's end or a `/* */` one with
    // Swift's nesting, or nil when none does
    func skipComment(_ start: Int) -> Int? {
      var index = start
      if matches("//", index) {
        while index < characters.count, characters[index] != "\n" {
          index += 1
        }
        return index
      }
      guard matches("/*", index) else {
        return nil
      }

      var depth = 0
      repeat {
        if matches("/*", index) {
          depth += 1
          index += 2
        } else if matches("*/", index) {
          depth -= 1
          index += 2
        } else {
          if characters[index] == "\n" {
            code.append("\n")
          }
          index += 1
        }
      } while depth > 0 && index < characters.count
      return index
    }

    // The index past the string that opens at the index: its #s and a quote, or three, up to the same quotes and
    // #s, with each interpolation skipped to its closing parenthesis, past the comments and strings inside it
    func skipString(_ start: Int) -> Int {
      var hashes = 0
      while at(start + hashes) == "#" {
        hashes += 1
      }
      let quotes = matches("\"\"\"", start + hashes) ? "\"\"\"" : "\""
      let close = quotes + String(repeating: "#", count: hashes)
      let escape = "\\" + String(repeating: "#", count: hashes)
      var index = start + hashes + quotes.count
      while index < characters.count, matches(close, index) == false {
        if matches(escape + "(", index) {
          index += escape.count
          var depth = 0
          repeat {
            if let next = skipComment(index) {
              index = next
              continue
            }
            if opensString(index) {
              index = skipString(index)
              continue
            }
            depth += characters[index] == "(" ? 1 : characters[index] == ")" ? -1 : 0
            index += 1
          } while depth > 0 && index < characters.count
          continue
        }
        if characters[index] == "\n" || (matches(escape + "\n", index) && quotes.count == 3) {
          code.append("\n")
        }
        index += matches(escape, index) ? escape.count + 1 : 1
      }
      return index + close.count
    }

    var index = 0
    while index < characters.count {
      if let next = skipComment(index) {
        index = next
      } else if opensString(index) {
        index = skipString(index)
      } else {
        code.append(characters[index])
        index += 1
      }
    }
    return code
  }
}
