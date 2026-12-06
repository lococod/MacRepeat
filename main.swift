// Hold Auto Repeater - macOS version (Swift / AppKit, single file)
//
// Hold a mouse button OR a keyboard key and it repeats at that item's own speed.
//   - Mouse: Left, Right, Middle, Back (Mouse 4), Forward (Mouse 5), each with its own enable box + speed.
//   - Keys:  YOU choose them. Click "Add key", press any key, and it's added with its own speed slider.
//            Click a key's name to re-map it, "Remove" to delete it. Your list is saved between launches.
// F8 (or Control+Option+A) toggles everything on/off from anywhere.
// Lives in the menu bar; closing the window can keep it running there.
//
// Needs two macOS permissions (System Settings > Privacy & Security):
//   - Accessibility     -> to send clicks/keys (and to block macOS's own key auto-repeat)
//   - Input Monitoring  -> to see which button/key you're holding (and the hotkey) 

import Cocoa
import ApplicationServices

// MARK: - Constants

let buttonCount = 5
let buttonNames = ["Left button", "Right button", "Middle button", "Back (Mouse 4)", "Forward (Mouse 5)"]
let injectedMarker: Int64 = 0x41435453   // tags our own synthetic events so we can ignore them
let hotkeyF8Code = 100                   // F8 is reserved for the master toggle
let escapeCode = 53

// Modifiers we carry over onto repeated keys (Shift, Option, Caps Lock)
let repeatFlagMask: UInt64 = CGEventFlags.maskShift.rawValue |
                             CGEventFlags.maskAlternate.rawValue |
                             CGEventFlags.maskAlphaShift.rawValue

// Names for keys that don't have a printable character
let specialKeyNames: [Int: String] = [
    49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 117: "Fwd Delete", 76: "Enter (keypad)",
    123: "Left ←", 124: "Right →", 125: "Down ↓", 126: "Up ↑",
    115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
    122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6",
    98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12"
]

func keyName(_ code: Int, _ ev: NSEvent) -> String {
    if let n = specialKeyNames[code] { return n }
    if let c = ev.charactersIgnoringModifiers, let first = c.unicodeScalars.first, first.value > 32 {
        let text = c.uppercased()
        return ev.modifierFlags.contains(.numericPad) ? "Keypad " + text : text
    }
    return "Key \(code)"
}

// MARK: - Shared state (touched by the main thread, the event tap and the repeat thread)

struct KeySlot {
    var code: Int
    var label: String
    var enabled: Bool
    var cps: Int
    var held: Bool
    var flags: UInt64
}

final class Shared {
    struct Snapshot {
        var held: [Bool]
        var enabled: [Bool]
        var cps: [Int]
        var slots: [KeySlot]
        var master: Bool
        var mouseOn: Bool
        var keysOn: Bool
        var keyDelay: Double
        var windowKey: Bool
    }

    private let lock = NSLock()
    private var held = [Bool](repeating: false, count: buttonCount)
    private var enabled = [true, false, false, false, false]
    private var cps = [Int](repeating: 10, count: buttonCount)
    private var slots: [KeySlot] = []
    private var master = true
    private var mouseOn = true
    private var keysOn = true
    private var keyDelay = 0.25
    private var windowKey = false
    private var running = true

    func snapshot() -> Snapshot {
        lock.lock(); defer { lock.unlock() }
        return Snapshot(held: held, enabled: enabled, cps: cps, slots: slots,
                        master: master, mouseOn: mouseOn, keysOn: keysOn,
                        keyDelay: keyDelay, windowKey: windowKey)
    }

    // mouse
    func setHeld(_ i: Int, _ v: Bool) { lock.lock(); held[i] = v; lock.unlock() }
    func setEnabled(_ i: Int, _ v: Bool) { lock.lock(); enabled[i] = v; lock.unlock() }
    func setCps(_ i: Int, _ v: Int) { lock.lock(); cps[i] = v; lock.unlock() }

    // keys: the list itself (edited from the main thread)
    func addSlot(_ code: Int, _ label: String, cps: Int = 10, enabled: Bool = true) -> Bool {
        lock.lock(); defer { lock.unlock() }
        if slots.contains(where: { $0.code == code }) { return false }
        slots.append(KeySlot(code: code, label: label, enabled: enabled, cps: cps, held: false, flags: 0))
        return true
    }
    func removeSlot(at i: Int) {
        lock.lock(); defer { lock.unlock() }
        if i >= 0 && i < slots.count { slots.remove(at: i) }
    }
    func remapSlot(at i: Int, code: Int, label: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard i >= 0 && i < slots.count else { return false }
        for (j, s) in slots.enumerated() where j != i && s.code == code { return false }
        slots[i].code = code
        slots[i].label = label
        slots[i].held = false
        return true
    }
    func setSlotEnabled(at i: Int, _ v: Bool) {
        lock.lock(); defer { lock.unlock() }
        guard i >= 0 && i < slots.count else { return }
        slots[i].enabled = v
        if !v { slots[i].held = false }
    }
    func setSlotCps(at i: Int, _ v: Int) {
        lock.lock(); defer { lock.unlock() }
        if i >= 0 && i < slots.count { slots[i].cps = v }
    }
    func setKeyDelay(_ v: Double) { lock.lock(); keyDelay = v; lock.unlock() }

    // keys: live state (touched by the event tap)
    func setKeyHeld(_ code: Int, _ v: Bool, flags: UInt64 = 0) {
        lock.lock(); defer { lock.unlock() }
        if let i = slots.firstIndex(where: { $0.code == code }) {
            slots[i].held = v
            if v { slots[i].flags = flags }
        }
    }
    func isKeyHeld(_ code: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return slots.first(where: { $0.code == code })?.held ?? false
    }
    func keyArmed(_ code: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard master && keysOn && !windowKey else { return false }
        return slots.contains(where: { $0.code == code && $0.enabled })
    }

    // switches
    func setMaster(_ v: Bool) { lock.lock(); master = v; lock.unlock() }
    func setMouseOn(_ v: Bool) { lock.lock(); mouseOn = v; lock.unlock() }
    func setKeysOn(_ v: Bool) { lock.lock(); keysOn = v; lock.unlock() }
    func setWindowKey(_ v: Bool) { lock.lock(); windowKey = v; lock.unlock() }

    // forget "held" state (used when switching things off so nothing gets stuck)
    func clearHeld() {
        lock.lock()
        for i in 0..<buttonCount { held[i] = false }
        for i in 0..<slots.count { slots[i].held = false }
        lock.unlock()
    }

    func isRunning() -> Bool { lock.lock(); defer { lock.unlock() }; return running }
    func stop() { lock.lock(); running = false; lock.unlock() }
}

let shared = Shared()
var eventTap: CFMachPort?
var tapSource: CFRunLoopSource?
var tapIsActive = false          // true = tap can block events (needed to suppress macOS key auto-repeat)
var appDelegateRef: AppDelegate?

// MARK: - Event tap: watches the physical mouse + keyboard + hotkey

func bit(_ t: CGEventType) -> CGEventMask { return CGEventMask(1) << CGEventMask(t.rawValue) }

func tapCallback(proxy: CGEventTapProxy, type: CGEventType, event: CGEvent,
                 refcon: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>? {
    let passthrough = Unmanaged.passUnretained(event)

    // macOS switches taps off if they stall; turn it back on.
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        if let t = eventTap { CGEvent.tapEnable(tap: t, enable: true) }
        return passthrough
    }

    // Ignore the events we generated ourselves; only track the real mouse/keyboard.
    if event.getIntegerValueField(.eventSourceUserData) == injectedMarker ||
        event.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid()) {
        return passthrough
    }

    switch type {
    case .leftMouseDown:  shared.setHeld(0, true)
    case .leftMouseUp:    shared.setHeld(0, false)
    case .rightMouseDown: shared.setHeld(1, true)
    case .rightMouseUp:   shared.setHeld(1, false)
    case .otherMouseDown, .otherMouseUp:
        // 2 = middle, 3 = back (Mouse 4), 4 = forward (Mouse 5)
        let n = event.getIntegerValueField(.mouseEventButtonNumber)
        if n >= 2 && n <= 4 { shared.setHeld(Int(n), type == .otherMouseDown) }

    case .keyDown:
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        let auto = event.getIntegerValueField(.keyboardEventAutorepeat)
        let flags = event.flags

        // Global hotkey: F8 or Control+Option+A
        let isF8 = (code == hotkeyF8Code)
        let isCombo = (code == 0 && flags.contains(.maskControl) && flags.contains(.maskAlternate))
        if (isF8 || isCombo) && auto == 0 {
            DispatchQueue.main.async { appDelegateRef?.toggleMaster() }
        }

        // Key repeating (shortcuts with Command/Control are left alone)
        if !flags.contains(.maskCommand), !flags.contains(.maskControl), shared.keyArmed(code) {
            if auto != 0 {
                // Swallow macOS's own auto-repeat for keys we're repeating ourselves.
                return shared.isKeyHeld(code) ? nil : passthrough
            }
            shared.setKeyHeld(code, true, flags: flags.rawValue & repeatFlagMask)
        }

    case .keyUp:
        let code = Int(event.getIntegerValueField(.keyboardEventKeycode))
        shared.setKeyHeld(code, false)

    default:
        break
    }
    return passthrough
}

// MARK: - Repeat thread (clicks + keys)

final class Clicker {
    private let source: CGEventSource?
    private let downTypes: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .otherMouseDown, .otherMouseDown]
    private let upTypes: [CGEventType] = [.leftMouseUp, .rightMouseUp, .otherMouseUp, .otherMouseUp, .otherMouseUp]
    private let cgButtons: [CGMouseButton] = [.left, .right, .center, .center, .center]
    private let buttonNumbers: [Int64] = [0, 1, 2, 3, 4]

    init() {
        source = CGEventSource(stateID: .hidSystemState)
        source?.userData = injectedMarker
    }

    func start() {
        let t = Thread { [weak self] in self?.loop() }
        t.qualityOfService = .userInteractive
        t.start()
    }

    private func post(_ type: CGEventType, _ b: Int, _ location: CGPoint) {
        guard let ev = CGEvent(mouseEventSource: source, mouseType: type,
                               mouseCursorPosition: location, mouseButton: cgButtons[b]) else { return }
        ev.setIntegerValueField(.mouseEventButtonNumber, value: buttonNumbers[b])
        ev.setIntegerValueField(.mouseEventClickState, value: 1)
        ev.setIntegerValueField(.eventSourceUserData, value: injectedMarker)
        ev.post(tap: .cghidEventTap)
    }

    private func click(_ b: Int) {
        let location = CGEvent(source: nil)?.location ?? CGPoint.zero
        // The physical press is already down: release + re-press = one click.
        post(upTypes[b], b, location)
        post(downTypes[b], b, location)
    }

    private func typeKey(_ code: Int, _ flagBits: UInt64) {
        for down in [true, false] {
            guard let ev = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down) else { continue }
            ev.flags = CGEventFlags(rawValue: flagBits)
            ev.setIntegerValueField(.eventSourceUserData, value: injectedMarker)
            ev.post(tap: .cghidEventTap)
        }
    }

    private func loop() {
        var next = [Double](repeating: 0, count: buttonCount)
        var keyNext = [Int: Double]()
        while shared.isRunning() {
            let now = ProcessInfo.processInfo.systemUptime
            let s = shared.snapshot()
            // Don't repeat anything while our own window is focused (so sliders can be dragged).
            let active = s.master && !s.windowKey

            for b in 0..<buttonCount {
                let interval = 1.0 / Double(max(1, s.cps[b]))
                if active && s.mouseOn && s.enabled[b] && s.held[b] {
                    if now >= next[b] {
                        click(b)
                        next[b] += interval
                        if next[b] < now { next[b] = now + interval }   // fell behind; don't burst
                    }
                } else {
                    next[b] = now + interval   // first auto-click comes one interval after the press
                }
            }

            for slot in s.slots {
                let interval = 1.0 / Double(max(1, slot.cps))
                if active && s.keysOn && slot.enabled && slot.held {
                    var n = keyNext[slot.code] ?? (now + s.keyDelay)
                    if now >= n {
                        typeKey(slot.code, slot.flags)
                        n += interval
                        if n < now { n = now + interval }
                    }
                    keyNext[slot.code] = n
                } else {
                    keyNext[slot.code] = now + s.keyDelay   // first repeat comes after the start delay
                }
            }
            usleep(1000)
        }
    }
}

// MARK: - UI

final class FlippedView: NSView {
    override var isFlipped: Bool { return true }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    var masterBox: NSButton!
    var statusLabel: NSTextField!
    var tabControl: NSSegmentedControl!
    var keysPane: FlippedView!
    var mousePane: FlippedView!
    var keysOnBox: NSButton!
    var mouseOnBox: NSButton!
    var trayBox: NSButton!
    var permLabel: NSTextField!

    // keys tab
    var addKeyButton: NSButton!
    var keyHintLabel: NSTextField!
    var keyScroll: NSScrollView!
    var keyListView: FlippedView!
    var keySpeedLabels: [NSTextField] = []
    var delayValueLabel: NSTextField!
    var delaySlider: NSSlider!
    var captureMonitor: Any?
    var captureTarget: Int?          // nil = adding a new key, otherwise the row being re-mapped
    let defaultHint = "Click “Add key”, then press any key. Click a key's name to change it."

    // mouse tab
    var rowChecks: [NSButton] = []
    var rowSliders: [NSSlider] = []
    var rowLabels: [NSTextField] = []

    // menu bar
    var statusItem: NSStatusItem!
    var menuMasterItem: NSMenuItem!
    var menuKeysItem: NSMenuItem!
    var menuMouseItem: NSMenuItem!
    var iconOn: NSImage!
    var iconOff: NSImage!

    let clicker = Clicker()

    func applicationDidFinishLaunching(_ notification: Notification) {
        appDelegateRef = self
        buildMainMenu()
        buildWindow()
        buildStatusItem()
        loadSettings()
        setMaster(true)
        setKeysOn(true)
        setMouseOn(true)
        rebuildKeyList()
        showMainWindow()

        // Ask for permissions (macOS shows its own prompts the first time).
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        _ = CGRequestListenEventAccess()
        refreshPermissions()
        Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshPermissions()
        }

        clicker.start()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { return false }

    func applicationWillTerminate(_ notification: Notification) {
        shared.stop()
        removeTap()
    }

    // ---- saved settings (key list + start delay) ----
    func saveSettings() {
        let s = shared.snapshot()
        let list: [[String: Any]] = s.slots.map {
            ["code": $0.code, "label": $0.label, "enabled": $0.enabled, "cps": $0.cps]
        }
        UserDefaults.standard.set(list, forKey: "keySlots")
        UserDefaults.standard.set(s.keyDelay, forKey: "keyDelay")
    }

    func loadSettings() {
        let d = UserDefaults.standard
        if let list = d.array(forKey: "keySlots") as? [[String: Any]] {
            for item in list {
                guard let code = item["code"] as? Int, let label = item["label"] as? String else { continue }
                if code == hotkeyF8Code { continue }
                let cps = item["cps"] as? Int ?? 10
                let on = item["enabled"] as? Bool ?? true
                _ = shared.addSlot(code, label, cps: min(100, max(1, cps)), enabled: on)
            }
        }
        if d.object(forKey: "keyDelay") != nil {
            let sec = min(1.0, max(0.05, d.double(forKey: "keyDelay")))
            shared.setKeyDelay(sec)
            delaySlider.doubleValue = sec * 1000
            delayValueLabel.stringValue = "\(Int((sec * 1000).rounded())) ms"
        }
    }

    // ---- window ----
    func buildWindow() {
        let W: CGFloat = 400
        let H: CGFloat = 562
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: W, height: H),
                         styleMask: [.titled, .closable, .miniaturizable],
                         backing: .buffered, defer: false)
        w.title = "Hold Auto Repeater"
        w.isReleasedWhenClosed = false
        w.level = .floating            // stays on top
        w.delegate = self
        w.center()
        let content = FlippedView(frame: NSRect(x: 0, y: 0, width: W, height: H))
        w.contentView = content
        window = w

        masterBox = NSButton(checkboxWithTitle: "Master switch (F8 or ⌃⌥A)", target: self, action: #selector(masterToggled(_:)))
        masterBox.frame = NSRect(x: 16, y: 14, width: 260, height: 20)
        masterBox.state = .on
        content.addSubview(masterBox)

        statusLabel = NSTextField(labelWithString: "ACTIVE")
        statusLabel.frame = NSRect(x: 286, y: 14, width: 98, height: 20)
        statusLabel.alignment = .right
        statusLabel.font = NSFont.boldSystemFont(ofSize: 13)
        content.addSubview(statusLabel)

        tabControl = NSSegmentedControl(labels: ["Keys", "Mouse"], trackingMode: .selectOne,
                                        target: self, action: #selector(tabChanged(_:)))
        tabControl.frame = NSRect(x: 16, y: 44, width: 368, height: 24)
        tabControl.selectedSegment = 0
        content.addSubview(tabControl)

        keysPane = FlippedView(frame: NSRect(x: 0, y: 80, width: W, height: 352))
        mousePane = FlippedView(frame: NSRect(x: 0, y: 80, width: W, height: 352))
        mousePane.isHidden = true
        content.addSubview(keysPane)
        content.addSubview(mousePane)
        buildKeysPane()
        buildMousePane()

        trayBox = NSButton(checkboxWithTitle: "Closing the window keeps it in the menu bar",
                           target: nil, action: nil)
        trayBox.frame = NSRect(x: 16, y: 440, width: 368, height: 20)
        trayBox.state = .on
        content.addSubview(trayBox)

        permLabel = NSTextField(wrappingLabelWithString: "")
        permLabel.frame = NSRect(x: 16, y: 468, width: 368, height: 48)
        permLabel.font = NSFont.systemFont(ofSize: 11)
        content.addSubview(permLabel)

        let axButton = NSButton(title: "Accessibility…", target: self, action: #selector(openAccessibility))
        axButton.frame = NSRect(x: 16, y: 522, width: 180, height: 26)
        content.addSubview(axButton)

        let imButton = NSButton(title: "Input Monitoring…", target: self, action: #selector(openInputMonitoring))
        imButton.frame = NSRect(x: 204, y: 522, width: 180, height: 26)
        content.addSubview(imButton)
    }

    func smallButton(_ title: String, x: CGFloat, y: CGFloat, w: CGFloat, action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.frame = NSRect(x: x, y: y, width: w, height: 24)
        b.bezelStyle = .rounded
        b.controlSize = .small
        b.font = NSFont.systemFont(ofSize: 11)
        return b
    }

    // ---- keys tab ----
    func buildKeysPane() {
        keysOnBox = NSButton(checkboxWithTitle: "Repeat keys while held", target: self, action: #selector(keysOnToggled(_:)))
        keysOnBox.frame = NSRect(x: 16, y: 4, width: 240, height: 20)
        keysOnBox.state = .on
        keysPane.addSubview(keysOnBox)

        addKeyButton = NSButton(title: "Add key", target: self, action: #selector(addKeyClicked))
        addKeyButton.frame = NSRect(x: 264, y: 2, width: 120, height: 24)
        addKeyButton.bezelStyle = .rounded
        keysPane.addSubview(addKeyButton)

        keyHintLabel = NSTextField(labelWithString: defaultHint)
        keyHintLabel.frame = NSRect(x: 16, y: 28, width: 368, height: 16)
        keyHintLabel.font = NSFont.systemFont(ofSize: 10.5)
        keyHintLabel.textColor = .secondaryLabelColor
        keysPane.addSubview(keyHintLabel)

        keyScroll = NSScrollView(frame: NSRect(x: 16, y: 48, width: 368, height: 238))
        keyScroll.hasVerticalScroller = true
        keyScroll.autohidesScrollers = true
        keyScroll.borderType = .bezelBorder
        keyScroll.drawsBackground = false
        keyListView = FlippedView(frame: NSRect(x: 0, y: 0, width: 349, height: 238))
        keyScroll.documentView = keyListView
        keysPane.addSubview(keyScroll)

        let delayLabel = NSTextField(labelWithString: "Delay before repeating starts")
        delayLabel.frame = NSRect(x: 16, y: 296, width: 230, height: 20)
        delayLabel.font = NSFont.boldSystemFont(ofSize: 12)
        keysPane.addSubview(delayLabel)

        delayValueLabel = NSTextField(labelWithString: "250 ms")
        delayValueLabel.frame = NSRect(x: 246, y: 296, width: 138, height: 20)
        delayValueLabel.alignment = .right
        delayValueLabel.textColor = .secondaryLabelColor
        keysPane.addSubview(delayValueLabel)

        delaySlider = NSSlider(value: 250, minValue: 50, maxValue: 1000,
                               target: self, action: #selector(delayChanged(_:)))
        delaySlider.frame = NSRect(x: 16, y: 320, width: 368, height: 20)
        delaySlider.isContinuous = true
        keysPane.addSubview(delaySlider)
    }

    func rebuildKeyList() {
        keyListView.subviews.forEach { $0.removeFromSuperview() }
        keySpeedLabels = []
        let slots = shared.snapshot().slots
        let width = keyScroll.contentSize.width
        let rowH: CGFloat = 56
        let height = max(keyScroll.contentSize.height, CGFloat(slots.count) * rowH + 6)
        keyListView.frame = NSRect(x: 0, y: 0, width: width, height: height)

        if slots.isEmpty {
            let empty = NSTextField(labelWithString: "No keys yet. Click “Add key”, then press the key you want to repeat.")
            empty.frame = NSRect(x: 8, y: 10, width: width - 16, height: 32)
            empty.lineBreakMode = .byWordWrapping
            empty.maximumNumberOfLines = 2
            empty.textColor = .secondaryLabelColor
            keyListView.addSubview(empty)
            return
        }

        for (i, slot) in slots.enumerated() {
            let y = CGFloat(i) * rowH + 6

            let check = NSButton(checkboxWithTitle: "", target: self, action: #selector(slotToggled(_:)))
            check.frame = NSRect(x: 4, y: y, width: 22, height: 22)
            check.tag = i
            check.state = slot.enabled ? .on : .off
            keyListView.addSubview(check)

            let nameBtn = smallButton(slot.label, x: 28, y: y - 1, w: 104, action: #selector(remapClicked(_:)))
            nameBtn.tag = i
            nameBtn.toolTip = "Click, then press a key to change it"
            keyListView.addSubview(nameBtn)

            let label = NSTextField(labelWithString: "\(slot.cps) presses/sec")
            label.frame = NSRect(x: 140, y: y + 2, width: 110, height: 18)
            label.font = NSFont.systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            keyListView.addSubview(label)
            keySpeedLabels.append(label)

            let remove = smallButton("Remove", x: width - 84, y: y - 1, w: 76, action: #selector(removeClicked(_:)))
            remove.tag = i
            keyListView.addSubview(remove)

            let slider = NSSlider(value: Double(slot.cps), minValue: 1, maxValue: 100,
                                  target: self, action: #selector(slotSliderChanged(_:)))
            slider.frame = NSRect(x: 4, y: y + 26, width: width - 12, height: 20)
            slider.tag = i
            slider.isContinuous = true
            keyListView.addSubview(slider)
        }
    }

    @objc func slotToggled(_ sender: NSButton) {
        shared.setSlotEnabled(at: sender.tag, sender.state == .on)
        saveSettings()
    }

    @objc func slotSliderChanged(_ sender: NSSlider) {
        let v = Int(sender.doubleValue.rounded())
        shared.setSlotCps(at: sender.tag, v)
        if sender.tag < keySpeedLabels.count { keySpeedLabels[sender.tag].stringValue = "\(v) presses/sec" }
        saveSettings()
    }

    @objc func removeClicked(_ sender: NSButton) {
        endCapture()
        shared.removeSlot(at: sender.tag)
        saveSettings()
        rebuildKeyList()
    }

    @objc func delayChanged(_ sender: NSSlider) {
        let ms = Int(sender.doubleValue.rounded())
        shared.setKeyDelay(Double(ms) / 1000.0)
        delayValueLabel.stringValue = "\(ms) ms"
        saveSettings()
    }

    // ---- "press a key to map it" ----
    @objc func addKeyClicked() {
        if captureMonitor != nil { endCapture(); return }   // click again to cancel
        beginCapture(target: nil)
    }

    @objc func remapClicked(_ sender: NSButton) {
        beginCapture(target: sender.tag)
    }

    func beginCapture(target: Int?) {
        endCapture()
        captureTarget = target
        addKeyButton.title = "Cancel"
        keyHintLabel.stringValue = target == nil
            ? "Press the key you want to add…  (Esc to cancel)"
            : "Press the new key for this row…  (Esc to cancel)"
        keyHintLabel.textColor = .systemOrange
        captureMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] ev in
            self?.handleCapture(ev)
            return nil   // swallow the key while we're listening
        }
    }

    func endCapture() {
        if let m = captureMonitor { NSEvent.removeMonitor(m) }
        captureMonitor = nil
        captureTarget = nil
        addKeyButton?.title = "Add key"
        keyHintLabel?.stringValue = defaultHint
        keyHintLabel?.textColor = .secondaryLabelColor
    }

    func handleCapture(_ ev: NSEvent) {
        let code = Int(ev.keyCode)
        if code == escapeCode { endCapture(); return }
        if code == hotkeyF8Code {
            keyHintLabel.stringValue = "F8 is the master toggle - pick a different key.  (Esc to cancel)"
            return
        }
        let label = keyName(code, ev)
        let ok: Bool
        if let row = captureTarget {
            ok = shared.remapSlot(at: row, code: code, label: label)
        } else {
            ok = shared.addSlot(code, label)
        }
        if !ok {
            keyHintLabel.stringValue = "\(label) is already in the list - pick a different key.  (Esc to cancel)"
            return
        }
        endCapture()
        saveSettings()
        rebuildKeyList()
    }

    // ---- mouse tab ----
    func buildMousePane() {
        mouseOnBox = NSButton(checkboxWithTitle: "Repeat mouse clicks while held", target: self, action: #selector(mouseOnToggled(_:)))
        mouseOnBox.frame = NSRect(x: 16, y: 4, width: 280, height: 20)
        mouseOnBox.state = .on
        mousePane.addSubview(mouseOnBox)

        for i in 0..<buttonCount {
            let y = CGFloat(34 + i * 62)

            let check = NSButton(checkboxWithTitle: buttonNames[i], target: self, action: #selector(rowToggled(_:)))
            check.frame = NSRect(x: 16, y: y, width: 200, height: 20)
            check.tag = i
            check.state = (i == 0) ? .on : .off
            mousePane.addSubview(check)
            rowChecks.append(check)

            let label = NSTextField(labelWithString: "10 clicks/sec")
            label.frame = NSRect(x: 216, y: y, width: 168, height: 20)
            label.alignment = .right
            label.textColor = .secondaryLabelColor
            mousePane.addSubview(label)
            rowLabels.append(label)

            let slider = NSSlider(value: 10, minValue: 1, maxValue: 100,
                                  target: self, action: #selector(sliderChanged(_:)))
            slider.frame = NSRect(x: 16, y: y + 24, width: 368, height: 20)
            slider.tag = i
            slider.isContinuous = true
            mousePane.addSubview(slider)
            rowSliders.append(slider)
        }
    }

    @objc func rowToggled(_ sender: NSButton) {
        shared.setEnabled(sender.tag, sender.state == .on)
    }

    @objc func sliderChanged(_ sender: NSSlider) {
        let v = Int(sender.doubleValue.rounded())
        shared.setCps(sender.tag, v)
        rowLabels[sender.tag].stringValue = "\(v) clicks/sec"
    }

    // ---- shared UI actions ----
    @objc func tabChanged(_ sender: NSSegmentedControl) {
        endCapture()
        keysPane.isHidden = (sender.selectedSegment != 0)
        mousePane.isHidden = (sender.selectedSegment != 1)
    }

    @objc func masterToggled(_ sender: NSButton) { setMaster(sender.state == .on) }
    @objc func keysOnToggled(_ sender: NSButton) { setKeysOn(sender.state == .on) }
    @objc func mouseOnToggled(_ sender: NSButton) { setMouseOn(sender.state == .on) }

    @objc func openAccessibility() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    @objc func openInputMonitoring() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!)
    }

    // ---- close button: hide to menu bar, or quit (depends on the checkbox) ----
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if trayBox.state == .on {
            hideMainWindow()
        } else {
            NSApp.terminate(nil)
        }
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) { shared.setWindowKey(true) }
    func windowDidResignKey(_ notification: Notification) { shared.setWindowKey(false) }

    func hideMainWindow() {
        endCapture()
        window.orderOut(nil)
        shared.setWindowKey(false)
    }

    @objc func showMainWindow() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // ---- switches ----
    func setMaster(_ on: Bool) {
        shared.setMaster(on)
        shared.clearHeld()
        masterBox.state = on ? .on : .off
        statusLabel.stringValue = on ? "ACTIVE" : "PAUSED"
        statusLabel.textColor = on ? NSColor.systemGreen : NSColor.systemRed
        menuMasterItem?.state = on ? .on : .off
        statusItem?.button?.image = on ? iconOn : iconOff
        statusItem?.button?.toolTip = "Hold Auto Repeater - " + (on ? "ACTIVE" : "PAUSED")
    }

    func toggleMaster() {
        setMaster(!shared.snapshot().master)
    }

    func setKeysOn(_ on: Bool) {
        shared.setKeysOn(on)
        shared.clearHeld()
        keysOnBox?.state = on ? .on : .off
        menuKeysItem?.state = on ? .on : .off
    }

    func setMouseOn(_ on: Bool) {
        shared.setMouseOn(on)
        shared.clearHeld()
        mouseOnBox?.state = on ? .on : .off
        menuMouseItem?.state = on ? .on : .off
    }

    @objc func menuToggleMaster() { toggleMaster() }
    @objc func menuToggleKeys() { setKeysOn(!shared.snapshot().keysOn) }
    @objc func menuToggleMouse() { setMouseOn(!shared.snapshot().mouseOn) }
    @objc func quitApp() { NSApp.terminate(nil) }

    // ---- menu bar icon ----
    func makeIcon(_ color: NSColor) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            NSColor.white.setFill()
            let p = NSBezierPath()
            p.move(to: NSPoint(x: 6, y: 14))
            p.line(to: NSPoint(x: 6, y: 4))
            p.line(to: NSPoint(x: 8.6, y: 6.4))
            p.line(to: NSPoint(x: 10.4, y: 2.6))
            p.line(to: NSPoint(x: 12, y: 3.4))
            p.line(to: NSPoint(x: 10.2, y: 7.2))
            p.line(to: NSPoint(x: 13.6, y: 7.2))
            p.close()
            p.fill()
            return true
        }
        img.isTemplate = false
        return img
    }

    func buildStatusItem() {
        iconOn = makeIcon(NSColor.systemGreen)
        iconOff = makeIcon(NSColor.systemRed)

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        let menu = NSMenu()
        let show = NSMenuItem(title: "Show window", action: #selector(showMainWindow), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        menu.addItem(NSMenuItem.separator())

        menuMasterItem = NSMenuItem(title: "Active (F8)", action: #selector(menuToggleMaster), keyEquivalent: "")
        menuMasterItem.target = self
        menu.addItem(menuMasterItem)

        menuKeysItem = NSMenuItem(title: "Key repeating", action: #selector(menuToggleKeys), keyEquivalent: "")
        menuKeysItem.target = self
        menu.addItem(menuKeysItem)

        menuMouseItem = NSMenuItem(title: "Mouse repeating", action: #selector(menuToggleMouse), keyEquivalent: "")
        menuMouseItem.target = self
        menu.addItem(menuMouseItem)

        menu.addItem(NSMenuItem.separator())
        let quit = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
    }

    // Cmd+Q support (the app has no Dock icon, but the menu still handles shortcuts)
    func buildMainMenu() {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit Hold Auto Repeater",
                                   action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
    }

    // ---- permissions + event tap ----
    func removeTap() {
        if let t = eventTap { CGEvent.tapEnable(tap: t, enable: false) }
        if let s = tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), s, .commonModes) }
        eventTap = nil
        tapSource = nil
        tapIsActive = false
    }

    func installTap() {
        removeTap()
        let mask = bit(.leftMouseDown) | bit(.leftMouseUp) | bit(.rightMouseDown) | bit(.rightMouseUp) |
                   bit(.otherMouseDown) | bit(.otherMouseUp) | bit(.keyDown) | bit(.keyUp)

        // Prefer an active tap (can block macOS's own key auto-repeat); fall back to listen-only.
        var tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                    options: .defaultTap, eventsOfInterest: mask,
                                    callback: tapCallback, userInfo: nil)
        tapIsActive = (tap != nil)
        if tap == nil {
            tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                    options: .listenOnly, eventsOfInterest: mask,
                                    callback: tapCallback, userInfo: nil)
        }
        guard let t = tap else { return }
        eventTap = t
        let src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, t, 0)
        tapSource = src
        CFRunLoopAddSource(CFRunLoopGetMain(), src, .commonModes)
        CGEvent.tapEnable(tap: t, enable: true)
    }

    func refreshPermissions() {
        let accessibility = AXIsProcessTrusted()
        let listen = CGPreflightListenEventAccess()
        if listen && (eventTap == nil || (!tapIsActive && accessibility)) { installTap() }

        var missing: [String] = []
        if !accessibility { missing.append("Accessibility") }
        if !listen { missing.append("Input Monitoring") }

        if missing.isEmpty && eventTap != nil && tapIsActive {
            permLabel.stringValue = "Permissions OK. Hold a key or mouse button in any other app to repeat it."
            permLabel.textColor = NSColor.secondaryLabelColor
        } else if missing.isEmpty && eventTap != nil {
            permLabel.stringValue = "Mouse repeating is ready. Key repeating needs the app to be reopened once so macOS applies Accessibility."
            permLabel.textColor = NSColor.systemOrange
        } else if missing.isEmpty {
            permLabel.stringValue = "Permissions granted - quit and reopen the app once so macOS applies them."
            permLabel.textColor = NSColor.systemOrange
        } else {
            permLabel.stringValue = "Needs permission: " + missing.joined(separator: " + ") +
                ". Turn this app on in System Settings > Privacy & Security (buttons below), then reopen it if it doesn't respond."
            permLabel.textColor = NSColor.systemRed
        }
    }
}

// MARK: - Entry point

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // menu bar app: no Dock icon
app.run()
