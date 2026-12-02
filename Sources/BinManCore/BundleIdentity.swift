import Foundation

/// Which Bin Man a bundle id names. The released app is `uk.co.stevenmckinnon.binman`; a plain
/// `scripts/build-app.sh` makes a development build under `uk.co.stevenmckinnon.binman.dev`
/// ("Bin Man Dev"), and the update test uses `….updatetest`.
///
/// The development build has an id of its own because macOS keeps privacy permissions (Desktop,
/// Documents, Downloads, media library, Full Disk Access) per bundle id *and* signature. A local
/// build signed with an Apple Development identity or ad hoc, under the released id, doesn't
/// satisfy the code requirement stored with the released app's permissions: macOS asks again and
/// records the answer for the local build, and the released copy is then asked again in its turn.
/// Under its own id each copy keeps its own permissions, preferences, login item and notification
/// settings.
public enum BundleIdentity {
    public static let released = "uk.co.stevenmckinnon.binman"
    public static let developmentSuffix = ".dev"
    /// The id the earliest builds used.
    public static let original = "local.binman.app"

    public static func isDevelopment(_ id: String?) -> Bool {
        id?.hasSuffix(developmentSuffix) == true
    }

    /// Where the first launch under `id` copies its preferences from, in order of preference: a
    /// development build starts from the released app's (it shares the released app's records in
    /// Application Support, so the two agree), and anything else from the original id's. The
    /// source is only read, never changed; nothing is copied into an id that already has some.
    public static func preferenceSeeds(for id: String) -> [String] {
        if isDevelopment(id) {
            let base = String(id.dropLast(developmentSuffix.count))
            return [base, original].filter { $0 != id && !$0.isEmpty }
        }
        return id == original ? [] : [original]
    }
}
