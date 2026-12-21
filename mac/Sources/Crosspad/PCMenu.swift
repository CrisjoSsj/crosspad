import AppKit
import CrosspadCore

/// Menu lines for the laptop, kept in one place so the status menu only inserts them.
@MainActor
final class PCMenu {
    var onPair: (() -> Void)?
    var onAllow: ((Bool) -> Void)?
    var onForget: (() -> Void)?
    var onChooseMain: ((PCComputer) -> Void)?

    private let pairItem = NSMenuItem(title: "Emparejar una laptop…", action: #selector(pair(_:)), keyEquivalent: "")
    private let laptopItem = NSMenuItem(title: "Laptop", action: nil, keyEquivalent: "")
    private let statusItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let allowItem = NSMenuItem(
        title: "Permitir que controle esta Mac", action: #selector(toggleAllow(_:)), keyEquivalent: "")
    private let forgetItem = NSMenuItem(title: "Olvidar", action: #selector(forget(_:)), keyEquivalent: "")
    private let mainItem = NSMenuItem(title: "Equipo principal", action: nil, keyEquivalent: "")
    private let macItem = NSMenuItem(title: "Esta Mac", action: #selector(chooseMac(_:)), keyEquivalent: "")
    private let pcMainItem = NSMenuItem(title: "Laptop", action: #selector(choosePC(_:)), keyEquivalent: "")

    init() {
        pairItem.target = self
        allowItem.target = self
        forgetItem.target = self
        macItem.target = self
        pcMainItem.target = self
        statusItem.isEnabled = false
        let laptopMenu = NSMenu()
        laptopMenu.addItem(statusItem)
        laptopMenu.addItem(allowItem)
        laptopMenu.addItem(forgetItem)
        laptopItem.submenu = laptopMenu
        let mainMenu = NSMenu()
        // Otherwise AppKit enables every item whose target answers, even with the laptop away.
        mainMenu.autoenablesItems = false
        mainMenu.addItem(macItem)
        mainMenu.addItem(pcMainItem)
        mainItem.submenu = mainMenu
    }

    var items: [NSMenuItem] { [pairItem, laptopItem, mainItem] }

    func refresh(paired: Bool, name: String, status: String, allowsControl: Bool, main: PCComputer, connected: Bool) {
        pairItem.isHidden = paired
        laptopItem.isHidden = !paired
        laptopItem.title = name
        statusItem.title = status
        allowItem.state = allowsControl ? .on : .off
        pcMainItem.title = name
        macItem.state = main == .mac ? .on : .off
        pcMainItem.state = main == .pc ? .on : .off
        mainItem.isHidden = !paired
        pcMainItem.isEnabled = connected
        pcMainItem.toolTip = connected ? nil : "Sin conexión"
    }

    @objc private func pair(_ sender: NSMenuItem) { onPair?() }
    @objc private func toggleAllow(_ sender: NSMenuItem) { onAllow?(sender.state != .on) }
    @objc private func forget(_ sender: NSMenuItem) { onForget?() }
    @objc private func chooseMac(_ sender: NSMenuItem) { onChooseMain?(.mac) }
    @objc private func choosePC(_ sender: NSMenuItem) { onChooseMain?(.pc) }
}
