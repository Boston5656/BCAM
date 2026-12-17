import CoreBluetooth
import Foundation

/// The grip. Built in: Retro Bar II, whose codes arrive as notifications on characteristic FFE1
/// (left knob 10/11, right knob 08/09, ring 05/06, shutter half 01 / full 18).
/// Any other grip that sends open Bluetooth notifications can be chosen and taught in LEARN GRIP.
final class RetroBar: NSObject, ObservableObject {
    struct Found: Equatable { let id: String; let name: String }
    static let builtIn = "RETRO"

    @Published var connected = false { didSet { if connected != oldValue { onState?() } } }
    /// Every signal as text: channel, colon, bytes.
    var onSignal: ((String) -> Void)?
    /// Connection, name or the list of devices has changed.
    var onState: (() -> Void)?

    /// RETRO, or the Bluetooth id of the grip the user has chosen.
    private(set) var chosen = UserDefaults.standard.string(forKey: "bcam.grip.id") ?? RetroBar.builtIn
    private(set) var chosenName = UserDefaults.standard.string(forKey: "bcam.grip.name") ?? "RETRO BAR"
    private(set) var found: [Found] = []
    private(set) var silent = false                 // connected, but it has no channel we may listen to
    private var looking = false
    private var seen: [String: CBPeripheral] = [:]

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private let codeChar = CBUUID(string: "FFE1")
    private let knownServices = [CBUUID(string: "FFE0"), CBUUID(string: "FD00"), CBUUID(string: "FAE0"), CBUUID(string: "1812")]
    private var isRetro: Bool { chosen == Self.builtIn }

    /// Asks for Bluetooth the first time.
    func start() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: choosing

    /// The list of devices is on the screen.
    func look(_ on: Bool) {
        guard looking != on else { return }
        looking = on
        start()
        if on {
            found = []; seen = [:]
            if chosen != Self.builtIn { found.append(Found(id: chosen, name: chosenName)) }
            guard central.state == .poweredOn else { onState?(); return }
            let common = ["180A", "180F", "1812", "FFE0", "FFF0", "FD00", "FAE0", "FEE0", "FFB0", "FF00", "AE30"].map { CBUUID(string: $0) }
            for p in central.retrieveConnectedPeripherals(withServices: common) { note(p, p.name) }
            central.scanForPeripherals(withServices: nil, options: nil)
            onState?()
        } else if central.state == .poweredOn {
            central.stopScan()
            if !connected { findOrScan() }
        }
    }

    private func note(_ p: CBPeripheral, _ name: String?) {
        let id = p.identifier.uuidString
        let n = (name ?? "").trimmingCharacters(in: .whitespaces)
        seen[id] = p
        guard !n.isEmpty, found.count < 30, !found.contains(where: { $0.id == id }), !n.lowercased().contains("retro") else { return }
        found.append(Found(id: id, name: n))            // order never changes: nothing jumps away under the finger
        onState?()
    }

    func choose(_ id: String, _ name: String) {
        guard id != chosen || !connected else { return }
        chosen = id; chosenName = name
        UserDefaults.standard.set(id, forKey: "bcam.grip.id"); UserDefaults.standard.set(name, forKey: "bcam.grip.name")
        if let p = peripheral { peripheral = nil; p.delegate = nil; central?.cancelPeripheralConnection(p) }
        connected = false; silent = false
        start()
        findOrScan()
        onState?()
    }

    // MARK: connecting

    private func findOrScan() {
        guard central.state == .poweredOn else { return }
        guard isRetro else {
            if let p = seen[chosen] ?? UUID(uuidString: chosen).flatMap({ central.retrievePeripherals(withIdentifiers: [$0]).first }) { attach(p) }
            return
        }
        // The grip is usually already connected to iOS (it also acts as a volume-key HID device).
        if let p = central.retrieveConnectedPeripherals(withServices: knownServices).first(where: { ($0.name ?? "").lowercased().contains("retro") })
            ?? central.retrieveConnectedPeripherals(withServices: knownServices).first {
            attach(p)
            return
        }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    private func attach(_ p: CBPeripheral) {
        if !looking { central.stopScan() }
        peripheral = p
        p.delegate = self
        central.connect(p, options: nil)
    }
}

extension RetroBar: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else { connected = false; return }
        if looking { looking = false; look(true) }
        findOrScan()
    }

    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = p.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String)
        if looking { note(p, name) }
        if isRetro, peripheral == nil || !connected, (name ?? "").lowercased().contains("retro") { attach(p) }
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        guard p === peripheral else { return }
        p.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        guard p === peripheral else { return }
        retryLater()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        guard p === peripheral else { return }              // the one we have just left
        connected = false
        retryLater()
    }

    private func retryLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, !self.connected else { return }
            self.findOrScan()
        }
    }
}

extension RetroBar: CBPeripheralDelegate {
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for s in p.services ?? [] { p.discoverCharacteristics(nil, for: s) }
        guard !isRetro else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self, weak p] in
            guard let self, let p, p === self.peripheral, !self.connected, !self.silent else { return }
            self.silent = true; self.onState?()
        }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] where c.properties.contains(.notify) || c.properties.contains(.indicate) {
            if isRetro {
                if c.uuid == codeChar { p.setNotifyValue(true, for: c); connected = true }
            } else if c.uuid != CBUUID(string: "2A19"), c.uuid != CBUUID(string: "2A05") {        // battery level, service list
                p.setNotifyValue(true, for: c)
            }
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateNotificationStateFor c: CBCharacteristic, error: Error?) {
        guard p === peripheral, !isRetro, error == nil, c.isNotifying else { return }
        silent = false
        connected = true
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard p === peripheral, let v = c.value, let b = v.first else { return }
        if isRetro {
            guard c.uuid == codeChar else { return }
            onSignal?(String(format: "FFE1:%02X", b & 0x3F))      // the ring sometimes sets high flag bits (C5/C6 → 05/06)
        } else {
            onSignal?(String(c.uuid.uuidString.prefix(8)) + ":" + v.prefix(12).map { String(format: "%02X", $0) }.joined())
        }
    }
}
