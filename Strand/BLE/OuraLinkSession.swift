import Foundation

/// Which ring link has already been brought up, and whether its auth handshake has started.
///
/// CoreBluetooth can report one physical link more than once. After an iOS state restoration the ring
/// comes back already connected, so `willRestoreState` runs the bring-up itself; the connect parked while
/// the radio was down is then replayed on `.poweredOn` and reports the same link again. Each report used
/// to run service discovery, each discovery enabled notifications, and each enable started an auth
/// handshake. Two interleaved handshakes make the ring reject the proof (status 1), which NOOP reads as a
/// ring it cannot pair with, so it drops the link and stops reconnecting until the user steps in.
///
/// Deliberately free of CoreBluetooth, like `PendingConnect`, so the rule can be tested without a radio.
struct OuraLinkSession: Equatable {
    /// What a "connected" report asks for.
    enum Report: Equatable {
        /// A link that has had no bring-up yet.
        case bringUp
        /// A repeat, before the handshake started: ask for the services again and keep the session. The
        /// restore runs before the radio is up, and a discovery asked for then is never answered.
        case rediscover
        /// A repeat, with the handshake already started: nothing to do.
        case ignore
    }

    private var linkID: UUID?
    private var handshakeStarted = false

    /// A link to `id` was reported up.
    mutating func begin(_ id: UUID) -> Report {
        guard linkID != id else { return handshakeStarted ? .ignore : .rediscover }
        linkID = id
        handshakeStarted = false
        return .bringUp
    }

    /// Notifications are live. True the first time on a link; false afterwards, so the handshake is
    /// started once per link.
    mutating func claimHandshake() -> Bool {
        guard !handshakeStarted else { return false }
        handshakeStarted = true
        return true
    }

    /// The link is gone (dropped, failed, torn down, or the radio went off): the next report is a new one.
    mutating func end() {
        linkID = nil
        handshakeStarted = false
    }
}
