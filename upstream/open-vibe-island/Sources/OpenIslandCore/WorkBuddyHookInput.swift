import Foundation

/// kxisland: WorkBuddy sends Claude Code's hook JSON with a few differences,
/// each of which would fail the decoding and lose the event:
/// - its documentation leaves `cwd` out of Stop, SessionStart and PreCompact
///   (left empty when it is not known: the bridge then keeps the session's);
/// - `permission_mode` has more values ("work", "fullAccess", "ignore" in 5.13);
/// - `permission_suggestions` are `{rule, behavior, destination, label}`, and
///   WorkBuddy does not read them back from the answer.
/// It also says which app the session runs in. The environment does not: opened
/// from a terminal, WorkBuddy hands that terminal's TERM_PROGRAM to its hooks.
public enum WorkBuddyHookInput {
    public static func completed(
        _ data: Data,
        environment: [String: String],
        hostApp: String? = HostAppResolver.hostAppName()
    ) -> Data {
        guard var object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return data }
        if object["cwd"] as? String == nil {
            object["cwd"] = environment["CODEBUDDY_PROJECT_DIR"] ?? ""
        }
        if let mode = object["permission_mode"] as? String, ClaudePermissionMode(rawValue: mode) == nil {
            object["permission_mode"] = nil
        }
        object["permission_suggestions"] = nil
        let isGlobal = (object["transcript_path"] as? String)?.contains("/.workbuddy-ai/") == true
        object["terminal_app"] = hostApp ?? (isGlobal ? "WorkBuddy AI" : "WorkBuddy")
        return (try? JSONSerialization.data(withJSONObject: object)) ?? data
    }
}
