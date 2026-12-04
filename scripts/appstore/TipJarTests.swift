// Barbeat · Ichiro Ashihara (@IchiroA) · MIT License
// The tip jar against StoreKit's local testing (Barbeat.storekit, no App Store account needed).
// Runs inside the Debug App Store build (its own bundle ID; it stays idle under tests).
// Run with `./scripts/appstore-build.sh --test-tips`.
import XCTest
import AppKit
import StoreKit
import StoreKitTest
@testable import MenuBarEQ

@MainActor
final class TipJarTests: XCTestCase {
    private var session: SKTestSession!
    private let suite = "TipJarTests"
    private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }
    /// StoreKit on macOS 15.2+ wants the window a purchase belongs to (the app gets it from SwiftUI). Never shown.
    private lazy var window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 300), styleMask: [.titled],
                                       backing: .buffered, defer: true)

    override func setUp() async throws {
        let configuration = Bundle(for: TipJarTests.self).url(forResource: "Barbeat", withExtension: "storekit")!
        session = try SKTestSession(contentsOf: configuration)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws {
        session.clearTransactions()
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The product IDs in the code match the configuration, cheapest first, with the App Store's prices.
    func testLoadsTheThreeTips() async {
        let jar = TipJar(defaults: defaults)
        await jar.load()
        XCTAssertEqual(jar.state, .ready)
        XCTAssertEqual(jar.options.map(\.id), [TipProducts.small, TipProducts.medium, TipProducts.large])
        XCTAssertEqual(jar.options.map(\.name), ["Small Tip", "Medium Tip", "Large Tip"])
        XCTAssertEqual(jar.options.map(\.price), ["$1.99", "$4.99", "$9.99"])
    }

    /// A tip says thank you, is finished (nothing left in the queue), and can be given again.
    func testTipThanksFinishesAndCanRepeat() async {
        let jar = TipJar(defaults: defaults)
        await jar.load()
        await tip(jar, TipProducts.medium)
        XCTAssertEqual(jar.state, .thanked)
        XCTAssertEqual(jar.tipsGiven, 1)
        XCTAssertEqual(defaults.integer(forKey: "tips.count"), 1)
        let unfinished = await unfinishedCount()
        XCTAssertEqual(unfinished, 0, "consumable tips must be finished")

        await tip(jar, TipProducts.small)
        await tip(jar, TipProducts.small)
        XCTAssertEqual(jar.tipsGiven, 3)
        XCTAssertEqual(TipJar(defaults: defaults).tipsGiven, 3, "the count survives a relaunch")
    }

    /// Ask to Buy: the tip waits, then the listener started at launch thanks for it once it's approved.
    func testAskToBuyThanksAfterApproval() async throws {
        session.askToBuyEnabled = true
        let jar = TipJar(defaults: defaults)
        jar.start()
        await jar.load()
        await tip(jar, TipProducts.large)
        XCTAssertEqual(jar.state, .waiting)
        XCTAssertEqual(jar.tipsGiven, 0)

        let pending = try XCTUnwrap(session.allTransactions().first { $0.productIdentifier == TipProducts.large })
        try session.approveAskToBuyTransaction(identifier: pending.identifier)
        try await waitUntil { jar.tipsGiven == 1 }
        XCTAssertEqual(jar.state, .thanked)
        let unfinished = await unfinishedCount()
        XCTAssertEqual(unfinished, 0)
    }

    /// A tip bought outside Barbeat's own button (for example while it was closed) still gets thanked and finished.
    func testTipFromOutsideTheAppIsFinished() async throws {
        let jar = TipJar(defaults: defaults)
        jar.start()
        await jar.load()
        try await session.buyProduct(identifier: TipProducts.small)
        try await waitUntil { jar.tipsGiven == 1 }
        let unfinished = await unfinishedCount()
        XCTAssertEqual(unfinished, 0)
    }

    /// A failed payment says so and leaves the jar usable.
    func testFailedPurchaseSaysSo() async throws {
        let jar = TipJar(defaults: defaults)
        await jar.load()
        try await session.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .purchase)
        await tip(jar, TipProducts.small)
        guard case .failed(let message) = jar.state else { return XCTFail("expected a failure, got \(jar.state)") }
        XCTAssertTrue(message.hasPrefix("The tip didn't go through"))
        XCTAssertEqual(jar.tipsGiven, 0)

        try await session.setSimulatedError(nil, forAPI: .purchase)
        await tip(jar, TipProducts.small)
        XCTAssertEqual(jar.state, .thanked)
    }

    /// No products (offline, or not from the App Store): the jar says it's unavailable instead of showing nothing.
    func testUnavailableWhenProductsDontLoad() async throws {
        try await session.setSimulatedError(.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .loadProducts)
        let jar = TipJar(defaults: defaults)
        await jar.load()
        guard case .unavailable = jar.state else { return XCTFail("expected unavailable, got \(jar.state)") }
        XCTAssertTrue(jar.options.isEmpty)
        try await session.setSimulatedError(nil, forAPI: .loadProducts)
    }

    private func tip(_ jar: TipJar, _ id: String) async {
        await jar.buy(id) { [window] product in
            if #available(macOS 15.2, *) { return try await product.purchase(confirmIn: window) }
            return try await product.purchase()
        }
    }

    private func unfinishedCount() async -> Int {
        var count = 0
        for await _ in Transaction.unfinished { count += 1 }
        return count
    }

    private func waitUntil(seconds: Double = 5, _ done: () -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while !done() {
            if Date() > end { return XCTFail("timed out") }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
    }
}
