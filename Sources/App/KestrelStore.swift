import Foundation
import StoreKit
import UIKit

private final class KestrelStore {
    static let shared = KestrelStore()
    static let products = ["com.corepunch.spacefight.free.campaign", "com.corepunch.spacefight.free.lan-host"]

    static let creditPack = "com.corepunch.spacefight.credits_5000"
    static let creditPackAmount = 5_000

    @MainActor private var creditDelivery: ((Int, UInt64) -> Bool)?
    private let lock = NSLock()
    private var owned = Set<String>()
    private var updates: Task<Void, Never>?
    private var busy = false

    func owns(_ product: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return owned.contains(product)
    }

    private func replaceEntitlements(_ products: Set<String>) {
        lock.lock()
        owned = products
        lock.unlock()
    }

    @MainActor
    func start(deliverCredits: ((Int, UInt64) -> Bool)? = nil) {
        guard updates == nil else { return }
        creditDelivery = deliverCredits
        updates = Task {
            for await result in Transaction.updates {
                await update(result)
            }
        }
        Task {
            await refresh()
            for await result in Transaction.unfinished {
                await update(result)
            }
        }
    }

    @MainActor
    private func update(_ result: VerificationResult<Transaction>) async {
        guard case .verified(let transaction) = result else { return }
        if Self.products.contains(transaction.productID) {
            await refresh()
            await transaction.finish()
        } else if creditDelivery != nil {
            _ = await deliver(result)
        }
    }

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

    @MainActor
    func refresh() async {
        var active = Set<String>()
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, Self.products.contains(transaction.productID) {
                active.insert(transaction.productID)
            }
        }
        replaceEntitlements(active)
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

    @MainActor
    func offer(_ productID: String, from presenter: UIViewController, labels: [String]) async {
        guard !busy, presenter.viewIfLoaded?.window != nil,
              presenter.presentedViewController == nil else { return }
        busy = true
        await refresh()
        guard !owns(productID), presenter.viewIfLoaded?.window != nil,
              presenter.presentedViewController == nil else { busy = false; return }

        let product = (try? await Product.products(for: [productID]))?.first
        guard presenter.viewIfLoaded?.window != nil,
              presenter.presentedViewController == nil else { busy = false; return }
        let alert = UIAlertController(title: labels[0], message: labels[1], preferredStyle: .alert)
        if let product {
            alert.addAction(UIAlertAction(title: product.displayPrice, style: .default) { _ in
                Task {
                    defer { self.busy = false }
                    do {
                        switch try await product.purchase() {
                        case .success(.verified(let transaction)):
                            await self.refresh()
                            await transaction.finish()
                        case .pending:
                            self.notice(labels[0], labels[5], labels[3], on: presenter)
                        case .userCancelled:
                            break
                        default:
                            self.notice(labels[0], labels[4], labels[3], on: presenter)
                        }
                    } catch {
                        self.notice(labels[0], labels[4], labels[3], on: presenter)
                    }
                }
            })
        } else {
            alert.message = labels[4]
        }
        alert.addAction(UIAlertAction(title: labels[2], style: .default) { _ in
            Task {
                defer { self.busy = false }
                do {
                    try await AppStore.sync()
                    await self.refresh()
                    self.notice(labels[0], labels[self.owns(productID) ? 6 : 7], labels[3], on: presenter)
                } catch {
                    self.notice(labels[0], labels[4], labels[3], on: presenter)
                }
            }
        })
        alert.addAction(UIAlertAction(title: labels[3], style: .cancel) { _ in self.busy = false })
        presenter.present(alert, animated: true)
    }

    @MainActor
    private func notice(_ title: String, _ message: String, _ close: String, on presenter: UIViewController) {
        guard presenter.viewIfLoaded?.window != nil else { return }
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: close, style: .cancel))
        if let previous = presenter.presentedViewController {
            previous.dismiss(animated: true) { presenter.present(alert, animated: true) }
        } else {
            presenter.present(alert, animated: true)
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

    @objc public static func start() { Task { @MainActor in KestrelStore.shared.start() } }
    @objc public static func refresh() { Task { @MainActor in await KestrelStore.shared.refresh() } }
    @objc public static func ownsCampaign() -> Bool { KestrelStore.shared.owns(KestrelStore.products[0]) }
    @objc public static func ownsHosting() -> Bool { KestrelStore.shared.owns(KestrelStore.products[1]) }

    @objc(offerCampaignFrom:labels:)
    public static func offerCampaign(from presenter: UIViewController, labels: [String]) {
        Task { @MainActor in await KestrelStore.shared.offer(KestrelStore.products[0], from: presenter, labels: labels) }
    }

    @objc(offerHostingFrom:labels:)
    public static func offerHosting(from presenter: UIViewController, labels: [String]) {
        Task { @MainActor in await KestrelStore.shared.offer(KestrelStore.products[1], from: presenter, labels: labels) }
    }
}
