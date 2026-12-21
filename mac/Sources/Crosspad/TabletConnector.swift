import Foundation
import CrosspadCore

/// Opens, drops and retries the tablet link. USB accessory first, then adb.
@MainActor
final class TabletConnector {
    private static let reconnectDelay: Duration = .seconds(3)
    /// How often automatic mode looks for a cable that appeared while on Wi-Fi.
    private static let cableWatchInterval: Duration = .seconds(2)

    private let adb: Adb
    private let preferences: Preferences
    private(set) var connection: TabletConnection?
    /// Identifies the current connection attempt so late callbacks from an old one are ignored.
    private(set) var generation = 0
    private(set) var connecting = false
    /// Last Wi-Fi identity failure, so the arrangement window can say why the tablet is unused.
    private(set) var lastConnectError: Error?
    /// Edge loss while scrcpy or the input server is still starting; applied when the attempt ends.
    private var pendingLoss = PendingLinkLoss()
    private var reconnectTask: Task<Void, Never>?
    private var cableWatchTask: Task<Void, Never>?

    var onConnected: ((TabletConnection, Int) -> Void)?
    var onFailed: ((Error, Int) -> Void)?
    var onLost: ((String, Int) -> Void)?
    var onHelper: ((HelperEvent, Int) -> Void)?
    var onClipboard: ((String) -> Void)?
    var macHasCursor: (() -> Bool)?
    var sharingIsOn: (() -> Bool)?
    /// Reconnect and cable switch go through the device so the menu still says it is searching.
    var retryConnect: (() -> Void)?
    var onSwitchToCable: (() -> Void)?

    init(adb: Adb, preferences: Preferences) {
        self.adb = adb
        self.preferences = preferences
    }

    func startCableWatch() {
        cableWatchTask?.cancel()
        cableWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: TabletConnector.cableWatchInterval)
                guard !Task.isCancelled else { return }
                self?.moveToCableIfIdle()
            }
        }
    }

    func stopCableWatch() {
        cableWatchTask?.cancel()
        cableWatchTask = nil
    }

    func connect() {
        guard sharingIsOn?() == true, !connecting, connection == nil else { return }
        connecting = true
        generation += 1
        pendingLoss.reset()
        let attempt = generation
        let adb = self.adb
        let lastWirelessAddress = preferences.lastWirelessAddress
        let lastWirelessSerial = preferences.lastWirelessSerial
        let smoothness = preferences.wifiSmoothness
        let mode = preferences.linkMode
        Task.detached { [weak self] in
            let lost: @Sendable (String) -> Void = { reason in
                DispatchQueue.main.async { self?.linkLost(reason, attempt: attempt) }
            }
            let onEvent: @Sendable (HelperEvent) -> Void = { event in
                DispatchQueue.main.async { self?.onHelper?(event, attempt) }
            }
            do {
                let connection = try Self.open(
                    mode: mode, adb: adb, lastWirelessAddress: lastWirelessAddress,
                    lastWirelessSerial: lastWirelessSerial, smoothness: smoothness,
                    onEvent: onEvent, onLost: lost,
                    onClipboard: { text in DispatchQueue.main.async { self?.onClipboard?(text) } })
                DispatchQueue.main.async { self?.finished(connection, attempt: attempt) }
            } catch {
                DispatchQueue.main.async { self?.failed(error, attempt: attempt) }
            }
        }
    }

    func connected(_ connection: TabletConnection, attempt: Int) -> Bool {
        guard attempt == generation else {
            Task.detached { connection.stop() }
            return false
        }
        connecting = false
        lastConnectError = nil
        self.connection = connection
        return true
    }

    func takePendingLoss(attempt: Int) -> String? {
        guard attempt == generation else { return nil }
        return pendingLoss.reason
    }

    func failed(_ error: Error, attempt: Int) {
        guard attempt == generation else { return }
        connecting = false
        lastConnectError = error
        onFailed?(error, attempt)
        scheduleReconnect()
    }

    func linkLost(_ reason: String, attempt: Int) {
        guard attempt == generation else { return }
        guard let old = connection else {
            pendingLoss.record(reason)
            return
        }
        Log.app.error("Link lost: \(reason, privacy: .public)")
        // Handle the loss while the link can still release buttons, keys and touchpad contacts.
        onLost?(reason, attempt)
        connection = nil
        generation += 1
        Task.detached { old.stop() }
        scheduleReconnect()
    }

    /// Drops the current attempt so a late callback cannot revive it or change the status text.
    func stopLink() {
        reconnectTask?.cancel()
        reconnectTask = nil
        generation += 1
        connecting = false
        pendingLoss.reset()
        let old = connection
        connection = nil
        if let old {
            Task.detached { old.stop() }
        }
    }

    func scheduleReconnect() {
        reconnectTask?.cancel()
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: TabletConnector.reconnectDelay)
            guard !Task.isCancelled else { return }
            self?.retryConnect?()
        }
    }

    /// Automatic mode takes the cable only while the Mac has the cursor, never mid-crossing.
    func moveToCableIfIdle() {
        guard connection?.isWireless == true else { return }
        guard TabletLinkChooser.shouldMoveToCable(
            mode: preferences.linkMode,
            usingWireless: connection?.isWireless == true,
            cablePresent: UsbAccessoryConnection.cableTabletPresent(),
            macHasCursor: macHasCursor?() == true),
            !connecting
        else { return }
        onSwitchToCable?()
    }

    /// Opens exactly one link for the chosen mode. Wi-Fi only never touches USB accessory mode.
    nonisolated private static func open(
        mode: TabletLinkMode, adb: Adb, lastWirelessAddress: String?, lastWirelessSerial: String?,
        smoothness: WifiSmoothness,
        onEvent: @escaping @Sendable (HelperEvent) -> Void, onLost: @escaping @Sendable (String) -> Void,
        onClipboard: @escaping @Sendable (String) -> Void
    ) throws -> TabletConnection {
        let cablePresent = mode != .wifiOnly && UsbAccessoryConnection.cableTabletPresent()
        if TabletLinkChooser.choose(
            mode: mode, cablePresent: cablePresent, devices: [], preferredWireless: nil) == .usbAccessory,
            let usb = try connectOverUSB(onEvent: onEvent, onLost: onLost) {
            return usb
        }
        let hasKey = TabletKeyStore.load() != nil
        func devices() -> [AdbDevice] { (try? TabletLinks.devices(adb: adb)) ?? [] }
        func chooseAdb() -> TabletLinkChoice {
            TabletLinkChooser.choose(
                mode: mode, cablePresent: false, devices: devices(),
                preferredWireless: lastWirelessSerial, hasKey: hasKey)
        }
        var choice = chooseAdb()
        if choice == .unavailable, mode != .cableOnly, hasKey {
            TabletLinks.reconnectKnownWireless(
                adb: adb, serial: lastWirelessSerial, address: lastWirelessAddress)
            choice = chooseAdb()
        }
        if case .adb(let serial) = choice, !AdbDevices.isWireless(serial) {
            return try connectOverAdb(
                adb: adb, serial: serial, smoothness: smoothness,
                onEvent: onEvent, onLost: onLost, onClipboard: onClipboard)
        }
        let candidates = TabletLinkChooser.wirelessCandidates(
            mode: mode, devices: devices(), preferredWireless: lastWirelessSerial, hasKey: hasKey)
        var lastAuthError: Error?
        for serial in candidates {
            do {
                return try connectOverAdb(
                    adb: adb, serial: serial, smoothness: smoothness,
                    onEvent: onEvent, onLost: onLost, onClipboard: onClipboard)
            } catch {
                lastAuthError = error
            }
        }
        if let lastAuthError { throw lastAuthError }
        if !hasKey, mode != .cableOnly { throw EdgeLinkError.noKey }
        throw TabletLinksError.noTablet
    }

    nonisolated private static func connectOverUSB(
        onEvent: @escaping @Sendable (HelperEvent) -> Void, onLost: @escaping @Sendable (String) -> Void
    ) throws -> TabletConnection? {
        let usb = UsbAccessoryConnection()
        do {
            try usb.start(onEvent: onEvent, onLost: onLost)
            return usb
        } catch let error as UsbAccessoryError where error == .noTablet || error == .busy {
            Log.app.notice("USB accessory not used: \(error.description, privacy: .public)")
            usb.stop()
            return nil
        } catch {
            usb.stop()
            throw error
        }
    }

    nonisolated private static func connectOverAdb(
        adb: Adb, serial: String, smoothness: WifiSmoothness,
        onEvent: @escaping @Sendable (HelperEvent) -> Void, onLost: @escaping @Sendable (String) -> Void,
        onClipboard: @escaping @Sendable (String) -> Void
    ) throws -> TabletConnection {
        let links = TabletLinks(adb: adb, serial: serial)
        do {
            try links.start(
                smoothness: smoothness, onEvent: onEvent, onLost: onLost, onClipboard: onClipboard)
            return links
        } catch {
            links.stop()
            throw error
        }
    }

    private func finished(_ connection: TabletConnection, attempt: Int) {
        onConnected?(connection, attempt)
    }
}
