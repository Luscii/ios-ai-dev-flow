import Foundation

/// The shape of each review's answer, which the reviewer's tool enforces: codex through --output-schema, and
/// claude through --json-schema. review.sh writes the one it needs beside the handoff.
public enum ReviewSchemas {
  public static let architecture = """
    {
      "type": "object",
      "additionalProperties": false,
      "required": ["summary", "findings", "earlier", "questions"],
      "properties": {
        "summary": { "type": "string" },
        "findings": {
          "type": "array",
          "items": {
            "type": "object",
            "additionalProperties": false,
            "required": ["id", "severity", "location", "evidence", "expected", "remedy"],
            "properties": {
              "id": { "type": "string" },
              "severity": { "type": "string", "enum": ["Critical", "High", "Medium", "Low"] },
              "location": { "type": "string" },
              "evidence": { "type": "string" },
              "expected": { "type": "string" },
              "remedy": { "type": "string" }
            }
          }
        },
        "earlier": {
          "type": "array",
          "items": {
            "type": "object",
            "additionalProperties": false,
            "required": ["id", "status", "note"],
            "properties": {
              "id": { "type": "string" },
              "status": { "type": "string", "enum": ["fixed", "remains"] },
              "note": { "type": "string" }
            }
          }
        },
        "questions": { "type": "array", "items": { "type": "string" } }
      }
    }
    """

  public static let code = """
    {
      "type": "object",
      "additionalProperties": false,
      "required": ["summary", "code", "ui", "earlier", "questions"],
      "properties": {
        "summary": { "type": "string" },
        "code": {
          "type": "object",
          "additionalProperties": false,
          "required": ["summary", "findings"],
          "properties": {
            "summary": { "type": "string" },
            "findings": {
              "type": "array",
              "items": {
                "type": "object",
                "additionalProperties": false,
                "required": ["id", "severity", "location", "evidence", "expected", "remedy", "route", "inScope"],
                "properties": {
                  "id": { "type": "string" },
                  "severity": { "type": "string", "enum": ["Critical", "High", "Medium", "Low"] },
                  "location": { "type": "string" },
                  "evidence": { "type": "string" },
                  "expected": { "type": "string" },
                  "remedy": { "type": "string" },
                  "route": { "type": "string", "enum": ["implementation", "design"] },
                  "inScope": { "type": "boolean" }
                }
              }
            }
          }
        },
        "ui": {
          "type": "object",
          "additionalProperties": false,
          "required": ["summary", "findings"],
          "properties": {
            "summary": { "type": "string" },
            "findings": {
              "type": "array",
              "items": {
                "type": "object",
                "additionalProperties": false,
                "required": ["id", "severity", "location", "evidence", "expected", "remedy", "route", "inScope"],
                "properties": {
                  "id": { "type": "string" },
                  "severity": { "type": "string", "enum": ["Critical", "High", "Medium", "Low"] },
                  "location": { "type": "string" },
                  "evidence": { "type": "string" },
                  "expected": { "type": "string" },
                  "remedy": { "type": "string" },
                  "route": { "type": "string", "enum": ["implementation", "design"] },
                  "inScope": { "type": "boolean" }
                }
              }
            }
          }
        },
        "earlier": {
          "type": "array",
          "items": {
            "type": "object",
            "additionalProperties": false,
            "required": ["id", "status", "note"],
            "properties": {
              "id": { "type": "string" },
              "status": { "type": "string", "enum": ["fixed", "remains"] },
              "note": { "type": "string" }
            }
          }
        },
        "questions": { "type": "array", "items": { "type": "string" } }
      }
    }
    """

  public static func text(for type: String) -> String {
    if type == "architecture" {
      architecture
    } else {
      code
    }
  }
}
