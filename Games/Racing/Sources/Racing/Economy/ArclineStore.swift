import StoreKit
import UIKit

@MainActor
final class ArclineStore {
    static let shared = ArclineStore()

    private static let creditPack = "com.corepunch.arcline.credits_5000"
    private var updates: Task<Void, Never>?
    private var busy = false

    func start() {
        guard updates == nil else { return }
        updates = Task {
            for await result in Transaction.updates { await deliver(result) }
        }
    }

    @discardableResult
    private func deliver(_ result: VerificationResult<Transaction>) async -> Bool {
        guard case .verified(let transaction) = result,
              transaction.productID == Self.creditPack else { return false }
        if transaction.revocationDate == nil,
           !Profile.shared.deliverPurchasedCredits(5_000, transaction: String(transaction.id)) { return false }
        await transaction.finish()
        return true
    }

    func buyCredits(from presenter: UIViewController) async {
        guard !busy, presenter.viewIfLoaded?.window != nil,
              presenter.presentedViewController == nil else { return }
        busy = true
        defer { busy = false }

        do {
            let product = try await Product.products(for: [Self.creditPack]).first
            guard presenter.viewIfLoaded?.window != nil,
                  presenter.presentedViewController == nil else { return }
            guard let product else {
                notice("This product is currently unavailable.", from: presenter)
                return
            }

            switch try await product.purchase() {
            case .success(let result):
                if !(await deliver(result)) { notice("Couldn’t deliver this purchase. Try again later.", from: presenter) }
            case .pending:
                notice("Purchase is pending approval.", from: presenter)
            case .userCancelled:
                break
            @unknown default:
                notice("Purchase unavailable.", from: presenter)
            }
        } catch {
            notice("Purchase unavailable. Try again later.", from: presenter)
        }
    }

    private func notice(_ message: String, from presenter: UIViewController) {
        guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else { return }
        let alert = UIAlertController(title: "Arcline Shop", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        presenter.present(alert, animated: true)
    }
}
