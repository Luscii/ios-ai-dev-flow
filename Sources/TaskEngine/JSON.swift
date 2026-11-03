import Foundation

// MARK: - JSON

/// A JSON value, kept as it was read so the parts of a task's state that other scripts write round-trip
/// through the engine untouched.
public enum JSON: Equatable, Sendable {
  case null
  case bool(Bool)
  case int(Int)
  case double(Double)
  case string(String)
  case array([JSON])
  case object([String: JSON])

  // MARK: Public

  public var string: String? {
    if case .string(let value) = self {
      return value
    }
    return nil
  }

  public var int: Int? {
    switch self {
    case .int(let value):
      value
    case .double(let value) where value == value.rounded():
      Int(value)
    default:
      nil
    }
  }

  public var double: Double? {
    switch self {
    case .int(let value):
      Double(value)
    case .double(let value):
      value
    default:
      nil
    }
  }

  public var bool: Bool? {
    if case .bool(let value) = self {
      return value
    }
    return nil
  }

  public var array: [JSON]? {
    if case .array(let value) = self {
      return value
    }
    return nil
  }

  public var object: [String: JSON]? {
    if case .object(let value) = self {
      return value
    }
    return nil
  }

  public var isNull: Bool {
    self == .null
  }
}

// MARK: Codable

extension JSON: Codable {
  public init(from decoder: Decoder) throws {
    let container = try decoder.singleValueContainer()
    if container.decodeNil() {
      self = .null
    } else if let value = try? container.decode(Bool.self) {
      self = .bool(value)
    } else if let value = try? container.decode(Int.self) {
      self = .int(value)
    } else if let value = try? container.decode(Double.self) {
      self = .double(value)
    } else if let value = try? container.decode(String.self) {
      self = .string(value)
    } else if let value = try? container.decode([JSON].self) {
      self = .array(value)
    } else if let value = try? container.decode([String: JSON].self) {
      self = .object(value)
    } else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a JSON value")
    }
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case .null:
      try container.encodeNil()
    case .bool(let value):
      try container.encode(value)
    case .int(let value):
      try container.encode(value)
    case .double(let value):
      try container.encode(value)
    case .string(let value):
      try container.encode(value)
    case .array(let value):
      try container.encode(value)
    case .object(let value):
      try container.encode(value)
    }
  }
}

// MARK: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral

extension JSON: ExpressibleByStringLiteral, ExpressibleByIntegerLiteral, ExpressibleByBooleanLiteral,
  ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral, ExpressibleByNilLiteral
{
  public init(stringLiteral value: String) {
    self = .string(value)
  }

  public init(integerLiteral value: Int) {
    self = .int(value)
  }

  public init(booleanLiteral value: Bool) {
    self = .bool(value)
  }

  public init(arrayLiteral elements: JSON...) {
    self = .array(elements)
  }

  public init(dictionaryLiteral elements: (String, JSON)...) {
    self = .object(Dictionary(elements, uniquingKeysWith: { _, last in last }))
  }

  public init(nilLiteral _: ()) {
    self = .null
  }
}

extension JSON {
  /// Reads a JSON file
  public static func read(file: URL) throws -> JSON {
    try JSONDecoder().decode(JSON.self, from: Data(contentsOf: file))
  }

  /// The value as text, the way the file is saved and a reviewer's answer is shown: as `jq .` prints it, with
  /// two-space indents, `"key": value`, empty arrays and objects on one line, and the keys sorted
  public func text() throws -> String {
    var out = ""
    render(into: &out, indent: "")
    return out
  }

  private func render(into out: inout String, indent: String) {
    switch self {
    case .null:
      out += "null"

    case .bool(let value):
      out += value ? "true" : "false"

    case .int(let value):
      out += String(value)

    case .double(let value):
      out += String(value)

    case .string(let value):
      out += JSON.quoted(value)

    case .array(let elements):
      guard elements.isEmpty == false else {
        out += "[]"
        return
      }

      let inner = indent + "  "
      out += "[\n"
      for (index, element) in elements.enumerated() {
        out += inner
        element.render(into: &out, indent: inner)
        out += index == elements.count - 1 ? "\n" : ",\n"
      }
      out += indent + "]"

    case .object(let members):
      guard members.isEmpty == false else {
        out += "{}"
        return
      }

      let inner = indent + "  "
      let keys = members.keys.sorted()
      out += "{\n"
      for (index, key) in keys.enumerated() {
        out += inner + JSON.quoted(key) + ": "
        members[key]?.render(into: &out, indent: inner)
        out += index == keys.count - 1 ? "\n" : ",\n"
      }
      out += indent + "}"
    }
  }

  /// A JSON string literal, escaped as jq escapes it: the quote, the backslash, and the control characters
  private static func quoted(_ value: String) -> String {
    var out = "\""
    for scalar in value.unicodeScalars {
      switch scalar {
      case "\"":
        out += "\\\""
      case "\\":
        out += "\\\\"
      case "\n":
        out += "\\n"
      case "\r":
        out += "\\r"
      case "\t":
        out += "\\t"
      case "\u{08}":
        out += "\\b"
      case "\u{0C}":
        out += "\\f"
      case let control where control.value < 0x20 || control.value == 0x7F:
        out += String(format: "\\u%04x", control.value)
      default:
        out.unicodeScalars.append(scalar)
      }
    }
    return out + "\""
  }

  /// Encodes a value into JSON, through its Codable conformance
  public static func of(_ value: some Encodable) throws -> JSON {
    try JSONDecoder().decode(JSON.self, from: JSONEncoder().encode(value))
  }
}
