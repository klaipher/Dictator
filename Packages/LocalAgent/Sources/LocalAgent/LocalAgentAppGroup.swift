import Foundation

/// The agent services are opt-in: the host app names the shared app group in its Info.plist
/// (`TGLocalAgentAppGroup`). Without that key nothing in LocalAgent starts.
public enum LocalAgentAppGroup {
    public static let infoKey = "TGLocalAgentAppGroup"

    public static func resolve(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        return text
    }

    static var source: () -> Any? = { Bundle.main.object(forInfoDictionaryKey: infoKey) }

    public static var configured: String? {
        resolve(source())
    }
}
