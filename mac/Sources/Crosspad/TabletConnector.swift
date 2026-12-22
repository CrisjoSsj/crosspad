import Foundation
import Network
import CrosspadCore

/// Opens, drops and retries the tablet link. USB accessory first, then a live adb mouse, then the helper app.
@MainActor
final class TabletConnector {
    private static let reconnectDelay: Duration = .seconds(3)
    /// How often automatic mode looks for a cable that appeared while on Wi-Fi.
    private static let cableWatchInterval: Duration = .seconds(2)

    private let adb: Adb?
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
    private var connectTask: Task<Void, Never>?
    /// In-flight Wi-Fi search; `stopLink` cancels the browse and the connection being opened.
    private var wifiAttempt: TabletWifiAttempt?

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

    init(adb: Adb?, preferences: Preferences) {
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
        let lastTabletWifiHost = preferences.lastTabletWifiHost
        let smoothness = preferences.wifiSmoothness
        let mode = preferences.linkMode
        let wifiAttempt = TabletWifiAttempt()
        self.wifiAttempt = wifiAttempt
        connectTask = Task.detached { [weak self] in
            let lost: @Sendable (String) -> Void = { reason in
                DispatchQueue.main.async { self?.linkLost(reason, attempt: attempt) }
            }
            let onEvent: @Sendable (HelperEvent) -> Void = { event in
                DispatchQueue.main.async { self?.onHelper?(event, attempt) }
            }
            do {
                let connection = try Self.open(
                    mode: mode, adb: adb, lastWirelessAddress: lastWirelessAddress,
                    lastWirelessSerial: lastWirelessSerial, lastTabletWifiHost: lastTabletWifiHost,
                    smoothness: smoothness, wifiAttempt: wifiAttempt,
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
    /// The browse and the connection being opened stop too: a late proof must not replace a newer link.
    func stopLink() {
        reconnectTask?.cancel()
        reconnectTask = nil
        connectTask?.cancel()
        connectTask = nil
        wifiAttempt?.cancel()
        wifiAttempt = nil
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
    /// A missing adb never blocks the helper's own Wi-Fi link.
    nonisolated private static func open(
        mode: TabletLinkMode, adb: Adb?, lastWirelessAddress: String?, lastWirelessSerial: String?,
        lastTabletWifiHost: String?,
        smoothness: WifiSmoothness, wifiAttempt: TabletWifiAttempt,
        onEvent: @escaping @Sendable (HelperEvent) -> Void, onLost: @escaping @Sendable (String) -> Void,
        onClipboard: @escaping @Sendable (String) -> Void
    ) throws -> TabletConnection {
        let cablePresent = mode != .wifiOnly && UsbAccessoryConnection.cableTabletPresent()
        if TabletLinkChooser.choose(
            mode: mode, cablePresent: cablePresent, devices: [], preferredWireless: nil) == .usbAccessory,
            let usb = try connectOverUSB(onEvent: onEvent, onLost: onLost) {
            return usb
        }
        let hasKey = TabletKeyStore.hasKey
        func devices() -> [AdbDevice] {
            guard let adb else { return [] }
            return (try? TabletLinks.devices(adb: adb)) ?? []
        }
        if let adb {
            let choice = TabletLinkChooser.choose(
                mode: mode, cablePresent: false, devices: devices(),
                preferredWireless: lastWirelessSerial, hasKey: hasKey)
            if case .adb(let serial) = choice, !AdbDevices.isWireless(serial) {
                return try connectOverAdb(
                    adb: adb, serial: serial, smoothness: smoothness,
                    onEvent: onEvent, onLost: onLost, onClipboard: onClipboard)
            }
        }
        if mode == .cableOnly { throw TabletLinksError.noTablet }
        if !hasKey { throw EdgeLinkError.noKey }

        var lastAuthError: Error?
        if let adb {
            let alreadyUp = TabletLinkChooser.wirelessCandidates(
                mode: mode, devices: devices(), preferredWireless: lastWirelessSerial, hasKey: hasKey)
            for serial in alreadyUp {
                do {
                    return try connectOverAdb(
                        adb: adb, serial: serial, smoothness: smoothness,
                        onEvent: onEvent, onLost: onLost, onClipboard: onClipboard)
                } catch {
                    lastAuthError = error
                }
            }
        }

        do {
            return try connectOverAppWifi(
                lastHost: lastTabletWifiHost, smoothness: smoothness, attempt: wifiAttempt,
                onEvent: onEvent, onLost: onLost)
        } catch let error as TabletWifiError where error == .localNetworkDenied {
            throw error
        } catch let error as TabletWifiError where error == .noKey || error == .proofFailed {
            lastAuthError = error
        } catch {
            if lastAuthError == nil { lastAuthError = error }
        }

        if let adb {
            TabletLinks.reconnectKnownWireless(
                adb: adb, serial: lastWirelessSerial, address: lastWirelessAddress)
            let afterReconnect = TabletLinkChooser.wirelessCandidates(
                mode: mode, devices: devices(), preferredWireless: lastWirelessSerial, hasKey: hasKey)
            for serial in afterReconnect {
                do {
                    return try connectOverAdb(
                        adb: adb, serial: serial, smoothness: smoothness,
                        onEvent: onEvent, onLost: onLost, onClipboard: onClipboard)
                } catch {
                    lastAuthError = error
                }
            }
        }
        if let lastAuthError { throw lastAuthError }
        throw TabletLinksError.noTablet
    }

    /// Last known address first, then announced helpers. A stranger that fails the proof is skipped.
    /// The whole search stays inside `TabletWifiSearch.totalSeconds`.
    nonisolated private static func connectOverAppWifi(
        lastHost: String?, smoothness: WifiSmoothness, attempt: TabletWifiAttempt,
        onEvent: @escaping @Sendable (HelperEvent) -> Void, onLost: @escaping @Sendable (String) -> Void
    ) throws -> TabletConnection {
        guard let key = TabletKeyStore.load() else { throw TabletWifiError.noKey }
        var lastError: Error = TabletWifiError.noTablet
        var proofFailure: Error?
        var triedHosts: Set<String> = []
        let deadline = Date().addingTimeInterval(TabletWifiSearch.totalSeconds)

        if let lastHost, !lastHost.isEmpty {
            try throwIfCancelled(attempt)
            let timeout = TabletWifiSearch.limit(
                forLastHost: true, remaining: deadline.timeIntervalSinceNow)
            if timeout > 0 {
                let connection = TabletWifiConnection(
                    host: lastHost, port: TabletWifiAuth.port, key: key, smoothness: smoothness)
                if let opened = try tryAppWifi(
                    connection, timeout: timeout, attempt: attempt,
                    onEvent: onEvent, onLost: onLost,
                    lastError: &lastError, proofFailure: &proofFailure)
                {
                    return opened
                }
                triedHosts.insert(lastHost)
                if let host = connection.reachedHost { triedHosts.insert(host) }
            }
        }

        try throwIfCancelled(attempt)
        let browseSeconds = min(
            TabletWifiAuth.browseSeconds, max(0, deadline.timeIntervalSinceNow))
        let endpoints: [NWEndpoint]
        if browseSeconds > 0 {
            let browse = TabletWifiDiscovery.Browse()
            attempt.track(browse)
            do {
                endpoints = try browse.run(seconds: browseSeconds)
            } catch let error as TabletWifiError where error == .localNetworkDenied {
                throw error
            } catch {
                endpoints = []
            }
            attempt.clearBrowse()
        } else {
            endpoints = []
        }

        for endpoint in endpoints.prefix(TabletWifiSearch.announcedCap) {
            try throwIfCancelled(attempt)
            let timeout = TabletWifiSearch.limit(
                forLastHost: false, remaining: deadline.timeIntervalSinceNow)
            guard timeout > 0 else { break }
            if triedHosts.contains(where: { host in
                if case .hostPort(let endpointHost, _) = endpoint {
                    return "\(endpointHost)" == host
                }
                return false
            }) {
                continue
            }
            let connection = TabletWifiConnection(endpoint: endpoint, key: key, smoothness: smoothness)
            if let opened = try tryAppWifi(
                connection, timeout: timeout, attempt: attempt,
                onEvent: onEvent, onLost: onLost,
                lastError: &lastError, proofFailure: &proofFailure)
            {
                return opened
            }
            if let host = connection.reachedHost { triedHosts.insert(host) }
        }
        try throwIfCancelled(attempt)
        if let proofFailure { throw proofFailure }
        throw lastError
    }

    /// Starts one helper connection. Local-network denial stops the search; a proof failure is kept
    /// even if a later host is simply missing. Cancel stops this connection before it can become trusted.
    nonisolated private static func tryAppWifi(
        _ connection: TabletWifiConnection,
        timeout: TimeInterval,
        attempt: TabletWifiAttempt,
        onEvent: @escaping @Sendable (HelperEvent) -> Void,
        onLost: @escaping @Sendable (String) -> Void,
        lastError: inout Error,
        proofFailure: inout Error?
    ) throws -> TabletConnection? {
        attempt.track(connection)
        defer { attempt.clearOpening() }
        do {
            try throwIfCancelled(attempt)
            try connection.start(timeout: timeout, onEvent: onEvent, onLost: onLost)
            if attempt.isCancelled {
                connection.stop()
                throw TabletWifiError.noTablet
            }
            return connection
        } catch let error as TabletWifiError where error == .localNetworkDenied {
            connection.stop()
            throw error
        } catch let error as TabletWifiError where error == .noKey || error == .proofFailed {
            proofFailure = error
            lastError = error
            connection.stop()
            return nil
        } catch {
            lastError = error
            connection.stop()
            if attempt.isCancelled { throw TabletWifiError.noTablet }
            return nil
        }
    }

    nonisolated private static func throwIfCancelled(_ attempt: TabletWifiAttempt) throws {
        if attempt.isCancelled { throw TabletWifiError.noTablet }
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

/// Lets `stopLink` cancel a Wi-Fi search that is still browsing or opening a connection.
final class TabletWifiAttempt: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var opening: TabletWifiConnection?
    private var browse: TabletWifiDiscovery.Browse?

    var isCancelled: Bool { lock.withLock { cancelled } }

    func cancel() {
        lock.lock()
        cancelled = true
        let opening = self.opening
        let browse = self.browse
        lock.unlock()
        browse?.cancel()
        opening?.stop()
    }

    func track(_ connection: TabletWifiConnection) {
        lock.lock()
        if cancelled {
            lock.unlock()
            connection.stop()
            return
        }
        opening = connection
        lock.unlock()
    }

    func track(_ browse: TabletWifiDiscovery.Browse) {
        lock.lock()
        if cancelled {
            lock.unlock()
            browse.cancel()
            return
        }
        self.browse = browse
        lock.unlock()
    }

    func clearOpening() {
        lock.withLock { opening = nil }
    }

    func clearBrowse() {
        lock.withLock { browse = nil }
    }
}
