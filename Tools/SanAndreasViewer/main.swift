import AppKit

final class App: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    var viewer: Viewer?
    func applicationDidFinishLaunching(_ notification: Notification) {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem); let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Quit San Andreas Viewer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let fileItem = NSMenuItem(); main.addItem(fileItem); let fileMenu = NSMenu(title: "File"); fileItem.submenu = fileMenu
        let build = Bundle.main.bundleURL.deletingLastPathComponent()
        var worlds = [URL]()
        for (city, folder, key) in [("San Andreas","SanAndreasWorld","1"), ("Liberty City","GTAIIIWorld","2")] {
            let url = build.appendingPathComponent(folder)
            if FileManager.default.fileExists(atPath:url.appendingPathComponent("world.plist").path) {
                let item = fileMenu.addItem(withTitle:city, action:#selector(switchCity(_:)), keyEquivalent:key)
                item.representedObject = url
                worlds.append(url)
            }
        }
        fileMenu.addItem(withTitle: "Save Screenshot…", action: #selector(saveScreenshot), keyEquivalent: "s")
        NSApplication.shared.mainMenu = main
        let directory: URL
        if CommandLine.arguments.count > 1 { directory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true) }
        else if let first = worlds.first { directory = first }
        else {
            let panel = NSOpenPanel(); panel.message = "Select a prepared viewer folder"; panel.canChooseDirectories = true; panel.canChooseFiles = false
            guard panel.runModal() == .OK, let url = panel.url else { NSApp.terminate(nil); return }; directory = url
        }
        do {
            let view = try Viewer(directory: directory); viewer = view
            let w = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
            w.contentMinSize = NSSize(width:800,height:540)
            w.title = view.city; w.contentView = view; w.center(); w.makeKeyAndOrderFront(nil); w.makeFirstResponder(view); window = w
            NSApp.activate(ignoringOtherApps: true)
            if CommandLine.arguments.count >= 4 && CommandLine.arguments[2] == "--capture" {
                let output = URL(fileURLWithPath: CommandLine.arguments[3])
                if CommandLine.arguments.count == 6, let x = Double(CommandLine.arguments[4]),
                   let y = Double(CommandLine.arguments[5]) {
                    DispatchQueue.main.asyncAfter(deadline:.now()+1) {
                        view.inspect(at:NSPoint(x:x,y:y))
                    }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    try? view.capture()?.write(to:output)
                    NSApp.terminate(nil)
                }
            }
        } catch { NSAlert(error: error).runModal(); NSApp.terminate(nil) }
    }
    @objc func switchCity(_ item: NSMenuItem) {
        guard let url = item.representedObject as? URL, let window, let current = viewer,
              current.directory.standardizedFileURL != url.standardizedFileURL else { return }
        do {
            let next = try Viewer(directory:url)
            current.timer?.invalidate()
            next.frame = current.frame
            window.contentView = next
            window.title = next.city
            window.makeFirstResponder(next)
            viewer = next
        } catch { NSAlert(error:error).runModal() }
    }
    @objc func saveScreenshot() { viewer?.screenshot() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
