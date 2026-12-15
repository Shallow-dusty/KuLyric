import Foundation
import KuLyricCore

/// Run SQLite work off the main actor. Callers check cancellation before updating view state.
func queryStats<T: Sendable>(_ store: ListeningStatsStore,
                             _ query: @escaping @Sendable (ListeningStatsStore) -> T) async -> T {
    await Task.detached(priority: .utility) { query(store) }.value
}
