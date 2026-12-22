import Testing
@testable import CrosspadCore

@Suite("Choosing cable or Wi-Fi for the tablet")
struct TabletLinkChooserTests {
    private let cable = AdbDevice(serial: "0123456789ab", state: "device")
    private let otherCable = AdbDevice(serial: "aaaaaaaaaaaa", state: "device")
    private let wifi = AdbDevice(serial: "192.168.1.50:40367", state: "device")
    private let otherWifi = AdbDevice(serial: "192.168.1.77:38881", state: "device")
    private let tlsWifi = AdbDevice(
        serial: "adb-0123456789ab-TnSdi9._adb-tls-connect._tcp", state: "device")
    private let unauthorizedCable = AdbDevice(serial: "0123456789ab", state: "unauthorized")
    private let unauthorizedWifi = AdbDevice(serial: "192.168.1.50:40367", state: "unauthorized")
    private let offlineWifi = AdbDevice(serial: "192.168.1.50:40367", state: "offline")

    @Test("The plain cable goes first, before adb is even asked")
    func cableNeedsNoAdb() {
        for mode in [TabletLinkMode.automatic, .cableOnly] {
            #expect(TabletLinkChooser.choose(
                mode: mode, cablePresent: true, devices: [], preferredWireless: nil) == .usbAccessory)
            #expect(TabletLinkChooser.choose(
                mode: mode, cablePresent: true, devices: [cable, wifi], preferredWireless: wifi.serial) == .usbAccessory)
        }
    }

    @Test("Automatic uses the cable through adb when USB accessory could not open it")
    func automaticPrefersCableAdb() {
        #expect(TabletLinkChooser.choose(
            mode: .automatic, cablePresent: false, devices: [wifi, cable],
            preferredWireless: wifi.serial, hasKey: true) == .adb(serial: cable.serial))
    }

    @Test("Automatic uses USB accessory when the cable is present and adb does not hold it")
    func automaticUsesUsbWhenCableFree() {
        #expect(TabletLinkChooser.choose(
            mode: .automatic, cablePresent: true, devices: [wifi],
            preferredWireless: wifi.serial, hasKey: true) == .usbAccessory)
    }

    @Test("Automatic uses Wi-Fi when there is no cable")
    func automaticUsesWifiWithoutCable() {
        #expect(TabletLinkChooser.choose(
            mode: .automatic, cablePresent: false, devices: [wifi],
            preferredWireless: wifi.serial, hasKey: true) == .adb(serial: wifi.serial))
    }

    @Test("Cable only never picks a wireless serial")
    func cableOnlyIgnoresWifi() {
        #expect(TabletLinkChooser.choose(
            mode: .cableOnly, cablePresent: false, devices: [wifi, tlsWifi],
            preferredWireless: wifi.serial) == .unavailable)
    }

    @Test("Cable only uses USB accessory when the cable is free")
    func cableOnlyUsesUsb() {
        #expect(TabletLinkChooser.choose(
            mode: .cableOnly, cablePresent: true, devices: [],
            preferredWireless: nil) == .usbAccessory)
    }

    @Test("Cable only uses the cable through adb when USB accessory could not open it")
    func cableOnlyUsesAdbCable() {
        #expect(TabletLinkChooser.choose(
            mode: .cableOnly, cablePresent: false, devices: [cable, wifi],
            preferredWireless: wifi.serial, hasKey: true) == .adb(serial: cable.serial))
    }

    @Test("Wi-Fi only uses a wireless serial even when the cable is plugged in")
    func wifiOnlyIgnoresCable() {
        #expect(TabletLinkChooser.choose(
            mode: .wifiOnly, cablePresent: true, devices: [cable, wifi],
            preferredWireless: wifi.serial, hasKey: true) == .adb(serial: wifi.serial))
    }

    @Test("Wi-Fi only stays unavailable when only the cable is present")
    func wifiOnlyWithoutWireless() {
        #expect(TabletLinkChooser.choose(
            mode: .wifiOnly, cablePresent: true, devices: [cable],
            preferredWireless: nil) == .unavailable)
    }

    @Test("Unauthorized and offline devices are skipped")
    func skipsUnusable() {
        #expect(TabletLinkChooser.choose(
            mode: .automatic, cablePresent: false,
            devices: [unauthorizedCable, unauthorizedWifi, offlineWifi],
            preferredWireless: wifi.serial) == .unavailable)
        #expect(TabletLinkChooser.choose(
            mode: .cableOnly, cablePresent: true, devices: [unauthorizedCable],
            preferredWireless: nil) == .usbAccessory)
    }

    @Test("With several ready tablets the remembered wireless serial wins")
    func prefersRememberedWireless() {
        #expect(TabletLinkChooser.choose(
            mode: .wifiOnly, cablePresent: false, devices: [otherWifi, wifi, tlsWifi],
            preferredWireless: wifi.serial, hasKey: true) == .adb(serial: wifi.serial))
    }

    @Test("Wireless serials on port 5555 are never chosen")
    func rejectsTcpipPort() {
        let tcpip = AdbDevice(serial: "192.168.1.50:5555", state: "device")
        #expect(TabletLinkChooser.choose(
            mode: .wifiOnly, cablePresent: false, devices: [tcpip],
            preferredWireless: tcpip.serial, hasKey: true) == .unavailable)
    }

    @Test("A tablet whose port changed is still tried, because the proof decides, not the address")
    func triesOthersAfterTheRemembered() {
        #expect(TabletLinkChooser.wirelessCandidates(
            mode: .wifiOnly, devices: [otherWifi], preferredWireless: wifi.serial, hasKey: true)
            == [otherWifi.serial])
        #expect(TabletLinkChooser.wirelessCandidates(
            mode: .wifiOnly, devices: [wifi, otherWifi], preferredWireless: otherWifi.serial, hasKey: true)
            == [otherWifi.serial, wifi.serial])
    }

    @Test("Cable only never tries Wi-Fi, even without a cable")
    func cableOnlyHasNoWirelessCandidates() {
        #expect(TabletLinkChooser.wirelessCandidates(
            mode: .cableOnly, devices: [wifi, otherWifi], preferredWireless: wifi.serial, hasKey: true).isEmpty)
    }

    @Test("With no remembered tablet and a key, every ready wireless device may be tried")
    func triesWirelessWhenKeyExists() {
        #expect(TabletLinkChooser.wirelessCandidates(
            mode: .automatic, devices: [otherWifi, wifi], preferredWireless: nil, hasKey: true)
            == [wifi.serial, otherWifi.serial])
        #expect(TabletLinkChooser.choose(
            mode: .wifiOnly, cablePresent: false, devices: [otherWifi, wifi],
            preferredWireless: nil, hasKey: true) == .adb(serial: wifi.serial))
    }

    @Test("With no remembered tablet and no key, Wi-Fi is not used")
    func noKeyBlocksWifi() {
        #expect(TabletLinkChooser.choose(
            mode: .wifiOnly, cablePresent: false, devices: [wifi],
            preferredWireless: nil, hasKey: false) == .unavailable)
        #expect(TabletLinkChooser.missingStatus(for: .wifiOnly, hasKey: false)
            == "Conecta la tablet por cable una vez para poder usar el Wi‑Fi")
    }

    @Test("A remembered wireless serial is not chosen until a key exists")
    func rememberedWifiNeedsKey() {
        #expect(TabletLinkChooser.choose(
            mode: .wifiOnly, cablePresent: false, devices: [wifi],
            preferredWireless: wifi.serial, hasKey: false) == .unavailable)
        #expect(TabletLinkChooser.wirelessCandidates(
            mode: .automatic, devices: [wifi], preferredWireless: wifi.serial, hasKey: false).isEmpty)
    }

    @Test("Trying every wireless device still skips port 5555")
    func candidatesSkipTcpip() {
        let tcpip = AdbDevice(serial: "192.168.1.50:5555", state: "device")
        #expect(TabletLinkChooser.wirelessCandidates(
            mode: .automatic, devices: [tcpip, wifi], preferredWireless: nil, hasKey: true) == [wifi.serial])
    }

    @Test("With several ready cable tablets the lowest serial is chosen")
    func severalCablesPickStableSerial() {
        #expect(TabletLinkChooser.choose(
            mode: .cableOnly, cablePresent: false, devices: [cable, otherCable],
            preferredWireless: nil) == .adb(serial: cable.serial))
    }

    @Test("A TLS mDNS serial counts as Wi-Fi, not as cable")
    func tlsSerialIsWireless() {
        #expect(AdbDevices.isWireless(tlsWifi.serial))
        #expect(TabletLinkChooser.choose(
            mode: .cableOnly, cablePresent: false, devices: [tlsWifi],
            preferredWireless: tlsWifi.serial, hasKey: true) == .unavailable)
        #expect(TabletLinkChooser.choose(
            mode: .wifiOnly, cablePresent: false, devices: [tlsWifi],
            preferredWireless: tlsWifi.serial, hasKey: true) == .adb(serial: tlsWifi.serial))
    }

    @Test("adb devices output becomes serial and state pairs")
    func parsesDevices() {
        let output = """
            List of devices attached
            0123456789ab\tdevice
            192.168.1.50:40367\tunauthorized
            192.168.1.77:38881\toffline

            """
        #expect(AdbDevices.list(from: output) == [
            AdbDevice(serial: "0123456789ab", state: "device"),
            AdbDevice(serial: "192.168.1.50:40367", state: "unauthorized"),
            AdbDevice(serial: "192.168.1.77:38881", state: "offline"),
        ])
    }
}

@Suite("Reconnecting Wi-Fi through adb mDNS")
struct AdbMdnsReconnectTests {
    private let listing = """
        List of discovered mdns services
        adb-14141FDF600081         _adb._tcp	          192.168.86.38:5555
        adb-14141FDF600081-QXjCrW  _adb-tls-pairing._tcp  192.168.86.38:33861
        adb-0123456789ab-TnSdi9    _adb-tls-connect._tcp  192.168.1.50:33015
        adb-UNKNOWNUNKNOWN-AbCdEf  _adb-tls-connect._tcp  192.168.1.99:34111
        studio-g@<xeYnap/          _adb-tls-pairing._tcp  192.168.86.39:55861

        """

    @Test("mDNS listing keeps name, type and IPv4 address")
    func parsesServices() {
        let services = AdbMdns.services(from: listing)
        #expect(services.contains(AdbMdnsService(
            name: "adb-0123456789ab-TnSdi9", type: "_adb-tls-connect._tcp",
            address: "192.168.1.50:33015")))
        #expect(services.contains(AdbMdnsService(
            name: "adb-14141FDF600081", type: "_adb._tcp", address: "192.168.86.38:5555")))
    }

    @Test("Reconnect uses the remembered TLS service even after the port changes")
    func reconnectsRememberedTlsService() {
        #expect(AdbMdns.reconnectAddress(
            services: AdbMdns.services(from: listing),
            rememberedSerial: "adb-0123456789ab-TnSdi9._adb-tls-connect._tcp",
            rememberedAddress: "192.168.1.50:40367") == "192.168.1.50:33015")
    }

    @Test("A remembered host:port can match the same tablet by hardware serial in the service name")
    func matchesHardwareSerial() {
        #expect(AdbMdns.reconnectAddress(
            services: AdbMdns.services(from: listing),
            rememberedSerial: "0123456789ab",
            rememberedAddress: "192.168.1.50:40367") == "192.168.1.50:33015")
    }

    @Test("Unknown tablets, pairing services and legacy tcpip ports are never chosen")
    func ignoresUnknownAndTcpip() {
        #expect(AdbMdns.reconnectAddress(
            services: AdbMdns.services(from: listing),
            rememberedSerial: nil, rememberedAddress: nil) == nil)
        #expect(AdbMdns.reconnectAddress(
            services: AdbMdns.services(from: listing),
            rememberedSerial: "someone-else", rememberedAddress: "10.0.0.8:5555") == nil)
        let onlyLegacy = AdbMdns.services(from: """
            List of discovered mdns services
            adb-0123456789ab         _adb._tcp	          192.168.1.50:5555
            """)
        #expect(AdbMdns.reconnectAddress(
            services: onlyLegacy, rememberedSerial: "0123456789ab",
            rememberedAddress: "192.168.1.50:5555") == nil)
    }
}

@Suite("When automatic mode may leave Wi-Fi for the cable")
struct TabletLinkSwitchTests {
    @Test("The cable is taken only in automatic mode, while the Mac has the cursor")
    func switchesOnlyWhenMacHasCursor() {
        #expect(TabletLinkChooser.shouldMoveToCable(
            mode: .automatic, usingWireless: true, cablePresent: true, macHasCursor: true))
        #expect(!TabletLinkChooser.shouldMoveToCable(
            mode: .automatic, usingWireless: true, cablePresent: true, macHasCursor: false))
        #expect(!TabletLinkChooser.shouldMoveToCable(
            mode: .wifiOnly, usingWireless: true, cablePresent: true, macHasCursor: true))
        #expect(!TabletLinkChooser.shouldMoveToCable(
            mode: .automatic, usingWireless: false, cablePresent: true, macHasCursor: true))
        #expect(!TabletLinkChooser.shouldMoveToCable(
            mode: .automatic, usingWireless: true, cablePresent: false, macHasCursor: true))
    }
}

@Suite("Missing-link status texts")
struct TabletLinkStatusTests {
    @Test("Each mode says what is missing")
    func missingTexts() {
        #expect(TabletLinkChooser.missingStatus(for: .wifiOnly)
            == "Abre Crosspad en la tablet y conéctala a la misma red Wi‑Fi")
        #expect(TabletLinkChooser.missingStatus(for: .cableOnly)
            == "Conecta la tablet con el cable USB…")
        #expect(TabletLinkChooser.missingStatus(for: .automatic)
            == "Conecta la tablet con el cable USB, o abre Crosspad en la tablet y conéctala a la misma red Wi‑Fi")
        #expect(TabletLinkChooser.localNetworkDeniedStatus
            == "macOS no deja a Crosspad usar la red local. Permítelo en Ajustes del Sistema, Privacidad y seguridad, Red local")
    }
}
