import AppKit
import QuartzCore
import ServiceManagement

// MARK: - Filtre de saturation (fenêtre transparente + CABackdropLayer + CAFilter colorMatrix)

func saturationMatrixValue(_ s: Float) -> NSValue {
    // Poids de luminance Rec.709
    let lr: Float = 0.2126, lg: Float = 0.7152, lb: Float = 0.0722
    let i = 1 - s
    var m: [Float] = [
        lr * i + s, lg * i,     lb * i,     0, 0,
        lr * i,     lg * i + s, lb * i,     0, 0,
        lr * i,     lg * i,     lb * i + s, 0, 0,
        0,          0,          0,          1, 0,
    ]
    return m.withUnsafeMutableBytes { ptr in
        NSValue(bytes: ptr.baseAddress!, objCType: "{CAColorMatrix=ffffffffffffffffffff}")
    }
}

func makeColorMatrixFilter(_ s: Float) -> NSObject? {
    guard let cls = NSClassFromString("CAFilter") as? NSObject.Type else { return nil }
    let sel = NSSelectorFromString("filterWithType:")
    guard let f = cls.perform(sel, with: "colorMatrix")?.takeUnretainedValue() as? NSObject else { return nil }
    f.setValue(saturationMatrixValue(s), forKey: "inputColorMatrix")
    return f
}

// MARK: - Bureau (space) privé au-dessus des autres, ignoré par Mission Control et les swipes

enum PrivateSpace {
    typealias MainConn = @convention(c) () -> Int32
    typealias SpaceCreate = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    typealias SetLevel = @convention(c) (Int32, UInt64, Int32) -> Void
    typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Void
    typealias AddWindows = @convention(c) (Int32, CFArray, CFArray) -> Void

    static let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    static func sym<T>(_ name: String, _: T.Type) -> T? {
        guard let h = handle, let p = dlsym(h, name) else { return nil }
        return unsafeBitCast(p, to: T.self)
    }

    static let space: UInt64? = {
        guard let conn = sym("SLSMainConnectionID", MainConn.self),
              let create = sym("SLSSpaceCreate", SpaceCreate.self),
              let setLevel = sym("SLSSpaceSetAbsoluteLevel", SetLevel.self),
              let show = sym("SLSShowSpaces", ShowSpaces.self) else { return nil }
        let cid = conn()
        let sid = create(cid, 1, nil)
        guard sid != 0 else { return nil }
        setLevel(cid, sid, 100)
        show(cid, [NSNumber(value: sid)] as CFArray)
        return sid
    }()

    static func add(_ window: NSWindow) {
        guard let sid = space,
              let conn = sym("SLSMainConnectionID", MainConn.self),
              let addWindows = sym("SLSAddWindowsToSpaces", AddWindows.self) else { return }
        addWindows(conn(), [NSNumber(value: window.windowNumber)] as CFArray,
                   [NSNumber(value: sid)] as CFArray)
    }
}

final class OverlayWindow: NSWindow {
    let backdrop: CALayer

    init(screen: NSScreen) {
        let layerClass = (NSClassFromString("CABackdropLayer") as? CALayer.Type) ?? CALayer.self
        backdrop = layerClass.init()
        super.init(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        // Juste sous les menus déroulants : au-dessus de la barre des menus et du Dock,
        // mais jamais par-dessus le menu de Vivid (sinon le curseur se bloque).
        level = NSWindow.Level(rawValue: NSWindow.Level.popUpMenu.rawValue - 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        sharingType = .none

        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer = CALayer()
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        backdrop.setValue(true, forKey: "windowServerAware")
        backdrop.setValue(1.0, forKey: "scale")
        view.layer?.addSublayer(backdrop)
        contentView = view
        setFrame(screen.frame, display: true)
    }

    func apply(_ s: Float) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Toujours un filtre (neutre à 100 %) : ne jamais retirer le filtre en cours de route.
        backdrop.filters = makeColorMatrixFilter(s).map { [$0] }
        CATransaction.commit()
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

// MARK: - Réglages par écran

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    /// Identifiant stable de l'écran (survit aux débranchements et redémarrages).
    var vividID: String {
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
              let str = CFUUIDCreateString(nil, uuid) as String? else { return "display-\(displayID)" }
        return str
    }
}

struct ScreenSettings {
    var enabled: Bool
    var saturation: Float
}

final class SettingsStore {
    let defaults = UserDefaults.standard

    var masterEnabled: Bool {
        get { defaults.object(forKey: "enabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "enabled") }
    }

    /// Valeur pour un écran jamais vu : l'ancien réglage global, sinon 135 %.
    private var fallbackSaturation: Float {
        defaults.object(forKey: "saturation") as? Float ?? 1.35
    }

    private var all: [String: [String: Any]] {
        get { defaults.dictionary(forKey: "screens") as? [String: [String: Any]] ?? [:] }
        set { defaults.set(newValue, forKey: "screens") }
    }

    func settings(for id: String) -> ScreenSettings {
        let d = all[id] ?? [:]
        return ScreenSettings(enabled: d["enabled"] as? Bool ?? true,
                              saturation: (d["saturation"] as? NSNumber)?.floatValue ?? fallbackSaturation)
    }

    func set(_ s: ScreenSettings, for id: String) {
        var a = all
        a[id] = ["enabled": s.enabled, "saturation": s.saturation]
        all = a
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = SettingsStore()
    var statusItem: NSStatusItem!
    var windows: [String: OverlayWindow] = [:]
    var valueLabels: [String: NSTextField] = [:]
    var sliders: [String: NSSlider] = [:]
    var screenChecks: [String: NSButton] = [:]
    var masterSwitch: NSSwitch!
    var loginCheck: NSButton!
    let updater = Updater()
    var updateLabel: NSTextField?
    var updateButton: NSButton?

    let menuWidth: CGFloat = 270
    let presetValues: [Double] = [1.0, 1.15, 1.35, 1.5]

    func applicationDidFinishLaunching(_ n: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        screensChanged()
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(screensChanged),
            name: NSWorkspace.didWakeNotification, object: nil)
        // Surveille l'outil de capture d'écran de macOS (voir captureToolRunning).
        updater.onChange = { [weak self] in self?.refreshUpdateUI() }
        updater.start()
        Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            self?.checkScreenCapture()
        }
    }

    // MARK: Capture d'écran
    // Le filtre est une fenêtre plein écran au-dessus des autres et exclue des captures.
    // En mode « capturer une fenêtre » (⇧⌘4 puis Espace), macOS choisirait cette fenêtre
    // et échouerait. On retire donc le filtre tant que l'écran de sélection de la capture
    // est affiché. L'outil reste ouvert quelques secondes de plus pour la vignette :
    // on ne l'attend pas, sinon le filtre mettrait du temps à revenir.

    var captureActive = false

    static let captureProcesses: Set<String> = ["screencapture", "screencaptureui"]

    func captureToolPIDs() -> Set<Int> {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var name = [CChar](repeating: 0, count: 256)
        var found: Set<Int> = []
        for pid in pids.prefix(Int(max(n, 0))) where pid > 0 {
            if proc_name(pid, &name, UInt32(name.count)) > 0,
               Self.captureProcesses.contains(String(cString: name)) {
                found.insert(Int(pid))
            }
        }
        return found
    }

    /// Vrai si l'outil de capture affiche son écran de sélection : une fenêtre qui couvre
    /// (presque) tout un écran, placée au-dessus du filtre (niveau ~1498).
    /// La fenêtre de la vignette, plein écran elle aussi mais au niveau de la barre des
    /// menus (24), reste ~5 s après la capture : on l'ignore.
    func captureSelectionShown() -> Bool {
        let pids = captureToolPIDs()
        guard !pids.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                    kCGNullWindowID) as? [[String: Any]] else { return false }
        let screens = NSScreen.screens.map { $0.frame.size }
        for w in list {
            guard let pid = w[kCGWindowOwnerPID as String] as? Int, pids.contains(pid),
                  let layer = w[kCGWindowLayer as String] as? Int,
                  layer > NSWindow.Level.popUpMenu.rawValue,
                  let b = w[kCGWindowBounds as String] as? [String: Any],
                  let bw = (b["Width"] as? NSNumber)?.doubleValue,
                  let bh = (b["Height"] as? NSNumber)?.doubleValue else { continue }
            if screens.contains(where: { bw >= $0.width * 0.9 && bh >= $0.height * 0.9 }) {
                return true
            }
        }
        return false
    }

    func checkScreenCapture() {
        let running = captureSelectionShown()
        guard running != captureActive else { return }
        captureActive = running
        if running {
            windows.values.forEach { $0.orderOut(nil) }
        } else {
            showWindows()
        }
    }

    func showWindows() {
        guard !captureActive else { return }
        windows.values.forEach { $0.orderFrontRegardless(); PrivateSpace.add($0) }
    }

    @objc func screensChanged() {
        windows.values.forEach { $0.orderOut(nil) }
        windows = [:]
        for screen in NSScreen.screens {
            windows[screen.vividID] = OverlayWindow(screen: screen)
        }
        buildMenu()
        refresh()
        showWindows()
    }

    // MARK: Menu
    // Tous les réglages sont des contrôles intégrés (vues) : contrairement aux entrées
    // de menu classiques, cliquer dessus ne ferme pas le menu.

    func viewItem(height: CGFloat, _ build: (NSView) -> Void) -> NSMenuItem {
        let v = NSView(frame: NSRect(x: 0, y: 0, width: menuWidth, height: height))
        build(v)
        let item = NSMenuItem()
        item.view = v
        return item
    }

    func label(_ text: String, size: CGFloat = 13) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .menuFont(ofSize: size)
        return l
    }

    func buildMenu() {
        let menu = NSMenu()
        valueLabels = [:]
        sliders = [:]
        screenChecks = [:]

        menu.addItem(viewItem(height: 32) { v in
            let l = label("Couleurs vives")
            l.font = .boldSystemFont(ofSize: 13)
            l.frame = NSRect(x: 20, y: 7, width: 160, height: 18)
            let sw = NSSwitch()
            sw.controlSize = .small
            sw.target = self
            sw.action = #selector(toggleMaster(_:))
            sw.sizeToFit()
            sw.frame.origin = NSPoint(x: menuWidth - 20 - sw.frame.width, y: 6)
            v.addSubview(l)
            v.addSubview(sw)
            masterSwitch = sw
        })

        for screen in NSScreen.screens {
            let id = screen.vividID
            let s = store.settings(for: id)
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: screen.localizedName))

            menu.addItem(viewItem(height: 24) { v in
                let cb = NSButton(checkboxWithTitle: "Activé sur cet écran", target: self,
                                  action: #selector(toggleScreen(_:)))
                cb.identifier = NSUserInterfaceItemIdentifier(id)
                cb.frame = NSRect(x: 18, y: 3, width: menuWidth - 36, height: 18)
                v.addSubview(cb)
                screenChecks[id] = cb
            })

            menu.addItem(viewItem(height: 48) { v in
                let title = label("Saturation")
                title.frame = NSRect(x: 20, y: 26, width: 140, height: 18)
                let value = label("", size: 12)
                value.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
                value.textColor = .secondaryLabelColor
                value.alignment = .right
                value.frame = NSRect(x: menuWidth - 92, y: 26, width: 72, height: 18)
                let slider = NSSlider(value: Double(s.saturation), minValue: 1.0, maxValue: 1.8,
                                      target: self, action: #selector(sliderMoved(_:)))
                slider.isContinuous = true
                slider.identifier = NSUserInterfaceItemIdentifier(id)
                slider.frame = NSRect(x: 18, y: 4, width: menuWidth - 36, height: 20)
                v.addSubview(title)
                v.addSubview(value)
                v.addSubview(slider)
                valueLabels[id] = value
                sliders[id] = slider
            })

            menu.addItem(viewItem(height: 30) { v in
                let seg = NSSegmentedControl(labels: presetValues.map { "\(Int(($0 * 100).rounded())) %" },
                                             trackingMode: .momentary, target: self,
                                             action: #selector(preset(_:)))
                seg.controlSize = .small
                seg.segmentDistribution = .fillEqually
                seg.identifier = NSUserInterfaceItemIdentifier(id)
                seg.frame = NSRect(x: 18, y: 5, width: menuWidth - 36, height: 20)
                v.addSubview(seg)
            })
        }

        menu.addItem(.separator())
        menu.addItem(viewItem(height: 24) { v in
            let cb = NSButton(checkboxWithTitle: "Ouvrir à la connexion", target: self,
                              action: #selector(toggleLogin(_:)))
            cb.frame = NSRect(x: 18, y: 3, width: menuWidth - 36, height: 18)
            v.addSubview(cb)
            loginCheck = cb
        })

        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Mises à jour · version \(Updater.currentVersion)"))
        menu.addItem(viewItem(height: 24) { v in
            let cb = NSButton(checkboxWithTitle: "Installer automatiquement", target: self,
                              action: #selector(toggleAutoUpdate(_:)))
            cb.frame = NSRect(x: 18, y: 3, width: menuWidth - 36, height: 18)
            cb.state = updater.autoInstall ? .on : .off
            v.addSubview(cb)
        })
        menu.addItem(viewItem(height: 30) { v in
            let l = label("", size: 12)
            l.textColor = .secondaryLabelColor
            l.lineBreakMode = .byTruncatingTail
            l.frame = NSRect(x: 20, y: 7, width: menuWidth - 140, height: 16)
            let b = NSButton(title: "Rechercher", target: self, action: #selector(updateButton(_:)))
            b.controlSize = .small
            b.bezelStyle = .rounded
            b.frame = NSRect(x: menuWidth - 118, y: 3, width: 100, height: 24)
            v.addSubview(l)
            v.addSubview(b)
            updateLabel = l
            updateButton = b
        })

        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quitter Vivid", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))

        statusItem.menu = menu
        refreshUpdateUI()
    }

    // MARK: Mises à jour

    func refreshUpdateUI() {
        let (text, button, enabled): (String, String, Bool) = {
            switch updater.state {
            case .idle: return ("", "Rechercher", true)
            case .checking: return ("Recherche…", "Rechercher", false)
            case .upToDate: return ("Vivid est à jour", "Rechercher", true)
            case .available(let v): return ("Version \(v) disponible", "Installer", true)
            case .installing(let v): return ("Installation de la \(v)…", "Installer", false)
            case .failed(let msg): return (msg, "Réessayer", true)
            }
        }()
        updateLabel?.stringValue = text
        updateLabel?.toolTip = text
        updateButton?.title = button
        updateButton?.isEnabled = enabled
    }

    @objc func toggleAutoUpdate(_ sender: NSButton) {
        updater.autoInstall = sender.state == .on
        if updater.autoInstall, case .available = updater.state { updater.install() }
    }

    @objc func updateButton(_ sender: NSButton) {
        if case .available = updater.state { updater.install() } else { updater.check() }
    }

    // MARK: Application des réglages

    func refresh() {
        let master = store.masterEnabled
        // Les fenêtres restent toujours affichées : les retirer/remettre pendant
        // que le menu est ouvert casse le suivi du curseur. On change seulement le filtre.
        for (id, w) in windows {
            let s = store.settings(for: id)
            w.apply(master && s.enabled ? s.saturation : 1.0)
            screenChecks[id]?.state = s.enabled ? .on : .off
            sliders[id]?.isEnabled = s.enabled
            valueLabels[id]?.stringValue = "\(Int((s.saturation * 100).rounded())) %"
        }
        masterSwitch?.state = master ? .on : .off
        loginCheck?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        statusItem?.button?.image = NSImage(systemSymbolName: master ? "drop.fill" : "drop",
                                            accessibilityDescription: "Vivid")
    }

    func update(_ id: String, _ change: (inout ScreenSettings) -> Void) {
        var s = store.settings(for: id)
        change(&s)
        store.set(s, for: id)
        refresh()
    }

    @objc func toggleMaster(_ sender: NSSwitch) {
        store.masterEnabled = sender.state == .on
        refresh()
    }

    @objc func toggleScreen(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue else { return }
        update(id) { $0.enabled = sender.state == .on }
    }

    @objc func sliderMoved(_ sender: NSSlider) {
        guard let id = sender.identifier?.rawValue else { return }
        let v = Float((sender.doubleValue * 100).rounded() / 100)
        guard v != store.settings(for: id).saturation else { return }
        update(id) { $0.saturation = v }
    }

    @objc func preset(_ sender: NSSegmentedControl) {
        guard let id = sender.identifier?.rawValue,
              presetValues.indices.contains(sender.selectedSegment) else { return }
        let v = presetValues[sender.selectedSegment]
        sliders[id]?.doubleValue = v
        update(id) { $0.saturation = Float(v); $0.enabled = true }
    }

    @objc func toggleLogin(_ sender: NSButton) {
        do {
            if sender.state == .on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            NSLog("Vivid login item: \(error)")
        }
        refresh()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
