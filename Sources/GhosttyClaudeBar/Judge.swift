import Foundation
import GhosttyClaudeBarCore

/// Classifies a finished turn as DONE / WAITING / ACTIVE via Haiku, falling back
/// to the heuristic if the CLI is unavailable.
enum Judge {
    static func classify(lastMessage: String?) -> String {
        guard let msg = lastMessage, !msg.isEmpty else { return "ACTIVE" }

        let prompt = """
        Classify the assistant's FINAL message in a coding session. Reply with EXACTLY one word, nothing else.

        WAITING — the assistant is BLOCKED on the user: it asks a direct question it needs answered, or requests a decision/permission/credential/choice before it can continue. Pick WAITING only when the user MUST act for work to move forward.
        DONE — the task is complete; a result was delivered and nothing is required from the user. An OPTIONAL, take-it-or-leave-it offer of more help ("let me know if you want…", "I can also…", "want me to do X next?") is STILL done — an optional offer is not a blocking question.
        ACTIVE — the assistant is narrating in-progress work it will continue on its own, no user input needed.

        When the message both reports completion AND offers an optional next step, choose DONE.

        Message:
        \(String(msg.prefix(4000)))
        """

        let out = (ClaudeCLI.run(prompt) ?? "").uppercased()
        if out.contains("WAITING") { return "WAITING" }
        if out.contains("DONE") { return "DONE" }
        if out.contains("ACTIVE") { return "ACTIVE" }
        return Recommender.heuristicState(lastText: msg)
    }
}
