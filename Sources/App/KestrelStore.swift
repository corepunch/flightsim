import Foundation
import StoreKit
import UIKit

private final class KestrelStore {
    static let shared = KestrelStore()
    static let products = ["com.corepunch.spacefight.campaign", "com.corepunch.spacefight.lan-host"]

    private let lock = NSLock()
    private var owned = Set<String>()
    private var legacy = false
    private var updates: Task<Void, Never>?
    private var busy = false

    func owns(_ product: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return legacy || owned.contains(product)
    }

    private func replaceEntitlements(_ products: Set<String>, legacy: Bool?) {
        lock.lock()
        owned = products
        if let legacy { self.legacy = legacy }
        lock.unlock()
    }

    @MainActor
    func start() {
        guard updates == nil else { return }
        updates = Task {
            for await result in Transaction.updates {
                guard case .verified(let transaction) = result,
                      Self.products.contains(transaction.productID) else { continue }
                await refresh()
                await transaction.finish()
            }
        }
        Task {
            await refresh()
            for await result in Transaction.unfinished {
                guard case .verified(let transaction) = result,
                      Self.products.contains(transaction.productID) else { continue }
                await refresh()
                await transaction.finish()
            }
        }
    }

    @MainActor
    func refresh() async {
        var previousOwner: Bool?
        if case .verified(let app) = try? await AppTransaction.shared {
            // iOS reports the original CFBundleVersion. Local and sandbox receipts use 1.0.
            previousOwner = app.environment == .production &&
                app.originalAppVersion.compare("65", options: .numeric) == .orderedAscending
        }
        var active = Set<String>()
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result, Self.products.contains(transaction.productID) {
                active.insert(transaction.productID)
            }
        }
        replaceEntitlements(active, legacy: previousOwner)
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
