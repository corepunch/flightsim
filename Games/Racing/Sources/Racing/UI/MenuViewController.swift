import UIKit
import SceneKit

/// Home: your cars on their podiums, the wallet, and the way into everything else.
final class MenuViewController: ScreenController {

    private let profile = Profile.shared
    private let showroom = ShowroomView(showsStudio: false)
    private let badge = ClassBadge()
    private let carName = UI.label("", UI.font(26, .black))
    private let carLine = UI.caps("", 10, UI.cyan)
    private let dots = PageDots()
    private let stats = StatBars(compact: true)
    /// What the showroom is showing, to rebuild only when the garage changed.
    private var shown: [OwnedCar] = []
    private var didAutostart = false

    override func viewDidLoad() {
        super.viewDidLoad()
        buildLayout()
        NotificationCenter.default.addObserver(self, selector: #selector(profileChanged), name: Profile.didChange, object: nil)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        showroom.isPlaying = true
        refreshCars()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        showroom.isPlaying = false
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        autostartIfAsked()
    }

    // MARK: - Layout

    private func buildLayout() {
        let backdrop = UIImageView(image: UIImage(named: "PitLane"))
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backdrop.contentMode = .scaleAspectFill
        backdrop.clipsToBounds = true
        view.addSubview(backdrop)

        let nameRow = UI.stack([badge, carName], axis: .horizontal, spacing: 10, alignment: .center)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        let info = UI.stack([carLine, nameRow, stats], spacing: 6)
        info.setCustomSpacing(14, after: nameRow)

        info.backgroundColor = UI.panel
        info.layer.cornerRadius = 10
        info.isLayoutMarginsRelativeArrangement = true
        info.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 6, leading: 14, bottom: 6, trailing: 14)
        let preview = UI.stack([showroom, dots, info], spacing: 4)
        carName.adjustsFontSizeToFitWidth = true
        carName.minimumScaleFactor = 0.65

        showroom.onIndexChange = { [weak self] i in self?.showInfo(i, animated: true) }
        showroom.onSettle = { [weak self] i in
            guard let self, self.shown.indices.contains(i) else { return }
            self.profile.select(self.shown[i].id)
        }

        show("home", values: ["destinations": Self.destinations, "selected": 0], views: ["showroom": preview])
    }

    /// The ways out of the home screen; racing is the highlighted one.
    private static let destinations = [
        ScreenMenuItem(id: "race", title: "RACE"), ScreenMenuItem(id: "garage", title: "GARAGE"),
        ScreenMenuItem(id: "shop", title: "SHOP"), ScreenMenuItem(id: "online", title: "ONLINE"),
    ]

    override func screen(_ screen: ScreenTreeView, perform action: String) {
        if action == "settings" { present(SettingsViewController(), animated: true) }
    }

    override func screen(_ screen: ScreenTreeView, choose index: Int, of id: String) {
        let next: UIViewController
        switch Self.destinations[index].id {
        case "race": next = EventsViewController()
        case "garage": next = TuneViewController()
        case "shop": next = DealerViewController()
        default: next = OnlineViewController()
        }
        navigationController?.pushViewController(next, animated: true)
    }

    // MARK: - Content

    @objc private func profileChanged() {
        guard viewIfLoaded?.window != nil else { return }
        refreshCars()
    }

    private func refreshCars() {
        let cars = profile.cars
        if cars != shown {
            let sameSet = cars.map(\.id) == shown.map(\.id)
            if sameSet {
                for (i, car) in cars.enumerated() where car != shown[i] { showroom.update(car.design, at: i) }
            } else {
                showroom.setCars(cars.map(\.design), selected: profile.selectedIndex)
            }
            shown = cars
        }
        if showroom.index != profile.selectedIndex { showroom.scroll(to: profile.selectedIndex, animated: false) }
        showInfo(showroom.index, animated: false)
        screen?.values["record"] = "\(profile.wins) WINS  ·  \(profile.races) RACES"
    }

    private func showInfo(_ i: Int, animated: Bool) {
        guard shown.indices.contains(i) else { return }
        let car = shown[i]
        let design = car.design
        carName.text = design.name
        var line = design.className
        let upgrades = car.loadout.upgrades.reduce(0, +)
        if upgrades > 0 { line += "  ·  +\(upgrades) UPGRADES" }
        carLine.attributedText = NSAttributedString(string: line, attributes: [.kern: 1.4])
        carLine.textColor = UI.color(design.glow)
        badge.set(design.spec)
        stats.set(design.spec.ratings, tint: UI.color(design.primary), animated: animated)
        dots.set(count: shown.count, current: i)
        dots.isHidden = shown.count < 2
    }

    // MARK: - Debug launch

    /// `-autostart YES` goes straight into a race; `-track`, `-car`, `-seed`, `-laps`, `-driver`,
    /// `-autoDrive` refine it. `-mpHost YES` / `-mpJoin <ip>` open the online lobby directly.
    /// `-screen race|garage|workshop|shop|online|settings` opens that menu screen.
    private func autostartIfAsked() {
        let defaults = UserDefaults.standard
        guard !didAutostart else { return }
        didAutostart = true
        // `-grant <credits>`: testing money.
        if defaults.integer(forKey: "grant") > 0 { profile.earn(defaults.integer(forKey: "grant")) }
        switch defaults.string(forKey: "screen") {
        case "race": navigationController?.pushViewController(EventsViewController(), animated: false)
        case "garage", "workshop": navigationController?.pushViewController(TuneViewController(), animated: false)
        case "shop": navigationController?.pushViewController(DealerViewController(), animated: false)
        case "online": navigationController?.pushViewController(OnlineViewController(), animated: false)
        case "settings": present(SettingsViewController(), animated: false)
        default: break
        }
        if defaults.bool(forKey: "mpHost") || defaults.string(forKey: "mpJoin") != nil {
            navigationController?.pushViewController(OnlineViewController(), animated: false)
            return
        }
        guard defaults.bool(forKey: "autostart"), let window = view.window else { return }
        let tracks = TrackLibrary.all
        var definition = tracks[min(max(defaults.integer(forKey: "track"), 0), tracks.count - 1)]
        if defaults.integer(forKey: "seed") > 0 { definition = TrackLibrary.generated(seed: UInt64(defaults.integer(forKey: "seed"))) }
        var config = RaceConfig(definition: definition, carIndex: defaults.integer(forKey: "car"))
        config.assist = profile.assist
        if defaults.integer(forKey: "laps") > 0 { config.laps = defaults.integer(forKey: "laps") }
        let game = GameViewController(config: config)
        game.autoDrive = defaults.bool(forKey: "autoDrive")
        game.debugDriver = defaults.string(forKey: "driver").flatMap(GameScene.DebugDriver.init(rawValue:))
        game.start(in: window)
    }
}
