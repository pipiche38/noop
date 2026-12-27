import XCTest
@testable import Strand

/// One ring link gets one bring-up and one auth handshake, however often CoreBluetooth reports it.
///
/// The reported shape, from an iPhone log: `willRestoreState` resumed a ring that was still connected,
/// the parked connect was replayed on `.poweredOn`, and the ring received two `get_nonce` and two proofs.
/// It answered status 1 and NOOP stopped reconnecting. What this cannot prove is the hardware half: a
/// background relaunch followed by a single handshake.
final class OuraLinkSessionTests: XCTestCase {
    private let ring = UUID()

    /// The restore's discovery can be lost, so a repeat before auth must ask again, not be swallowed: a
    /// swallowed one leaves the ring connected and silent.
    func testARepeatedReportBeforeAuthAsksForTheServicesAgain() {
        var session = OuraLinkSession()
        XCTAssertEqual(session.begin(ring), .bringUp)
        XCTAssertEqual(session.begin(ring), .rediscover)
        XCTAssertEqual(session.begin(ring), .rediscover)
    }

    func testARepeatedReportAfterAuthStartedIsIgnored() {
        var session = OuraLinkSession()
        _ = session.begin(ring)
        _ = session.claimHandshake()
        XCTAssertEqual(session.begin(ring), .ignore)
    }

    func testTheHandshakeStartsOncePerLink() {
        var session = OuraLinkSession()
        _ = session.begin(ring)
        XCTAssertTrue(session.claimHandshake())
        XCTAssertFalse(session.claimHandshake())
    }

    /// A repeat report that lands after the handshake started must not re-open it.
    func testARepeatedReportDoesNotReopenTheHandshake() {
        var session = OuraLinkSession()
        _ = session.begin(ring)
        _ = session.claimHandshake()
        _ = session.begin(ring)
        XCTAssertFalse(session.claimHandshake())
    }

    /// The other way to break this: a latch that survives the drop would leave the ring unreachable.
    func testAReconnectAfterADropIsBroughtUpAndAuthenticatesAgain() {
        var session = OuraLinkSession()
        _ = session.begin(ring)
        _ = session.claimHandshake()
        session.end()
        XCTAssertEqual(session.begin(ring), .bringUp)
        XCTAssertTrue(session.claimHandshake())
    }

    func testADifferentRingIsANewLink() {
        var session = OuraLinkSession()
        _ = session.begin(ring)
        _ = session.claimHandshake()
        XCTAssertEqual(session.begin(UUID()), .bringUp)
        XCTAssertTrue(session.claimHandshake())
    }
}
