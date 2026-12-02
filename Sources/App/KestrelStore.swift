import Foundation
import StoreKit
import UIKit

private final class KestrelStore {
    static let shared = KestrelStore()
    static let creditPack = "com.corepunch.spacefight.credits_5000"
    static let creditPackAmount = 5_000

    @MainActor private var creditDelivery: ((Int, UInt64) -> Bool)?

    @MainActor
    private func deliver(_ result: VerificationResult<Transaction>) async -> Bool {
        guard case .verified(let transaction) = result,
              transaction.productID == Self.creditPack else { return false }
        if transaction.revocationDate == nil {
            guard creditDelivery?(Self.creditPackAmount, transaction.id) == true else { return false }
        }
        await transaction.finish()
        return true
    }

    private var updates: Task<Void, Never>?
    private var busy = false

    @MainActor
    func start(deliverCredits: @escaping (Int, UInt64) -> Bool) {
        guard updates == nil else { return }
        creditDelivery = deliverCredits
        updates = Task {
            for await result in Transaction.updates { _ = await deliver(result) }
        }
    }

    @MainActor
    func buyCredits(from presenter: UIViewController) async -> Int {
        guard !busy, presenter.viewIfLoaded?.window != nil,
              presenter.presentedViewController == nil else { return 0 }
        busy = true
        defer { busy = false }

        do {
            let product = try await Product.products(for: [Self.creditPack]).first
            guard presenter.viewIfLoaded?.window != nil,
                  presenter.presentedViewController == nil else { return 0 }
            guard let product else { return 2 }
            switch try await product.purchase() {
            case .success(let result): return await deliver(result) ? 0 : 2
            case .pending: return 1
            case .userCancelled: return 0
            @unknown default: return 2
            }
        } catch {
            return 2
        }
    }

}

@objc(KestrelPurchases)
public final class KestrelPurchases: NSObject {
    @objc(buyCreditsFrom:completion:)
    public static func buyCredits(from presenter: UIViewController, completion: @escaping (Int) -> Void) {
        Task { @MainActor in completion(await KestrelStore.shared.buyCredits(from: presenter)) }
    }

    @objc(creditPriceWithCompletion:)
    public static func creditPrice(completion: @escaping (String?) -> Void) {
        Task { @MainActor in
            let products = try? await Product.products(for: [KestrelStore.creditPack])
            completion(products?.first?.displayPrice)
        }
    }

    @objc(startWithCreditDelivery:)
    public static func start(creditDelivery: @escaping (Int, UInt64) -> Bool) {
        Task { @MainActor in KestrelStore.shared.start(deliverCredits: creditDelivery) }
    }
}
