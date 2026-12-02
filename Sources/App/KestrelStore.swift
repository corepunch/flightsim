import Foundation
import StoreKit
import UIKit

private final class KestrelStore {
    static let shared = KestrelStore()
    static let campaign = "com.corepunch.spacefight.free.campaign"
    static let hosting = "com.corepunch.spacefight.free.lan_host"
    static let creditPack = "com.corepunch.spacefight.free.credits_5000"
    static let products = [campaign, hosting, creditPack]

    struct Wallet: Codable {
        var credits = 600
        var purchased = Set<Int>()
        var rewardedMissions = Set<String>()
        var transactions = Set<UInt64>()
        var ship = 0
        var upgrades = 0
    }

    private static let walletURL = URL.applicationSupportDirectory.appending(path: "KestrelFrontier/hangar.json")
    private var wallet = (try? JSONDecoder().decode(Wallet.self, from: Data(contentsOf: walletURL))) ?? Wallet()

    @MainActor
    private func save(_ updated: Wallet) -> Bool {
        do {
            try FileManager.default.createDirectory(at: Self.walletURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(updated).write(to: Self.walletURL, options: .atomic)
            lock.lock()
            wallet = updated
            lock.unlock()
            NotificationCenter.default.post(name: .kestrelStoreChanged, object: self)
            return true
        } catch {
            NSLog("Kestrel hangar write failed: %@", error.localizedDescription)
            return false
        }
    }

    func equipped() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return wallet.ship | (wallet.upgrades << 8)
    }

    @MainActor
    func reward(_ mission: String, stars: Int) -> Int {
        guard !wallet.rewardedMissions.contains(mission), stars > 0 else { return 0 }
        var updated = wallet
        updated.rewardedMissions.insert(mission)
        let credits = 450 + 150 * min(stars, 3)
        updated.credits += credits
        return save(updated) ? credits : 0
    }

    @MainActor
    func deliver(_ transaction: Transaction) async -> Bool {
        if transaction.productID == Self.creditPack {
            if transaction.revocationDate == nil && !wallet.transactions.contains(transaction.id) {
                var updated = wallet
                updated.transactions.insert(transaction.id)
                updated.credits += 5_000
                guard save(updated) else { return false }
            }
        } else {
            await refresh()
        }
        await transaction.finish()
        return true
    }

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
    func start() {
        guard updates == nil else { return }
        updates = Task {
            for await result in Transaction.updates {
                guard case .verified(let transaction) = result,
                      Self.products.contains(transaction.productID) else { continue }
                _ = await deliver(transaction)
            }
        }
        Task {
            await refresh()
            for await result in Transaction.unfinished {
                guard case .verified(let transaction) = result,
                      Self.products.contains(transaction.productID) else { continue }
                _ = await deliver(transaction)
            }
        }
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
        NotificationCenter.default.post(name: .kestrelStoreChanged, object: self)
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
                            if !(await self.deliver(transaction)) { self.notice(labels[0], labels[4], labels[3], on: presenter) }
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
        if productID != Self.creditPack {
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
        }
        alert.addAction(UIAlertAction(title: labels[3], style: .cancel) { _ in self.busy = false })
        presenter.present(alert, animated: true)
    }

    struct Equipment {
        var id: Int
        var ship: Int?
        var upgrade: Int
        var price: Int
    }

    static let equipment = [
        Equipment(id: 0, ship: 0, upgrade: 0, price: 0),
        Equipment(id: 1, ship: 1, upgrade: 0, price: 1_800),
        Equipment(id: 2, ship: 2, upgrade: 0, price: 2_800),
        Equipment(id: 3, ship: nil, upgrade: 1, price: 1_200),
        Equipment(id: 4, ship: nil, upgrade: 2, price: 1_300),
        Equipment(id: 5, ship: nil, upgrade: 4, price: 1_400),
        Equipment(id: 6, ship: nil, upgrade: 8, price: 900),
        Equipment(id: 7, ship: nil, upgrade: 16, price: 1_600),
    ]

    @MainActor var balance: Int { wallet.credits }
    @MainActor func owns(_ item: Equipment) -> Bool { item.price == 0 || wallet.purchased.contains(item.id) }
    @MainActor func fitted(_ item: Equipment) -> Bool {
        if let ship = item.ship { return wallet.ship == ship }
        return wallet.upgrades & item.upgrade != 0
    }

    @MainActor
    func fit(_ item: Equipment) -> Bool {
        var updated = wallet
        if !owns(item) {
            guard item.price <= updated.credits else { return false }
            updated.credits -= item.price
            updated.purchased.insert(item.id)
        }
        if let ship = item.ship { updated.ship = ship }
        else { updated.upgrades ^= item.upgrade }
        return save(updated)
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
    @objc public static func equipped() -> Int { KestrelStore.shared.equipped() }

    @MainActor @objc(recordMission:stars:)
    public static func recordMission(_ mission: String, stars: Int) -> Int {
        KestrelStore.shared.reward(mission, stars: stars)
    }

    @objc(showHangarFrom:labels:purchaseLabels:)
    public static func showHangar(from presenter: UIViewController, labels: [String], purchaseLabels: [[String]]) {
        Task { @MainActor in
            guard presenter.viewIfLoaded?.window != nil, presenter.presentedViewController == nil else { return }
            let hangar = KestrelHangar(labels: labels, purchaseLabels: purchaseLabels)
            let navigation = UINavigationController(rootViewController: hangar)
            navigation.overrideUserInterfaceStyle = .dark
            navigation.modalPresentationStyle = .formSheet
            presenter.present(navigation, animated: true)
        }
    }

    @objc public static func start() { Task { @MainActor in KestrelStore.shared.start() } }
    @objc public static func refresh() { Task { @MainActor in await KestrelStore.shared.refresh() } }
    @objc public static func ownsCampaign() -> Bool { KestrelStore.shared.owns(KestrelStore.campaign) }
    @objc public static func ownsHosting() -> Bool { KestrelStore.shared.owns(KestrelStore.hosting) }

    @objc(offerCampaignFrom:labels:)
    public static func offerCampaign(from presenter: UIViewController, labels: [String]) {
        Task { @MainActor in await KestrelStore.shared.offer(KestrelStore.campaign, from: presenter, labels: labels) }
    }

    @objc(offerHostingFrom:labels:)
    public static func offerHosting(from presenter: UIViewController, labels: [String]) {
        Task { @MainActor in await KestrelStore.shared.offer(KestrelStore.hosting, from: presenter, labels: labels) }
    }
}

@MainActor
private final class KestrelHangar: UITableViewController {
    private let store = KestrelStore.shared
    private let labels: [String]
    private let purchaseLabels: [[String]]
    private let products = [KestrelStore.creditPack, KestrelStore.campaign, KestrelStore.hosting]

    init(labels: [String], purchaseLabels: [[String]]) {
        self.labels = labels
        self.purchaseLabels = purchaseLabels
        super.init(style: .insetGrouped)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: labels[1], style: .done, target: self, action: #selector(close))
        reload()
        NotificationCenter.default.addObserver(self, selector: #selector(reload), name: .kestrelStoreChanged, object: nil)
    }

    @objc private func close() { dismiss(animated: true) }

    @objc private func reload() {
        title = labels[0] + "  ·  " + store.balance.formatted() + " " + labels[2]
        tableView.reloadData()
    }

    override func numberOfSections(in tableView: UITableView) -> Int { 2 }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? KestrelStore.equipment.count : products.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        labels[3 + section]
    }

    override func tableView(_ tableView: UITableView, cellForRowAt path: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.detailTextLabel?.numberOfLines = 0
        if path.section == 0 {
            let item = KestrelStore.equipment[path.row]
            let status = store.fitted(item) ? labels[5] : store.owns(item) ? labels[6]
                : item.price.formatted() + " " + labels[2]
            cell.textLabel?.text = labels[8 + path.row * 2] + "  ·  " + status
            cell.detailTextLabel?.text = labels[9 + path.row * 2]
            cell.accessoryType = store.fitted(item) ? .checkmark : .none
        } else {
            cell.textLabel?.text = purchaseLabels[path.row][0]
            cell.detailTextLabel?.text = purchaseLabels[path.row][1]
            cell.accessoryType = store.owns(products[path.row]) ? .checkmark : .disclosureIndicator
        }
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt path: IndexPath) {
        tableView.deselectRow(at: path, animated: true)
        if path.section == 1 {
            Task { await store.offer(products[path.row], from: self, labels: purchaseLabels[path.row]) }
            return
        }
        let item = KestrelStore.equipment[path.row]
        if store.owns(item) {
            _ = store.fit(item)
            return
        }
        let alert = UIAlertController(title: labels[8 + path.row * 2], message: labels[9 + path.row * 2], preferredStyle: .alert)
        if item.price <= store.balance {
            alert.addAction(UIAlertAction(title: item.price.formatted() + " " + labels[2], style: .default) { _ in
                _ = self.store.fit(item)
            })
        } else {
            alert.message = labels[7]
        }
        alert.addAction(UIAlertAction(title: labels[1], style: .cancel))
        present(alert, animated: true)
    }
}

private extension Notification.Name {
    static let kestrelStoreChanged = Notification.Name("KestrelStoreChanged")
}
