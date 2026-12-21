import AppKit
import CrosspadCore

/// Menu bar icon: shows what Crosspad is doing, the tablet settings and the way to quit.
@MainActor
final class StatusMenu: NSObject {
    var onSharingChange: ((Bool) -> Void)?
    var onArrange: (() -> Void)?
    var onSpeedChange: ((PointerSpeed) -> Void)?
    var onCommandRoleChange: ((CommandRole) -> Void)?
    var onSmoothnessChange: ((WifiSmoothness) -> Void)?
    var onLinkModeChange: ((TabletLinkMode) -> Void)?

    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let stateItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let shareItem = NSMenuItem(
        title: "Compartir mouse y teclado con la tablet", action: #selector(toggleSharing(_:)), keyEquivalent: "")
    private var speedItems: [PointerSpeed: NSMenuItem] = [:]
    private var roleItems: [CommandRole: NSMenuItem] = [:]
    private var smoothnessItems: [WifiSmoothness: NSMenuItem] = [:]
    private var linkModeItems: [TabletLinkMode: NSMenuItem] = [:]
    private var menu: NSMenu?
    private var pcItems: [NSMenuItem] = []

    init(speed: PointerSpeed, commandRole: CommandRole, smoothness: WifiSmoothness, enabled: Bool,
         linkMode: TabletLinkMode) {
        super.init()
        item.button?.image = MenuBarIcon.image()
        let menu = NSMenu()
        stateItem.isEnabled = false
        menu.addItem(stateItem)
        shareItem.target = self
        menu.addItem(shareItem)
        menu.addItem(.separator())
        let arrangeItem = NSMenuItem(title: "Ordenar equipos…", action: #selector(openArrange(_:)), keyEquivalent: "")
        arrangeItem.target = self
        menu.addItem(arrangeItem)
        self.menu = menu
        menu.addItem(submenu(title: "Conexión con la tablet", items: TabletLinkMode.allCases.map { mode in
            let entry = NSMenuItem(title: Self.title(for: mode), action: #selector(chooseLinkMode(_:)), keyEquivalent: "")
            entry.representedObject = mode.rawValue
            linkModeItems[mode] = entry
            return entry
        }))
        menu.addItem(submenu(title: "Velocidad del cursor en la tablet", items: PointerSpeed.allCases.map { speed in
            let entry = NSMenuItem(title: Self.title(for: speed), action: #selector(chooseSpeed(_:)), keyEquivalent: "")
            entry.representedObject = speed.rawValue
            speedItems[speed] = entry
            return entry
        }))
        menu.addItem(submenu(title: "Tecla Comando (⌘) en la tablet", items: CommandRole.allCases.map { role in
            let entry = NSMenuItem(title: Self.title(for: role), action: #selector(chooseRole(_:)), keyEquivalent: "")
            entry.representedObject = role.rawValue
            roleItems[role] = entry
            return entry
        }))
        menu.addItem(submenu(title: "Fluidez por Wi‑Fi", items: WifiSmoothness.allCases.map { level in
            let entry = NSMenuItem(title: Self.title(for: level), action: #selector(chooseSmoothness(_:)), keyEquivalent: "")
            entry.representedObject = level.rawValue
            smoothnessItems[level] = entry
            return entry
        }))
        menu.addItem(guideItem())
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(
            title: "Salir de Crosspad", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        setSharingEnabled(enabled)
        mark(speed: speed)
        mark(role: commandRole)
        mark(smoothness: smoothness)
        mark(linkMode: linkMode)
    }

    /// Laptop lines live in `PCMenu`. This only puts them under Ordenar equipos.
    func setPCItems(_ items: [NSMenuItem]) {
        guard let menu else { return }
        for item in pcItems { menu.removeItem(item) }
        pcItems = items
        let index = menu.indexOfItem(withTitle: "Ordenar equipos…")
        for (offset, item) in items.enumerated() {
            menu.insertItem(item, at: index + 1 + offset)
        }
    }

    func show(_ text: String) {
        stateItem.title = text
        item.button?.toolTip = text
    }

    func setSharingEnabled(_ enabled: Bool) {
        shareItem.state = enabled ? .on : .off
        item.button?.appearsDisabled = !enabled
    }

    @objc private func toggleSharing(_ sender: NSMenuItem) {
        let enabled = sender.state != .on
        setSharingEnabled(enabled)
        onSharingChange?(enabled)
    }

    @objc private func openArrange(_ sender: NSMenuItem) {
        onArrange?()
    }

    @objc private func chooseSpeed(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let speed = PointerSpeed(rawValue: raw) else { return }
        mark(speed: speed)
        onSpeedChange?(speed)
    }

    @objc private func chooseRole(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let role = CommandRole(rawValue: raw) else { return }
        mark(role: role)
        onCommandRoleChange?(role)
    }

    @objc private func chooseSmoothness(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let level = WifiSmoothness(rawValue: raw) else { return }
        mark(smoothness: level)
        onSmoothnessChange?(level)
    }

    @objc private func chooseLinkMode(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = TabletLinkMode(rawValue: raw) else { return }
        mark(linkMode: mode)
        onLinkModeChange?(mode)
    }

    func mark(linkMode: TabletLinkMode) {
        for (candidate, entry) in linkModeItems {
            entry.state = candidate == linkMode ? .on : .off
        }
    }

    private func mark(smoothness: WifiSmoothness) {
        for (candidate, entry) in smoothnessItems {
            entry.state = candidate == smoothness ? .on : .off
        }
    }

    private func mark(speed: PointerSpeed) {
        for (candidate, entry) in speedItems {
            entry.state = candidate == speed ? .on : .off
        }
    }

    private func mark(role: CommandRole) {
        for (candidate, entry) in roleItems {
            entry.state = candidate == role ? .on : .off
        }
    }

    /// Reference of what each Mac shortcut does on the tablet in the "Como en la Mac" mode.
    /// HyperOS's own guide lists its Task-key shortcuts, which Crosspad translates.
    private static let guide: [(keys: String, action: String)] = [
        ("⌘C  ⌘X  ⌘V", "Copiar, cortar, pegar (también entre Mac y tablet)"),
        ("⌘Z  ⌘⇧Z", "Deshacer, rehacer"),
        ("⌘A", "Seleccionar todo"),
        ("⌘Tab", "Apps recientes"),
        ("⌘H", "Pantalla de inicio"),
        ("⌘Q", "Cerrar la app"),
        ("⌃⌘Q", "Bloquear la tablet"),
        ("⌘⇧3  ⌘⇧4", "Captura completa, captura parcial"),
        ("fn N", "Notificaciones"),
        ("fn C", "Centro de control"),
        ("⌥E y vocal  ⌥N y N", "Acentos y ñ, como en la Mac"),
        ("⌃⌥Esc", "Devolver el cursor a la Mac"),
    ]

    private func guideItem() -> NSMenuItem {
        let items = Self.guide.map { entry -> NSMenuItem in
            let item = NSMenuItem(title: "\(entry.keys)   \(entry.action)", action: nil, keyEquivalent: "")
            item.isEnabled = false
            return item
        }
        return submenu(title: "Atajos en la tablet (modo Mac)", items: items)
    }

    private func submenu(title: String, items: [NSMenuItem]) -> NSMenuItem {
        let parent = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        for entry in items {
            entry.target = self
            menu.addItem(entry)
        }
        parent.submenu = menu
        return parent
    }

    private static func title(for speed: PointerSpeed) -> String {
        switch speed {
        case .verySlow: "Muy lenta"
        case .slow: "Lenta"
        case .standard: "Normal"
        case .fast: "Rápida"
        case .veryFast: "Muy rápida"
        }
    }

    private static func title(for smoothness: WifiSmoothness) -> String {
        switch smoothness {
        case .responsive: "Respuesta rápida (10 ms)"
        case .balanced: "Equilibrado (40 ms)"
        case .smooth: "Muy suave, como pantalla extendida (80 ms)"
        }
    }

    private static func title(for mode: TabletLinkMode) -> String {
        switch mode {
        case .automatic: "Automática (cable primero)"
        case .cableOnly: "Solo cable"
        case .wifiOnly: "Solo Wi‑Fi"
        }
    }

    private static func title(for role: CommandRole) -> String {
        switch role {
        case .mac: "Como en la Mac (⌘C copia, ⌘Tab apps recientes)"
        case .task: "Tecla Tarea de Xiaomi (⌘ igual que en HyperOS)"
        }
    }
}
