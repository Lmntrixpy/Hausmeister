import Foundation

/// The dashboard opened at launch, chosen in the app. Stored per server; empty means
/// "like Home Assistant" (the user's or system default panel there).
enum DefaultDashboardPreference {
    static func storageKey(serverID: UUID) -> String {
        "Hausmeister.defaultDashboard.\(serverID.uuidString)"
    }
}
