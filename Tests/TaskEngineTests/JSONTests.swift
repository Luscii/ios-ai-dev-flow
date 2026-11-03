@testable import TaskEngine
import Testing

struct JSONTests {
  @Test func `text renders a value as jq does`() throws {
    let value = JSON.object([
      "summary": .string("Tab\there, \"quoted\", back\\slash, new\nline, bell\u{07}"),
      "findings": .array([]),
      "ui": .object([:]),
      "earlier": .array([.object(["id": .int(2), "fixed": .bool(true), "note": .null, "score": .double(1.5)])]),
    ])
    let expected = """
      {
        "earlier": [
          {
            "fixed": true,
            "id": 2,
            "note": null,
            "score": 1.5
          }
        ],
        "findings": [],
        "summary": "Tab\\there, \\"quoted\\", back\\\\slash, new\\nline, bell\\u0007",
        "ui": {}
      }
      """
    #expect(try value.text() == expected)
  }
}
