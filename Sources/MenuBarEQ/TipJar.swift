// Barbeat · Ichiro Ashihara (@IchiroA) · MIT License
#if APP_STORE
import Foundation
import StoreKit

/// The tip jar's in-app purchases, in one place. Create each one in App Store Connect as a Consumable with exactly
/// this product ID (scripts/appstore/Barbeat.storekit has the same IDs for StoreKit's local testing).
enum TipProducts {
    static let small = "com.ia.MenuBarEQ.tip.small"
    static let medium = "com.ia.MenuBarEQ.tip.medium"
    static let large = "com.ia.MenuBarEQ.tip.large"
    static let all = [small, medium, large]

    static func symbol(for id: String) -> String {
        switch id {
        case small: return "cup.and.saucer.fill"
        case medium: return "birthday.cake.fill"
        default: return "party.popper.fill"
        }
    }
}

/// The Mac App Store build's tip jar (StoreKit 2 consumables). A tip doesn't unlock anything: it says thank you.
/// Started at launch so a tip that went through while Barbeat was closed (or waited for Ask to Buy) still gets finished.
@MainActor
final class TipJar: ObservableObject {
    static let shared = TipJar()

    /// One tip button: the App Store's name and price for a product.
    struct Option: Identifiable, Equatable {
        let id: String
        let name: String
        let price: String
        var symbol: String { TipProducts.symbol(for: id) }
    }

    enum State: Equatable {
        case loading
        case ready
        /// The App Store didn't hand out the products (offline, or a build that isn't from the App Store).
        case unavailable(String)
        case buying(String)
        /// Waiting for someone to approve it (Ask to Buy) or for the payment to clear.
        case waiting
        case thanked
        case failed(String)
    }

    @Published private(set) var options: [Option] = []
    @Published private(set) var state = State.loading
    /// Tips left on this Mac, for the thank-you line.
    @Published private(set) var tipsGiven: Int

    var isBusy: Bool {
        if case .buying = state { return true }
        return state == .loading
    }

    private let defaults: UserDefaults
    private var products: [String: Product] = [:]
    private var listener: Task<Void, Never>?
    private var loading = false
    /// Transactions already counted, so one that arrives twice (purchase result and updates) is thanked once.
    private var counted = Set<UInt64>()
    private static let countKey = "tips.count"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        tipsGiven = defaults.integer(forKey: Self.countKey)
        // `--tipjar-preview` shows made-up prices without asking the App Store (for offscreen snapshots).
        if CommandLine.arguments.contains("--tipjar-preview") {
            options = [Option(id: TipProducts.small, name: "Small Tip", price: "$1.99"),
                       Option(id: TipProducts.medium, name: "Medium Tip", price: "$4.99"),
                       Option(id: TipProducts.large, name: "Large Tip", price: "$9.99")]
            state = .ready
        }
    }

    /// Listens for tips that complete outside a purchase call, and finishes any left over from last time.
    func start() {
        guard listener == nil else { return }
        listener = Task { [weak self] in
            for await result in Transaction.updates { await self?.finish(result) }
        }
        Task { [weak self] in
            for await result in Transaction.unfinished { await self?.finish(result) }
        }
    }

    func loadIfNeeded() async {
        guard options.isEmpty else { return }
        await load()
    }

    func load() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        state = .loading
        do {
            let found = try await Product.products(for: TipProducts.all)
            products = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            options = found.sorted { $0.price < $1.price }
                .map { Option(id: $0.id, name: $0.displayName, price: $0.displayPrice) }
            state = options.isEmpty ? .unavailable("The tip jar isn't available right now.") : .ready
        } catch {
            state = .unavailable("The tip jar couldn't reach the App Store. Check your internet connection and try again.")
        }
    }

    /// Buys one tip. `purchase` is SwiftUI's purchase action in the app (it knows which window the App Store's sheet
    /// belongs to); the tests pass `Product.purchase(confirmIn:)` with a window of their own.
    func buy(_ id: String, purchase: (Product) async throws -> Product.PurchaseResult) async {
        guard let product = products[id], !isBusy else { return }
        state = .buying(id)
        do {
            switch try await purchase(product) {
            case .success(let result):
                await finish(result)
                if case .buying = state { state = .ready }
            case .pending:
                state = .waiting
            case .userCancelled:
                state = .ready
            @unknown default:
                state = .ready
            }
        } catch StoreKitError.userCancelled {
            state = .ready
        } catch {
            state = .failed("The tip didn't go through: \(error.localizedDescription)")
        }
    }

    /// Thanks for a verified tip, then finishes it (a consumable has nothing to keep).
    private func finish(_ result: VerificationResult<Transaction>) async {
        switch result {
        case .verified(let transaction):
            if TipProducts.all.contains(transaction.productID), transaction.revocationDate == nil,
               counted.insert(transaction.id).inserted {
                tipsGiven += 1
                defaults.set(tipsGiven, forKey: Self.countKey)
                state = .thanked
            }
            await transaction.finish()
        case .unverified(let transaction, _):
            // Not signed by the App Store: nothing to thank for, but don't leave it in the queue.
            await transaction.finish()
        }
    }
}
#endif
