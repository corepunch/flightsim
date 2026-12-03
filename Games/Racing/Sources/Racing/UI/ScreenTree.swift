import ScreenTree
import UIKit

// Arcline's side of the screen layout language in ScreenTree.h: the skin, the
// loader for UI/screens/<name>.json, and the view that draws a solved tree
// with UIKit. The flight games draw the same trees with SpriteKit.

// MARK: - Skin

/// How the controls look: UI/skin.json names the style, the colours and the symbol for each icon.
enum Skin {
    private static let json: [String: Any] = {
        guard let url = Bundle.main.url(forResource: "skin", withExtension: "json", subdirectory: "UI"),
              let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            NSLog("Skin: UI/skin.json is missing or unreadable")
            return [:]
        }
        return root
    }()

    static let style: ScreenSkinStyle = {
        let named = ScreenSkinStyleNamed(json["style"] as? String ?? "neon")
        return named < 0 ? ScreenSkinNeon : ScreenSkinStyle(rawValue: UInt32(named))
    }()

    static let cornerRadius = CGFloat(((json["metrics"] as? [String: Any])?["cornerRadius"] as? NSNumber)?.doubleValue ?? 10)

    /// A missing colour draws magenta, so it is easy to spot.
    static func color(_ name: String) -> UIColor {
        guard let c = (json["colors"] as? [String: Any])?[name] as? [NSNumber], c.count >= 3 else {
            NSLog("Skin: no colors.%@ in UI/skin.json", name)
            return UIColor(red: 1, green: 0, blue: 1, alpha: 1)
        }
        return UIColor(red: CGFloat(c[0].doubleValue), green: CGFloat(c[1].doubleValue), blue: CGFloat(c[2].doubleValue), alpha: 1)
    }

    /// The system symbol for one of the language's icons.
    static func symbol(_ icon: String) -> String {
        (json["icons"] as? [String: String])?[icon] ?? "chevron.right"
    }

    /// The light behind a filled control.
    static func glow(_ layer: CALayer, _ color: UIColor, on: Bool) {
        let radius = CGFloat(ScreenSkinGlowRadius(style))
        layer.shadowColor = color.cgColor
        layer.shadowOffset = .zero
        layer.shadowRadius = on ? radius : 0
        layer.shadowOpacity = on && radius > 0 ? Float(ScreenSkinGlowOpacity) : 0
    }
}

// MARK: - Tree

struct ScreenTreeNode {
    var kind: ScreenNodeKind
    var parent: Int
    var id, title, kicker, action, icon, dataSource: String?
    /// "$name" for a bound flag, a Bool for a constant, nil for the default.
    var visible, enabled, selected: Any?
    var role = ScreenRoleAction
    var clear = false
    var columns = 0
    var weight = 1.0
    var readable = false, scrolls = false
}

/// A screen's layout, read once from UI/screens/<name>.json and checked against the language.
final class ScreenTree {
    let nodes: [ScreenTreeNode]
    private static var loaded: [String: ScreenTree] = [:]

    /// nil, with a log line for each problem, when the file is missing or breaks the language.
    static func named(_ name: String) -> ScreenTree? {
        if let tree = loaded[name] { return tree }
        var problems: [String] = []
        var tree: ScreenTree?
        if let url = Bundle.main.url(forResource: name, withExtension: "json", subdirectory: "UI/screens"),
           let data = try? Data(contentsOf: url), let json = try? JSONSerialization.jsonObject(with: data) {
            tree = ScreenTree(json: json, problems: &problems)
        } else {
            problems.append("missing or not JSON")
        }
        for problem in problems { NSLog("ScreenTree: UI/screens/%@.json: %@", name, problem) }
        loaded[name] = tree
        return tree
    }

    init?(json: Any, problems: inout [String]) {
        var nodes: [ScreenTreeNode] = []
        let before = problems.count
        Self.read(json, parent: -1, weight: 1, into: &nodes, problems: &problems)
        if let root = nodes.first, root.kind != ScreenNodeScreen { problems.append("the root must be a Screen") }
        let top = nodes.filter { $0.parent == 0 }
        if nodes.count > 1, nodes[1].kind != ScreenNodeToolbar { problems.append("a Screen starts with its Toolbar") }
        if top.filter({ $0.kind == ScreenNodeToolbar }).count != 1 || top.count != 2 {
            problems.append("a Screen holds one Toolbar and one body node")
        }
        if nodes.filter({ $0.kind == ScreenNodeButton && $0.role == ScreenRoleBack }).count > 1 {
            problems.append("a Toolbar has one back button")
        }
        var names = Set<String>()
        for node in nodes {
            guard let name = node.kind == ScreenNodeButton ? node.action : node.id else { continue }
            if !names.insert(name).inserted { problems.append("\"\(name)\" names two nodes") }
        }
        // This renderer has no rows of its own: Arcline's lists are the content of View nodes.
        for node in nodes where node.kind == ScreenNodeList || node.kind == ScreenNodeReport {
            problems.append("\(node.id ?? "node"): Arcline does not draw List or Report nodes")
        }
        guard problems.count == before else { return nil }
        self.nodes = nodes
    }

    private static func flag(_ json: [String: Any], _ key: String, _ place: String, _ problems: inout [String]) -> Any? {
        guard let value = json[key] else { return nil }
        if let text = value as? String, text.hasPrefix("$") { return text }
        if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue }
        problems.append("\(place): \"\(key)\" must be true, false or \"$name\"")
        return nil
    }

    private static func read(_ json: Any, parent: Int, weight: Double, into nodes: inout [ScreenTreeNode],
                             problems: inout [String]) {
        let object = json as? [String: Any] ?? [:]
        let type = object["type"] as? String ?? ""
        let named = ScreenNodeKindNamed(type)
        guard named >= 0 else {
            problems.append("unknown node type \"\(type)\"")
            return
        }
        let kind = ScreenNodeKind(rawValue: UInt32(named))
        let place = object["id"] as? String ?? object["action"] as? String ?? type
        if parent >= 0, !ScreenNodeAllowsChild(nodes[parent].kind, kind) { problems.append("a \(type) cannot go there") }
        for key in object.keys where !ScreenNodeAccepts(kind, key) { problems.append("\(place): a \(type) has no \"\(key)\"") }
        for key in String(cString: ScreenNodeRequires(kind)).split(separator: " ") where object[String(key)] == nil {
            problems.append("\(place): a \(type) needs \"\(key)\"")
        }

        var node = ScreenTreeNode(kind: kind, parent: parent)
        node.weight = weight
        node.id = object["id"] as? String
        node.title = object["title"] as? String
        node.kicker = object["kicker"] as? String
        node.action = object["action"] as? String
        node.icon = object["icon"] as? String
        node.dataSource = object["dataSource"] as? String
        node.visible = flag(object, "visible", place, &problems)
        node.enabled = flag(object, "enabled", place, &problems)
        // A Menu's "selected" is the index of its highlighted choice, always bound.
        node.selected = kind == ScreenNodeMenu ? object["selected"] as? String : flag(object, "selected", place, &problems)
        node.scrolls = (object["scrolls"] as? NSNumber)?.boolValue ?? false
        if let icon = node.icon, !icon.hasPrefix("$"), ScreenIconNamed(icon) < 0 { problems.append("\(place): unknown icon \"\(icon)\"") }
        if let role = object["role"] as? String {
            let index = ScreenRoleNamed(role)
            if index < 0 { problems.append("\(place): unknown role \"\(role)\"") } else { node.role = ScreenButtonRole(rawValue: UInt32(index)) }
        }
        if let width = object["width"] {
            if width as? String != "readable" { problems.append("\(place): \"width\" can only be \"readable\"") }
            node.readable = true
        }
        if kind == ScreenNodeToolbar, let style = object["style"] as? String {
            let index = ScreenToolbarStyleNamed(style)
            if index < 0 { problems.append("\(place): unknown toolbar style \"\(style)\"") }
            node.clear = index == Int32(ScreenToolbarClear.rawValue)
        }
        let children = object["children"] as? [Any] ?? []
        var weights: [Double]?
        if kind == ScreenNodeUniformGrid {
            node.columns = (object["columns"] as? NSNumber)?.intValue ?? 0
            if node.columns < 1 { problems.append("\(place): \"columns\" is how many, 1 or more") }
        } else if kind == ScreenNodeGrid {
            // One relative width for each column.
            weights = (object["columns"] as? [NSNumber])?.map(\.doubleValue)
            if weights?.count != children.count || children.isEmpty || weights?.contains(where: { $0 <= 0 }) == true {
                problems.append("\(place): \"columns\" lists a width for each child")
                weights = nil
            }
        }
        let index = nodes.count
        nodes.append(node)
        for (i, child) in children.enumerated() {
            read(child, parent: index, weight: weights?[i] ?? 1, into: &nodes, problems: &problems)
        }
    }
}

// MARK: - View

/// One button of a Menu. The screen maps `id` to what choosing it does.
struct ScreenMenuItem: Equatable {
    let id: String
    let title: String
    var enabled = true
}

protocol ScreenTreeDelegate: AnyObject {
    /// A toolbar button was chosen; `action` is the one its node names.
    func screen(_ screen: ScreenTreeView, perform action: String)
    /// A button of the Menu with this id was chosen.
    func screen(_ screen: ScreenTreeView, choose index: Int, of id: String)
}

/// A toolbar button: the skin's symbol and its label. The primary action is the skin's filled, lit button.
private final class ToolbarButton: UIControl {
    private let plate = UIView()
    private let symbol = UIImageView()
    private let label = UI.label("", UI.font(CGFloat(ScreenToolbarButtonSize), .heavy), UI.cyan)
    private var filled = false
    var collapsed = false { didSet { if collapsed != oldValue { restyle(); setNeedsLayout() } } }
    private var primary = false, chosen = false

    static func labelWidth(_ title: String) -> Double {
        let font = UI.font(CGFloat(ScreenToolbarButtonSize), .heavy)
        return Double(ceil((title.uppercased() as NSString).size(withAttributes: [.font: font]).width))
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        plate.isUserInteractionEnabled = false
        plate.layer.cornerRadius = Skin.cornerRadius
        symbol.contentMode = .center
        label.translatesAutoresizingMaskIntoConstraints = true
        label.adjustsFontSizeToFitWidth = false
        label.lineBreakMode = .byTruncatingTail
        [plate, symbol, label].forEach(addSubview)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(title: String?, icon: String, primary: Bool, selected: Bool, enabled: Bool) {
        label.text = title?.uppercased()
        accessibilityLabel = title
        symbol.image = UI.symbol(Skin.symbol(icon), 17, .heavy)
        self.primary = primary
        chosen = selected
        isEnabled = enabled
        restyle()
        setNeedsLayout()
    }

    private func restyle() {
        filled = primary && !collapsed && !(label.text ?? "").isEmpty
        let tint = filled ? UI.ink : chosen ? UI.magenta : UI.cyan
        plate.isHidden = !filled
        plate.backgroundColor = UI.magenta
        Skin.glow(plate.layer, UI.magenta, on: filled)
        symbol.tintColor = tint
        label.textColor = tint
        label.isHidden = collapsed
        alpha = isEnabled ? 1 : CGFloat(ScreenSkinDisabledOpacity)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let icon = CGFloat(ScreenToolbarIconSize), padding = CGFloat(ScreenToolbarButtonPadding)
        plate.frame = bounds.insetBy(dx: 0, dy: (bounds.height - CGFloat(ScreenToolbarPrimaryHeight)) / 2)
        if collapsed || (label.text ?? "").isEmpty {
            symbol.frame = CGRect(x: bounds.midX - icon / 2, y: bounds.midY - icon / 2, width: icon, height: icon)
            return
        }
        symbol.frame = CGRect(x: padding, y: bounds.midY - icon / 2, width: icon, height: icon)
        let left = padding + icon + CGFloat(ScreenToolbarIconGap)
        label.frame = CGRect(x: left, y: 0, width: max(0, bounds.width - padding - left + 1), height: bounds.height)
    }

    override var isHighlighted: Bool { didSet { alpha = isHighlighted ? 0.55 : (isEnabled ? 1 : CGFloat(ScreenSkinDisabledOpacity)) } }
}

/// Draws a screen from its tree: the toolbar, the grids, a Menu's buttons, and the content
/// given for each View node. Frames come from the solver every flight screen uses.
final class ScreenTreeView: UIView {
    weak var delegate: ScreenTreeDelegate?
    /// A string for each "$name" text, a Bool for each "$name" flag, and for each data
    /// source what it shows: `[ScreenMenuItem]` for a Menu, an Int for a Readout.
    var values: [String: Any] { didSet { bind() } }

    private let tree: ScreenTree
    private let plate = UIView(), divider = UIView()
    private let titleLabel = UI.label("", UI.font(CGFloat(ScreenToolbarTitleSize), .black), UI.cyan)
    private let kickerLabel = UI.label("", UI.font(CGFloat(ScreenToolbarKickerSize), .bold), UI.cyan.withAlphaComponent(0.65))
    /// What draws each node, by its index in the tree.
    private var buttons: [Int: ToolbarButton] = [:]
    private var pills: [Int: CreditsPill] = [:]
    private var containers: [Int: UIView] = [:]
    private var menus: [Int: (items: [ScreenMenuItem], selected: Int, buttons: [GlowButton])] = [:]

    /// nil when the tree is missing or breaks the language. `views` holds the content of each View node, by id.
    init?(named name: String, values: [String: Any] = [:], views: [String: UIView] = [:]) {
        guard let tree = ScreenTree.named(name) else { return nil }
        self.tree = tree
        self.values = values
        super.init(frame: .zero)
        plate.backgroundColor = UI.ink.withAlphaComponent(CGFloat(ScreenToolbarPlateOpacity))
        divider.backgroundColor = UI.cyan.withAlphaComponent(CGFloat(ScreenToolbarDividerOpacity))
        for label in [titleLabel, kickerLabel] {
            label.translatesAutoresizingMaskIntoConstraints = true
            label.lineBreakMode = .byTruncatingTail
        }
        titleLabel.minimumScaleFactor = 0.8
        titleLabel.accessibilityTraits = .header
        kickerLabel.adjustsFontSizeToFitWidth = false
        [plate, divider, titleLabel, kickerLabel].forEach(addSubview)
        for (index, node) in tree.nodes.enumerated() {
            if node.kind == ScreenNodeToolbar {
                plate.isHidden = node.clear
                divider.isHidden = node.clear
            } else if node.kind == ScreenNodeButton {
                let button = ToolbarButton()
                let action = node.action ?? ""
                button.addAction(UIAction { [weak self] _ in
                    guard let self else { return }
                    UI.haptic()
                    self.delegate?.screen(self, perform: action)
                }, for: .touchUpInside)
                buttons[index] = button
                addSubview(button)
            } else if node.kind == ScreenNodeReadout {
                let pill = CreditsPill()
                pills[index] = pill
                addSubview(pill)
            } else if node.kind == ScreenNodeView || node.kind == ScreenNodeMenu {
                let container = UIView()
                containers[index] = container
                addSubview(container)
                guard let content = node.id.flatMap({ views[$0] }) else { continue }
                content.translatesAutoresizingMaskIntoConstraints = false
                container.addSubview(content)
                NSLayoutConstraint.activate([
                    content.topAnchor.constraint(equalTo: container.topAnchor),
                    content.bottomAnchor.constraint(equalTo: container.bottomAnchor),
                    content.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                    content.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                ])
            }
        }
        bind()
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Binding

    private func flag(_ written: Any?, _ fallback: Bool) -> Bool {
        guard let written else { return fallback }
        if let name = written as? String { return values[String(name.dropFirst())] as? Bool ?? false }
        return written as? Bool ?? fallback
    }

    /// A written text is shown as it is; "$name" takes the screen's value instead.
    private func text(_ written: String?) -> String? {
        guard let written, !written.isEmpty else { return nil }
        guard written.hasPrefix("$") else { return written }
        let bound = values[String(written.dropFirst())] as? String
        return bound?.isEmpty == false ? bound : nil
    }

    private func hidden(_ index: Int) -> Bool {
        var at = index
        while at >= 0 {
            if !flag(tree.nodes[at].visible, true) { return true }
            at = tree.nodes[at].parent
        }
        return false
    }

    private func bind() {
        for (index, node) in tree.nodes.enumerated() {
            let gone = hidden(index)
            if node.kind == ScreenNodeToolbar {
                titleLabel.text = text(node.title)?.uppercased()
                kickerLabel.text = text(node.kicker)?.uppercased()
            } else if let button = buttons[index] {
                button.isHidden = gone
                button.show(title: text(node.title), icon: text(node.icon) ?? "next", primary: node.role == ScreenRolePrimary,
                            selected: flag(node.selected, false), enabled: flag(node.enabled, true))
            } else if let pill = pills[index] {
                pill.isHidden = gone
                pill.show(node.dataSource.flatMap { values[$0] as? Int } ?? 0)
            } else if let container = containers[index] {
                container.isHidden = gone
                if node.kind == ScreenNodeMenu { bindMenu(index, node, in: container) }
            }
        }
        setNeedsLayout()
    }

    /// The highlighted choice is the skin's filled button; the others are its outlines.
    private func bindMenu(_ index: Int, _ node: ScreenTreeNode, in container: UIView) {
        let items = node.dataSource.flatMap { values[$0] as? [ScreenMenuItem] } ?? []
        let selected = (node.selected as? String).flatMap { values[String($0.dropFirst())] as? Int } ?? -1
        if let shown = menus[index], shown.items == items, shown.selected == selected { return }
        menus[index]?.buttons.forEach { $0.removeFromSuperview() }
        let id = node.id ?? ""
        let made = items.enumerated().map { i, item -> GlowButton in
            let button = GlowButton(item.title, tint: i == selected ? UI.magenta : UI.cyan, filled: i == selected, size: 17)
            button.translatesAutoresizingMaskIntoConstraints = true
            button.isEnabled = item.enabled
            // Over a screen's art an outline needs the panel behind it to read.
            if i != selected { button.backgroundColor = UI.panel }
            button.onTap = { [weak self] in
                guard let self else { return }
                self.delegate?.screen(self, choose: i, of: id)
            }
            container.addSubview(button)
            return button
        }
        menus[index] = (items, selected, made)
    }

    // MARK: Layout

    private func frame(_ rect: ScreenRect) -> CGRect {
        CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        var solved = tree.nodes.enumerated().map { index, node -> ScreenNode in
            var s = ScreenNode()
            s.kind = node.kind
            s.parent = Int32(node.parent)
            s.role = node.role
            s.columns = Int32(node.columns)
            s.weight = node.weight
            s.hidden = hidden(index)
            s.readable = node.readable
            s.scrolls = node.scrolls
            // The solver works from what this skin's fonts measure.
            if node.kind == ScreenNodeButton, let title = text(node.title) {
                s.contentWidth = ToolbarButton.labelWidth(title)
            } else if node.kind == ScreenNodeReadout {
                s.contentWidth = Double(CreditsPill.width(node.dataSource.flatMap { values[$0] as? Int } ?? 0))
            } else if node.kind == ScreenNodeToolbar, let title = titleLabel.text {
                s.contentWidth = Double(ceil((title as NSString).size(withAttributes: [.font: titleLabel.font!]).width))
            }
            return s
        }
        let safe = ScreenEdges(top: safeAreaInsets.top, left: safeAreaInsets.left,
                               bottom: safeAreaInsets.bottom, right: safeAreaInsets.right)
        let chrome = ScreenTreeSolve(&solved, Int32(solved.count), bounds.width, bounds.height, safe)

        plate.frame = frame(chrome.bar)
        let rule = CGFloat(ScreenToolbarDividerHeight)
        divider.frame = CGRect(x: 0, y: plate.frame.maxY - rule, width: bounds.width, height: rule)
        layoutTitle(in: frame(chrome.lane))
        for (index, node) in solved.enumerated() {
            let rect = frame(node.frame)
            if let button = buttons[index] {
                button.collapsed = node.collapsed
                button.frame = rect
            } else if let pill = pills[index] {
                let height = CGFloat(ScreenToolbarReadoutHeight)
                pill.frame = CGRect(x: rect.minX, y: rect.midY - height / 2, width: rect.width, height: height)
            } else if let container = containers[index] {
                container.frame = rect
                guard let menu = menus[index] else { continue }
                let grid = ScreenMenuFit(Int32(menu.items.count), rect.width, rect.height)
                let slot = ScreenRect(x: 0, y: 0, width: rect.width, height: rect.height)
                for (i, button) in menu.buttons.enumerated() { button.frame = frame(ScreenRowCell(grid, slot, Int32(i))) }
            }
        }
    }

    /// The kicker over the title, together centred on the buttons' axis. The kicker goes when the
    /// lane cannot hold it whole; the title tightens before it is cut.
    private func layoutTitle(in lane: CGRect) {
        let kicker = kickerLabel.text ?? ""
        let kickerWidth = (kicker as NSString).size(withAttributes: [.font: kickerLabel.font!]).width
        kickerLabel.isHidden = kicker.isEmpty || kickerWidth > lane.width
        titleLabel.isHidden = (titleLabel.text ?? "").isEmpty
        let titleHeight = titleLabel.isHidden ? 0 : ceil(titleLabel.font.lineHeight)
        let kickerHeight = kickerLabel.isHidden ? 0 : ceil(kickerLabel.font.lineHeight)
        let gap: CGFloat = titleHeight > 0 && kickerHeight > 0 ? 1 : 0
        var y = lane.midY - (titleHeight + kickerHeight + gap) / 2
        kickerLabel.frame = CGRect(x: lane.minX, y: y, width: lane.width, height: kickerHeight)
        y += kickerHeight + gap
        titleLabel.frame = CGRect(x: lane.minX, y: y, width: lane.width, height: titleHeight)
    }
}
