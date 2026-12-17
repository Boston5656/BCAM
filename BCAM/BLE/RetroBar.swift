import CoreBluetooth
import Foundation

/// Retro Bar II grip. Codes arrive as notifications on characteristic FFE1:
/// left knob 10/11, right knob 08/09, ring 05/06, shutter half 01 / full 18.
final class RetroBar: NSObject, ObservableObject {
    @Published var connected = false
    var onCode: ((UInt8) -> Void)?

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private let codeChar = CBUUID(string: "FFE1")
    private let knownServices = [CBUUID(string: "FFE0"), CBUUID(string: "FD00"), CBUUID(string: "FAE0"), CBUUID(string: "1812")]

    /// Asks for Bluetooth the first time.
    func start() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main)
    }

    private func findOrScan() {
        guard central.state == .poweredOn else { return }
        // The grip is usually already connected to iOS (it also acts as a volume-key HID device).
        if let p = central.retrieveConnectedPeripherals(withServices: knownServices).first(where: { ($0.name ?? "").lowercased().contains("retro") })
            ?? central.retrieveConnectedPeripherals(withServices: knownServices).first {
            attach(p)
            return
        }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    private func attach(_ p: CBPeripheral) {
        central.stopScan()
        peripheral = p
        p.delegate = self
        central.connect(p, options: nil)
    }
}

extension RetroBar: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn { findOrScan() } else { connected = false }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? "").lowercased()
        if name.contains("retro") { attach(peripheral) }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        retryLater()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        connected = false
        retryLater()
    }

    private func retryLater() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.findOrScan() }
    }
}

extension RetroBar: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        for s in peripheral.services ?? [] { peripheral.discoverCharacteristics(nil, for: s) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] where c.uuid == codeChar {
            if c.properties.contains(.notify) || c.properties.contains(.indicate) {
                peripheral.setNotifyValue(true, for: c)
                connected = true
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == codeChar, let b = characteristic.value?.first else { return }
        onCode?(b & 0x3F)   // the ring sometimes sets high flag bits (C5/C6 → 05/06)
    }
}
