import Foundation

/// Everything we need from a session transcript, computed in a SINGLE forward
/// pass over the file. Previously the matcher (fingerprint) and the row builder
/// (last assistant message) each read and re-parsed the whole `.jsonl` — multiple
/// reads per session, which made the menu sluggish on large transcripts. This
/// reads once.
public struct TranscriptScan: Sendable {
    public let fingerprint: String
    public let lastAssistantText: String?
}

public enum Transcript {
    public static func scan(path: String?, cwd: String) -> TranscriptScan {
        var fingerprintParts = [cwd.lowercased()]
        var lastText: String?

        if let path, let content = try? String(contentsOfFile: path, encoding: .utf8) {
            for (i, line) in content.split(separator: "\n", omittingEmptySubsequences: true).enumerated() {
                guard let data = line.data(using: .utf8),
                      let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
                else { continue }

                switch d["type"] as? String {
                case "user":
                    if i <= 500 {
                        let text = TextAnalysis.messageText(d["message"])
                        if !text.isEmpty, !text.hasPrefix("[tool:") {
                            fingerprintParts.append(String(text.prefix(400)).lowercased())
                        }
                    }
                case "assistant":
                    let text = TextAnalysis.messageText(d["message"])
                    if !text.isEmpty, !text.hasPrefix("[tool:") {
                        if i <= 500 { fingerprintParts.append(String(text.prefix(200)).lowercased()) }
                        lastText = text // keep the latest readable assistant message
                    }
                default:
                    break
                }
            }
        }

        return TranscriptScan(
            fingerprint: fingerprintParts.joined(separator: " "),
            lastAssistantText: lastText
        )
    }
}
