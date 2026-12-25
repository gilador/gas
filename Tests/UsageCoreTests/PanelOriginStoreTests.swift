import XCTest
import Foundation
@testable import UsageCore

final class PanelOriginStoreTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private var store: PanelOriginStore!

    override func setUp() {
        super.setUp()
        suite = "PanelOriginStoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        store = PanelOriginStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testASavedPointIsReadBack() {
        XCTAssertNil(store.saved)
        store.save(CGPoint(x: 120, y: -40))
        XCTAssertEqual(store.saved, CGPoint(x: 120, y: -40))
    }

    func testOneKeyAloneIsNotAPosition() {
        defaults.set(120.0, forKey: PanelOriginStore.xKey)
        XCTAssertNil(store.saved)
    }

    func testSavingTheSamePointAgainPostsNoChange() {
        store.save(CGPoint(x: 120, y: 40))
        let posts = PostCounter()
        let observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: nil) { _ in posts.count += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        store.save(CGPoint(x: 120, y: 40))
        XCTAssertEqual(posts.count, 0)
    }

    func testSavingAnotherPointUpdatesTheStoredValue() {
        store.save(CGPoint(x: 120, y: 40))
        store.save(CGPoint(x: 120, y: 90))
        XCTAssertEqual(defaults.double(forKey: PanelOriginStore.xKey), 120)
        XCTAssertEqual(defaults.double(forKey: PanelOriginStore.yKey), 90)
    }
}

private final class PostCounter: @unchecked Sendable {
    var count = 0
}
