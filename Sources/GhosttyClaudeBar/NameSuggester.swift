import Foundation
import GhosttyClaudeBarCore

/// Asks Haiku for a concise title that matches a session's content, for the
/// "fix name" action (which then sends `/rename <title>` into the session).
enum NameSuggester {
    static func suggest(sessionId: String, displayCwd: String) -> String? {
        let cwd = Paths.expandHome(displayCwd)
        guard let path = Paths.transcriptPath(sessionId: sessionId, cwd: cwd) else { return nil }

        // The fingerprint is SEEDED with the cwd (Transcript.scan), so its raw
        // length clears a naive `> 20` guard even for an empty session. Strip that
        // seed and require real conversation content before asking for a title —
        // otherwise we'd rename an empty session from its folder name alone.
        let fingerprint = Transcript.scan(path: path, cwd: cwd).fingerprint
        let seed = cwd.lowercased()
        let body = (fingerprint.hasPrefix(seed) ? String(fingerprint.dropFirst(seed.count)) : fingerprint)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard body.count > 20 else { return nil }
        let content = String(body.prefix(3500))

        let prompt = """
        Generate a concise, specific title for this coding session — 3 to 6 words, Title Case, \
        no quotes, no trailing punctuation. It should capture what the session is actually about. \
        Reply with ONLY the title.

        Session content:
        \(content)
        """

        guard let out = ClaudeCLI.run(prompt) else { return nil }
        let title = (out.split(separator: "\n").first.map(String.init) ?? out)
            .replacingOccurrences(of: "\"", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Validate before it gets typed verbatim as `/rename <title>`: a refusal,
        // an explanation, or a command-like line must never be sent.
        return isValidTitle(title) ? title : nil
    }

    /// A usable rename target is a short noun phrase — not a sentence, refusal, or
    /// command. Reject anything that doesn't look like a 1–8 word title so a bad
    /// model reply degrades to "no rename" rather than a garbage `/rename`.
    static func isValidTitle(_ raw: String) -> Bool {
        let title = String(raw.prefix(60)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return false }
        if title.hasPrefix("/") { return false }                 // command-like
        if title.contains(": ") || title.hasSuffix(":") { return false } // "Title: …" preamble
        if title.contains(". ") || title.contains("?") || title.contains("!") { return false } // prose
        let words = title.split(whereSeparator: { $0 == " " })
        guard (1...8).contains(words.count) else { return false } // a sentence, not a title
        let lower = title.lowercased()
        let refusals = ["i ", "i'm", "i’m", "sorry", "as an", "as a ", "unfortunately",
                        "here's", "here is", "here are", "based on", "this session",
                        "the session", "okay", "sure", "certainly", "of course", "unable"]
        if refusals.contains(where: { lower.hasPrefix($0) }) { return false }
        if lower.contains("can't") || lower.contains("cannot") || lower.contains("can not") { return false }
        return true
    }
}
