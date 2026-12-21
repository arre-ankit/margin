import XCTest

@testable import MarginCapture

final class LockTests: XCTestCase {
	func testLocksOnlyAfterBeingAwayLongEnough() {
		let now = Date()
		XCTAssertFalse(Lock.expired(leftAt: nil, now: now))
		XCTAssertFalse(Lock.expired(leftAt: now.addingTimeInterval(-14 * 60), now: now))
		XCTAssertTrue(Lock.expired(leftAt: now.addingTimeInterval(-15 * 60), now: now))
	}
}
