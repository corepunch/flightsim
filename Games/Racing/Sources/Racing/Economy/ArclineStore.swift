import StoreKit
import UIKit

@MainActor
final class ArclineStore {
    static let shared = ArclineStore()

    enum Item: String, CaseIterable {
        case campaign, hosting = "lan-host", credits = "credits-5000"

        var id: String { "com.corepunch.arcline.free." + rawValue }
        var title: String {
            switch self {
            case .campaign: return "Full campaign"
            case .hosting: return "Host LAN races"
            case .credits: return "5,000 credits"
            }
        }
        var detail: String {
            switch self {
            case .campaign: return "Unlock the remaining 18 campaign races. The first six are free."
            case .hosting: return "Create races on your local network. Joining is free."
            case .credits: return "Spend credits on cars, parts and upgrades."
            }
        }
    }

    private var owned = Set<String>()
    private var updates: Task<Void, Never>?
    private var busy = false
    var campaign: Bool { owned.contains(Item.campaign.id) }
    var hosting: Bool { owned.contains(Item.hosting.id) }

    func start() {
        guard updates == nil else { return }
        updates = Task {
            for await result in Transaction.updates { await deliver(result) }
        }
        Task {
            await refresh()
            for await result in Transaction.unfinished { await deliver(result) }
        }
    }

    func refresh() async {
        var active = Set<String>()
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == Item.campaign.id || transaction.productID == Item.hosting.id {
                active.insert(transaction.productID)
            }
        }
        guard active != owned else { return }
        owned = active
        NotificationCenter.default.post(name: Profile.didChange, object: Profile.shared)
    }

    @discardableResult
    private func deliver(_ result: VerificationResult<Transaction>) async -> Bool {
        guard case .verified(let transaction) = result,
              let item = Item.allCases.first(where: { $0.id == transaction.productID }) else { return false }
        if item == .credits {
            if transaction.revocationDate == nil,
               !Profile.shared.deliverPurchasedCredits(5_000, transaction: String(transaction.id)) { return false }
        } else {
            await refresh()
        }
        await transaction.finish()
        return true
    }

    func show(_ item: Item, from presenter: UIViewController) {
        guard !busy, presenter.presentedViewController == nil else { return }
        busy = true
        Task {
            let product = (try? await Product.products(for: [item.id]))?.first
            guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else {
                busy = false
                return
            }
            let alert = UIAlertController(title: item.title, message: item.detail, preferredStyle: .alert)
            if let product, !owned.contains(item.id) {
                alert.addAction(UIAlertAction(title: product.displayPrice, style: .default) { _ in
                    Task {
                        defer { self.busy = false }
                        do {
                            switch try await product.purchase() {
                            case .success(let result):
                                if !(await self.deliver(result)) { self.notice("Couldn’t deliver this purchase. Try again later.", from: presenter) }
                            case .pending: self.notice("Purchase is pending approval.", from: presenter)
                            case .userCancelled: break
                            @unknown default: self.notice("Purchase unavailable.", from: presenter)
                            }
                        } catch { self.notice("Purchase unavailable. Try again later.", from: presenter) }
                    }
                })
            } else {
                alert.message = owned.contains(item.id) ? "Unlocked." : "This product is currently unavailable."
            }
            alert.addAction(UIAlertAction(title: "Restore purchases", style: .default) { _ in
                Task {
                    defer { self.busy = false }
                    do {
                        try await AppStore.sync()
                        await self.refresh()
                        self.notice("Permanent unlocks are up to date.", from: presenter)
                    } catch { self.notice("Couldn’t restore purchases.", from: presenter) }
                }
            })
            alert.addAction(UIAlertAction(title: "Close", style: .cancel) { _ in self.busy = false })
            presenter.present(alert, animated: true)
        }
    }

    private func notice(_ message: String, from presenter: UIViewController) {
        guard presenter.viewIfLoaded?.window != nil else { return }
        let alert = UIAlertController(title: "Arcline Shop", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        if let presented = presenter.presentedViewController {
            presented.dismiss(animated: true) { presenter.present(alert, animated: true) }
        } else {
            presenter.present(alert, animated: true)
        }
    }
}
