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

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    let defaults = UserDefaults.standard
    var statusItem: NSStatusItem!
    var windows: [OverlayWindow] = []
    var slider: NSSlider!
    var valueLabel: NSTextField!
    var toggleItem: NSMenuItem!
    var loginItem: NSMenuItem!

    var enabled: Bool {
        get { defaults.object(forKey: "enabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "enabled"); refresh() }
    }
    var saturation: Float {
        get { defaults.object(forKey: "saturation") as? Float ?? 1.35 }
        set { defaults.set(newValue, forKey: "saturation"); refresh() }
    }

    func applicationDidFinishLaunching(_ n: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        buildMenu()
        rebuildWindows()
        NotificationCenter.default.addObserver(self, selector: #selector(rebuildWindows),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(rebuildWindows),
            name: NSWorkspace.didWakeNotification, object: nil)
    }

    func buildMenu() {
        let menu = NSMenu()

        toggleItem = NSMenuItem(title: "Couleurs vives", action: #selector(toggle), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)
        menu.addItem(.separator())

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 48))
        let title = NSTextField(labelWithString: "Saturation")
        title.font = .menuFont(ofSize: 13)
        title.frame = NSRect(x: 20, y: 26, width: 120, height: 18)
        valueLabel = NSTextField(labelWithString: "")
        valueLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        valueLabel.textColor = .secondaryLabelColor
        valueLabel.alignment = .right
        valueLabel.frame = NSRect(x: 150, y: 26, width: 72, height: 18)
        slider = NSSlider(value: Double(saturation), minValue: 1.0, maxValue: 1.8,
                          target: self, action: #selector(sliderMoved))
        slider.isContinuous = true
        slider.frame = NSRect(x: 18, y: 4, width: 206, height: 20)
        container.addSubview(title)
        container.addSubview(valueLabel)
        container.addSubview(slider)
        let sliderItem = NSMenuItem()
        sliderItem.view = container
        menu.addItem(sliderItem)

        let presets = NSMenuItem(title: "Préréglages", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (name, v) in [("Léger (115 %)", 1.15), ("Vif (135 %)", 1.35), ("Très vif (150 %)", 1.5)] {
            let it = NSMenuItem(title: name, action: #selector(preset(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = v
            sub.addItem(it)
        }
        presets.submenu = sub
        menu.addItem(presets)
        menu.addItem(.separator())

        loginItem = NSMenuItem(title: "Ouvrir à la connexion", action: #selector(toggleLogin), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quitter Vivid", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quit)

        statusItem.menu = menu
        refresh()
    }

    @objc func rebuildWindows() {
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map { OverlayWindow(screen: $0) }
        refresh()
        windows.forEach { $0.orderFrontRegardless(); PrivateSpace.add($0) }
    }

    func refresh() {
        let s = saturation
        // Les fenêtres restent toujours affichées : les retirer/remettre pendant
        // que le menu est ouvert casse le suivi du curseur. On change seulement le filtre.
        for w in windows { w.apply(enabled ? s : 1.0) }
        toggleItem?.state = enabled ? .on : .off
        valueLabel?.stringValue = "\(Int((s * 100).rounded())) %"
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
        if let b = statusItem?.button {
            b.image = NSImage(systemSymbolName: enabled ? "drop.fill" : "drop",
                              accessibilityDescription: "Vivid")
        }
    }

    @objc func toggle() { enabled.toggle() }

    @objc func sliderMoved() {
        let v = Float((slider.doubleValue * 100).rounded() / 100)
        if v != saturation { saturation = v }
    }

    @objc func preset(_ sender: NSMenuItem) {
        guard let v = sender.representedObject as? Double else { return }
        slider.doubleValue = v
        saturation = Float(v)
        if !enabled { enabled = true }
    }

    @objc func toggleLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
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
