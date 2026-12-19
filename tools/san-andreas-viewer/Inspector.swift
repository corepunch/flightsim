import AppKit
import SceneKit

/// One texture can be used by several RenderWare splits in a single model.
/// Use the rendered buffers so triangle indices match SceneKit's faceIndex.
struct TextureUsage {
    let name: String
    let image: NSImage?
    var parts: [SCNNode] = []
    var triangles = 0
    var faces: [UVFace] = []
    var picked: UVFace?

    static func collect(_ root: SCNNode, hit: SCNHitTestResult) -> [TextureUsage] {
        var groups = [String:TextureUsage]()
        for part in root.childNodes {
            guard let geometry = part.geometry, let element = geometry.elements.first,
                  let material = geometry.firstMaterial else { continue }
            let key = material.name ?? ""
            if groups[key] == nil {
                groups[key] = TextureUsage(name:key, image:material.diffuse.contents as? NSImage)
            }
            groups[key]!.parts.append(part)
            groups[key]!.triangles += element.primitiveCount
            guard let source = geometry.sources(for:.texcoord).first else { continue }
            // Viewer.model supplies packed float pairs and UInt32 triangle lists.
            source.data.withUnsafeBytes { bytes in
                element.data.withUnsafeBytes { indices in
                    func uv(_ i: Int) -> CGPoint? {
                        let index = Int(indices.loadUnaligned(fromByteOffset:i*4, as:UInt32.self))
                        guard index < source.vectorCount else { return nil }
                        let v = bytes.loadUnaligned(fromByteOffset:index*8, as:SIMD2<Float>.self)
                        guard v.x.isFinite, v.y.isFinite else { return nil }
                        return CGPoint(x:CGFloat(v.x), y:CGFloat(v.y))
                    }
                    for face in 0..<element.primitiveCount {
                        let i = 3*face
                        guard let a = uv(i), let b = uv(i+1), let c = uv(i+2) else { continue }
                        let triangle = UVFace(a:a,b:b,c:c)
                        groups[key]!.faces.append(triangle)
                        if part === hit.node && hit.faceIndex == face { groups[key]!.picked = triangle }
                    }
                }
            }
        }
        return groups.values.sorted {
            $0.triangles == $1.triangles ? $0.name < $1.name : $0.triangles > $1.triangles
        }
    }
}

struct UVFace {
    let a,b,c: CGPoint

    var bounds: CGRect {
        let x = min(a.x,b.x,c.x), y = min(a.y,b.y,c.y)
        return CGRect(x:x,y:y,width:max(a.x,b.x,c.x)-x,height:max(a.y,b.y,c.y)-y)
    }
}

/// Map one UV unit to one image on each axis, even across tile boundaries.
/// V runs down the source image, while the AppKit canvas is Y-up.
final class UVCanvas: NSView {
    enum Mode: Int { case texture, layout, face }
    private var image: CGImage?
    private var faces = [UVFace]()
    private var picked: UVFace?
    private var mode = Mode.layout
    private var extent = CGRect.null
    private var zoom: CGFloat = 1
    private var pan = CGPoint.zero
    private var origin: CGPoint { CGPoint(x:bounds.midX + pan.x, y:bounds.midY + pan.y) }

    func display(_ usage: TextureUsage, mode: Mode) -> String {
        self.mode = mode
        image = usage.image?.cgImage(forProposedRect:nil,context:nil,hints:nil)
        picked = usage.picked
        faces = mode == .face ? [picked].compactMap { $0 } : usage.faces
        extent = mode == .texture ? CGRect(x:0,y:0,width:1,height:1)
                                  : faces.reduce(.null) { $0.union($1.bounds) }
        reset()
        if extent.isNull { return "No UV coordinates" }
        return String(format:"U %.3f … %.3f    V %.3f … %.3f",
                      extent.minX,extent.maxX,extent.minY,extent.maxY)
    }

    private func reset() { zoom = 1; pan = .zero; needsDisplay = true }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { reset() }
    }
    override func mouseDragged(with event: NSEvent) {
        pan.x += event.deltaX
        pan.y -= event.deltaY
        needsDisplay = true
    }
    override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow,from:nil)
        let amount = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.012 : 0.12)
        let next = min(128,max(0.5,zoom*exp(amount)))
        let center = origin
        pan.x += (point.x-center.x)*(1-next/zoom)
        pan.y += (point.y-center.y)*(1-next/zoom)
        zoom = next
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.78).setFill()
        bounds.fill()
        guard !extent.isNull, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let aspect = image.map { CGFloat($0.width)/CGFloat($0.height) } ?? 1
        let scale = zoom * min((bounds.width-20)/max(0.001,extent.width*aspect),
                               (bounds.height-20)/max(0.001,extent.height))
        let tile = CGSize(width:scale*aspect,height:scale)
        let center = origin
        func project(_ uv: CGPoint) -> CGPoint {
            CGPoint(x:center.x+(uv.x-extent.midX)*tile.width,
                    y:center.y-(uv.y-extent.midY)*tile.height)
        }
        ctx.clip(to:bounds)
        if let image {
            let start = project(CGPoint(x:floor(extent.minX), y:ceil(extent.maxY)))
            ctx.saveGState()
            // Keep the true UV range centered. A small negative coordinate
            // should not add an entire unused tile to one side of the image.
            let size = CGSize(width:max(1,extent.width*tile.width), height:max(1,extent.height*tile.height))
            ctx.clip(to:CGRect(x:center.x-size.width/2,y:center.y-size.height/2,width:size.width,height:size.height))
            ctx.translateBy(x:start.x,y:start.y)
            ctx.interpolationQuality = tile.width > CGFloat(image.width)*2 ? .none : .high
            ctx.draw(image,in:CGRect(origin:.zero,size:tile),byTiling:true)
            ctx.restoreGState()
        }
        guard mode != .texture else { return }
        func add(_ face: UVFace, to path: CGMutablePath) {
            path.move(to:project(face.a))
            path.addLine(to:project(face.b))
            path.addLine(to:project(face.c))
            path.closeSubpath()
        }
        ctx.setLineJoin(.round)
        if mode == .layout {
            let outline = CGMutablePath()
            for face in faces { add(face,to:outline) }
            ctx.setStrokeColor(NSColor.systemCyan.withAlphaComponent(0.87).cgColor)
            ctx.setLineWidth(0.85)
            ctx.addPath(outline)
            ctx.strokePath()
        }
        if let picked {
            let face = CGMutablePath()
            add(picked,to:face)
            ctx.setStrokeColor(NSColor.systemYellow.cgColor)
            ctx.setFillColor(NSColor.systemYellow.withAlphaComponent(0.20).cgColor)
            ctx.setLineWidth(2)
            ctx.addPath(face)
            ctx.drawPath(using:.fillStroke)
        }
    }
}

final class Inspector: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let usages: [TextureUsage]
    private let table = NSTableView()
    private let canvas = UVCanvas()
    private let detail = NSTextField(labelWithString:"")
    private let coordinates = NSTextField(labelWithString:"")
    private let modes = NSSegmentedControl(labels:["Texture","UV layout","Picked face"],
        trackingMode:.selectOne,target:nil,action:nil)
    private let highlight = NSButton(checkboxWithTitle:"Highlight in city",target:nil,action:nil)
    private var originals: [(SCNNode,SCNGeometry)] = []

    init(placement: Placement, root: SCNNode, hit: SCNHitTestResult) {
        usages = TextureUsage.collect(root,hit:hit)
        super.init(frame:.zero)
        appearance = NSAppearance(named:.darkAqua)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white:0.115,alpha:0.98).cgColor
        layer?.cornerRadius = 14
        let title = NSTextField(labelWithString:placement.model)
        title.font = .systemFont(ofSize:18,weight:.semibold)
        title.lineBreakMode = .byTruncatingMiddle
        title.toolTip = placement.model
        let total = usages.reduce(0) { $0+$1.triangles }
        let count = usages.filter { !$0.name.isEmpty }.count
        let summary = NSTextField(labelWithString:"\(total) triangles    ·    \(count) textures    ·    \(placement.dictionary).txd")
        summary.textColor = .secondaryLabelColor
        summary.lineBreakMode = .byTruncatingTail
        let close = NSButton(image:NSImage(systemSymbolName:"xmark.circle.fill",accessibilityDescription:"Close inspector")!,
                             target:self,action:#selector(dismiss))
        close.isBordered = false
        close.toolTip = "Close inspector (Esc)"
        let heading = NSStackView(views:[title,NSView(),close])
        let list = NSScrollView()
        list.documentView = table
        list.hasVerticalScroller = true
        list.autohidesScrollers = true
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 32
        table.allowsEmptySelection = false
        table.style = .plain
        let names = NSTableColumn(identifier:.init("texture"))
        names.title = "Texture"
        names.width = 242
        let counts = NSTableColumn(identifier:.init("count"))
        counts.title = "Triangles"
        counts.width = 76
        counts.resizingMask = []
        counts.headerCell.alignment = .right
        table.addTableColumn(names)
        table.addTableColumn(counts)
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.dataSource = self
        table.delegate = self
        detail.font = .systemFont(ofSize:13,weight:.semibold)
        detail.lineBreakMode = .byTruncatingMiddle
        coordinates.font = .monospacedDigitSystemFont(ofSize:12,weight:.regular)
        coordinates.textColor = .secondaryLabelColor
        modes.segmentDistribution = .fillEqually
        modes.selectedSegment = UVCanvas.Mode.layout.rawValue
        modes.target = self
        modes.action = #selector(updatePreview)
        highlight.state = .on
        highlight.target = self
        highlight.action = #selector(updateHighlight)
        canvas.toolTip = "Scroll to zoom, drag to pan, double-click to fit"
        let stack = NSStackView(views:[heading,summary,list,detail,modes,canvas,coordinates,highlight])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.setCustomSpacing(2,after:heading)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo:topAnchor,constant:16),
            stack.bottomAnchor.constraint(equalTo:bottomAnchor,constant:-16),
            stack.leadingAnchor.constraint(equalTo:leadingAnchor,constant:16),
            stack.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-16),
            list.heightAnchor.constraint(equalTo:canvas.heightAnchor,multiplier:0.77)
        ] + [heading,summary,list,detail,modes,canvas].map { $0.widthAnchor.constraint(equalTo:stack.widthAnchor) })
        let row = usages.firstIndex { $0.parts.contains(hit.node) } ?? 0
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false)
        DispatchQueue.main.async { [weak self] in self?.table.scrollRowToVisible(row) }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func numberOfRows(in tableView: NSTableView) -> Int { usages.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let usage = usages[row]
        if column?.identifier.rawValue == "count" {
            let text = NSTextField(labelWithString:String(usage.triangles))
            text.font = .monospacedDigitSystemFont(ofSize:13,weight:.regular)
            text.alignment = .right
            return NSStackView(views:[NSView(),text])
        }
        let icon = NSImageView()
        icon.image = usage.image
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.widthAnchor.constraint(equalToConstant:30).isActive = true
        icon.heightAnchor.constraint(equalToConstant:28).isActive = true
        let label = NSTextField(labelWithString:usage.name.isEmpty ? "Untextured" : usage.name)
        label.lineBreakMode = .byTruncatingMiddle
        let row = NSStackView(views:[icon,label,NSView()])
        row.toolTip = label.stringValue
        return row
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        guard usages.indices.contains(table.selectedRow) else { return }
        let usage = usages[table.selectedRow]
        let size = usage.image?.representations.first.map { "\($0.pixelsWide) × \($0.pixelsHigh) px" }
        let name = usage.name.isEmpty ? "Untextured" : usage.name+"   ·   "+(size ?? "Missing PNG")
        detail.stringValue = name
        detail.toolTip = name
        modes.setEnabled(usage.picked != nil,forSegment:UVCanvas.Mode.face.rawValue)
        modes.setEnabled(!usage.faces.isEmpty,forSegment:UVCanvas.Mode.layout.rawValue)
        modes.setEnabled(usage.image != nil,forSegment:UVCanvas.Mode.texture.rawValue)
        if !modes.isEnabled(forSegment:modes.selectedSegment) {
            modes.selectedSegment = usage.faces.isEmpty ? 0 : 1
        }
        updatePreview()
        updateHighlight()
    }

    @objc private func dismiss() { (superview as? Viewer)?.dismissInspector() }
    @objc private func updatePreview() {
        guard usages.indices.contains(table.selectedRow), let mode = UVCanvas.Mode(rawValue:modes.selectedSegment) else { return }
        let usage = usages[table.selectedRow]
        coordinates.stringValue = canvas.display(usage,mode:mode)
        if usage.faces.isEmpty { coordinates.stringValue = "No UV coordinates" }
        window?.makeFirstResponder(superview)
    }

    func clearHighlight() {
        for (node,original) in originals { node.geometry = original }
        originals.removeAll()
    }
    @objc private func updateHighlight() {
        clearHighlight()
        guard highlight.state == .on, usages.indices.contains(table.selectedRow) else { return }
        // Cloned placements share geometry. Tint only this instance.
        for node in usages[table.selectedRow].parts {
            guard let original = node.geometry, let copy = original.copy() as? SCNGeometry,
                  let material = original.firstMaterial?.copy() as? SCNMaterial else { continue }
            originals.append((node,original))
            material.emission.contents = NSColor(red:0.02,green:0.36,blue:0.40,alpha:1)
            copy.materials = [material]
            node.geometry = copy
        }
    }
}
