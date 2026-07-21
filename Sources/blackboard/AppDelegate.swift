import Cocoa
import Combine
import SwiftUI
import IOKit.hid
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow!
    private var statusItem: NSStatusItem!

    private var hotKeyRef: EventHotKeyRef?
    private var hotKeyRefF5: EventHotKeyRef?
    private var mosaicWindow: NSWindow?
    private var tabsCancellable: AnyCancellable?
    private var mosaicCancellable: AnyCancellable?
    private var localKeyMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        buildWindow()
        buildStatusBar()
        registerGlobalHotKey()
        registerServices()
        installLocalKeyMonitor()
        toggleWindow()
    }

    private func registerServices() {
        NSApp.registerServicesMenuSendTypes([.string, .rtf], returnTypes: [.string, .rtf])
        NSUpdateDynamicServices()
    }

    private func buildMainMenu() {
        let mainMenu = NSMenu()

        // Application menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About blackboard", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let servicesItem = appMenu.addItem(withTitle: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        servicesItem.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide blackboard", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit blackboard", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        // File menu
        let fileMenuItem = NSMenuItem()
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        let newTabItem = fileMenu.addItem(withTitle: "New Tab", action: #selector(newTab), keyEquivalent: "t")
        newTabItem.target = self
        let newCanvasItem = fileMenu.addItem(withTitle: "New Canvas Tab", action: #selector(newCanvasTab), keyEquivalent: "t")
        newCanvasItem.keyEquivalentModifierMask = [.command, .shift]
        newCanvasItem.target = self
        let closeTabItem = fileMenu.addItem(withTitle: "Close Tab", action: #selector(closeTab), keyEquivalent: "w")
        closeTabItem.target = self
        fileMenuItem.submenu = fileMenu

        // Edit menu
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let pasteMatch = editMenu.addItem(withTitle: "Paste and Match Style", action: Selector(("pasteAsPlainText:")), keyEquivalent: "v")
        pasteMatch.keyEquivalentModifierMask = [.command, .option, .shift]
        editMenu.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(.separator())

        let findMenuItem = editMenu.addItem(withTitle: "Find", action: nil, keyEquivalent: "")
        let findMenu = NSMenu(title: "Find")
        let find = findMenu.addItem(withTitle: "Find…", action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: "f")
        find.tag = NSTextFinder.Action.showFindInterface.rawValue
        let findNext = findMenu.addItem(withTitle: "Find Next", action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: "g")
        findNext.tag = NSTextFinder.Action.nextMatch.rawValue
        let findPrev = findMenu.addItem(withTitle: "Find Previous", action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: "g")
        findPrev.tag = NSTextFinder.Action.previousMatch.rawValue
        findPrev.keyEquivalentModifierMask = [.command, .shift]
        let useSelection = findMenu.addItem(withTitle: "Use Selection for Find", action: #selector(NSResponder.performTextFinderAction(_:)), keyEquivalent: "e")
        useSelection.tag = NSTextFinder.Action.setSearchString.rawValue
        findMenuItem.submenu = findMenu

        let spellingMenuItem = editMenu.addItem(withTitle: "Spelling and Grammar", action: nil, keyEquivalent: "")
        let spellingMenu = NSMenu(title: "Spelling and Grammar")
        spellingMenu.addItem(withTitle: "Show Spelling and Grammar", action: #selector(NSText.showGuessPanel(_:)), keyEquivalent: ":")
        spellingMenu.addItem(withTitle: "Check Document Now", action: #selector(NSText.checkSpelling(_:)), keyEquivalent: ";")
        spellingMenuItem.submenu = spellingMenu

        let substitutionsItem = editMenu.addItem(withTitle: "Substitutions", action: nil, keyEquivalent: "")
        let substitutionsMenu = NSMenu(title: "Substitutions")
        substitutionsMenu.addItem(withTitle: "Smart Quotes", action: #selector(NSTextView.toggleAutomaticQuoteSubstitution(_:)), keyEquivalent: "")
        substitutionsMenu.addItem(withTitle: "Smart Dashes", action: #selector(NSTextView.toggleAutomaticDashSubstitution(_:)), keyEquivalent: "")
        substitutionsMenu.addItem(withTitle: "Text Replacement", action: #selector(NSTextView.toggleAutomaticTextReplacement(_:)), keyEquivalent: "")
        substitutionsItem.submenu = substitutionsMenu

        editMenuItem.submenu = editMenu

        // Window menu
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        for i in 1...9 {
            let item = windowMenu.addItem(withTitle: "Show Tab \(i)", action: #selector(selectTabByIndex(_:)), keyEquivalent: "\(i)")
            item.target = self
            item.tag = i
        }
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
        NSApp.windowsMenu = windowMenu
    }

    private func buildWindow() {
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.center()
        window.title = "blackboard"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.isMovableByWindowBackground = true
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true

        let initialFrame = NSRect(x: 0, y: 0, width: 720, height: 520)

        let blur = NSVisualEffectView(frame: initialFrame)
        blur.blendingMode = .behindWindow
        blur.material = .underWindowBackground
        blur.state = .active
        blur.autoresizingMask = [.width, .height]

        let tint = NSView(frame: initialFrame)
        tint.wantsLayer = true
        tint.layer?.backgroundColor = NSColor(calibratedRed: 0.05, green: 0.07, blue: 0.10, alpha: 0.15).cgColor
        tint.autoresizingMask = [.width, .height]

        let hosting = NSHostingView(rootView: BlackboardView())
        hosting.frame = initialFrame
        hosting.autoresizingMask = [.width, .height]

        blur.addSubview(tint)
        blur.addSubview(hosting)
        window.contentView = blur

        installTitlebarTabs()
    }

    private func installTitlebarTabs() {
        let host = NSHostingView(rootView: TitlebarTabBar())

        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = host
        accessory.layoutAttribute = .right
        window.addTitlebarAccessoryViewController(accessory)

        let resize = { [weak host] in
            guard let host else { return }
            host.layoutSubtreeIfNeeded()
            host.frame.size = host.fittingSize
        }
        resize()
        tabsCancellable = TabStore.shared.$tabs
            .sink { _ in DispatchQueue.main.async { resize() } }
    }

    private func buildStatusBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.title = "▓"
        statusItem.button?.toolTip = "blackboard — press F1 to toggle"
        let menu = NSMenu()
        menu.addItem(withTitle: "Toggle", action: #selector(toggleFromMenu), keyEquivalent: "").target = self
        menu.addItem(.separator())

        let header = menu.addItem(withTitle: "Shortcuts", action: nil, keyEquivalent: "")
        header.isEnabled = false

        let shortcuts: [(String, String)] = [
            ("Bold", "⌃B"),
            ("Italic", "⌃I"),
            ("Strikethrough", "⌃S"),
            ("Bullet List", "⌘⇧7"),
            ("Checklist", "⌘⇧L"),
            ("Toggle Checkbox", "⌘⇧U"),
            ("White", "⌃1"),
            ("Blue", "⌃2"),
            ("Yellow", "⌃3"),
            ("Pink", "⌃4"),
            ("New Tab", "⌘T"),
            ("New Canvas Tab", "⌘⇧T"),
            ("Close Tab", "⌘W"),
        ]
        for (title, hint) in shortcuts {
            let item = menu.addItem(withTitle: "\(title)\t\(hint)", action: nil, keyEquivalent: "")
            item.isEnabled = false
        }

        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    @objc private func toggleFromMenu() { toggleWindow() }

    @objc private func newTab() { TabStore.shared.newTab() }
    @objc private func newCanvasTab() { TabStore.shared.newCanvasTab() }

    @objc private func closeTab() {
        let store = TabStore.shared
        let tab = store.tabs.first { $0.id == store.activeID }
        let hasContent: Bool
        if tab?.kind == .canvas {
            let url = TabStore.strokesURL(for: store.activeID)
            hasContent = ((try? Data(contentsOf: url))?.count ?? 0) > 2
        } else {
            let url = TabStore.fileURL(for: store.activeID)
            hasContent = !((try? String(contentsOf: url, encoding: .utf8)) ?? "").isEmpty
        }
        if hasContent {
            let alert = NSAlert()
            alert.messageText = "Close this tab?"
            alert.informativeText = "The tab's content will be deleted."
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Close Tab")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        store.closeActiveTab()
    }

    @objc private func selectTabByIndex(_ sender: NSMenuItem) {
        TabStore.shared.selectTab(at: sender.tag - 1)
    }

    func toggleWindow() {
        if window.isVisible {
            window.orderOut(nil)
        } else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func registerGlobalHotKey() {
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, eventRef, userData -> OSStatus in
                guard let userData, let eventRef else { return noErr }
                let delegate = Unmanaged<AppDelegate>.fromOpaque(userData).takeUnretainedValue()
                var hkID = EventHotKeyID()
                GetEventParameter(
                    eventRef,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &hkID
                )
                DispatchQueue.main.async {
                    if hkID.id == 2 {
                        delegate.toggleMosaic()
                    } else {
                        delegate.toggleWindow()
                    }
                }
                return noErr
            },
            1,
            &eventSpec,
            Unmanaged.passUnretained(self).toOpaque(),
            nil
        )

        let hotKeyID = EventHotKeyID(signature: OSType(0x424B4244), id: 1) // 'BKBD'
        RegisterEventHotKey(
            UInt32(kVK_F1),
            0,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )

        let mosaicKeyID = EventHotKeyID(signature: OSType(0x424B4244), id: 2)
        RegisterEventHotKey(
            UInt32(kVK_F5),
            0,
            mosaicKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRefF5
        )
    }

    private func installLocalKeyMonitor() {
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53, TabStore.shared.showMosaic { // Escape
                self?.dismissMosaic()
                return nil
            }
            return event
        }
    }

    func toggleMosaic() {
        if TabStore.shared.showMosaic {
            dismissMosaic()
        } else {
            showMosaicWindow()
        }
    }

    private func showMosaicWindow() {
        guard let screen = NSScreen.main else { return }
        TabStore.shared.showMosaic = true

        let mw = NSWindow(
            contentRect: screen.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        mw.level = .statusBar
        mw.isOpaque = false
        mw.backgroundColor = .clear
        mw.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        mw.ignoresMouseEvents = false

        let blur = NSVisualEffectView(frame: screen.frame)
        blur.blendingMode = .behindWindow
        blur.material = .fullScreenUI
        blur.state = .active
        blur.autoresizingMask = [.width, .height]

        let hosting = NSHostingView(rootView: MosaicView())
        hosting.frame = screen.frame
        hosting.autoresizingMask = [.width, .height]

        blur.addSubview(hosting)
        mw.contentView = blur
        mw.setFrame(screen.frame, display: true)
        mw.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        mosaicWindow = mw

        mosaicCancellable = TabStore.shared.$showMosaic
            .dropFirst()
            .filter { !$0 }
            .sink { [weak self] _ in self?.dismissMosaic() }
    }

    private func dismissMosaic() {
        TabStore.shared.showMosaic = false
        mosaicCancellable = nil
        mosaicWindow?.orderOut(nil)
        mosaicWindow = nil
        if !window.isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
