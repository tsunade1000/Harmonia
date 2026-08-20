import Foundation
import CoreAudio
import AVFoundation
import Combine

/// Une sortie audio disponible sur la machine.
struct AudioOutputDevice: Identifiable, Hashable, Sendable {
    let id: AudioDeviceID
    let name: String
    let manufacturer: String?
    /// Type de liaison : intégré, USB, Bluetooth, AirPlay…
    let transport: Transport
    let isDefault: Bool

    enum Transport: String, Sendable {
        case builtIn, usb, bluetooth, airPlay, hdmi, displayPort, virtual, aggregate, other

        var symbolName: String {
            switch self {
            case .builtIn:     return "laptopcomputer"
            case .usb:         return "cable.connector"
            case .bluetooth:   return "wave.3.right"
            case .airPlay:     return "airplayaudio"
            case .hdmi, .displayPort: return "display"
            case .virtual, .aggregate: return "square.stack.3d.up"
            case .other:       return "speaker.wave.2"
            }
        }

        init(rawTransportType: UInt32) {
            switch rawTransportType {
            case kAudioDeviceTransportTypeBuiltIn:      self = .builtIn
            case kAudioDeviceTransportTypeUSB:          self = .usb
            case kAudioDeviceTransportTypeBluetooth,
                 kAudioDeviceTransportTypeBluetoothLE:  self = .bluetooth
            case kAudioDeviceTransportTypeAirPlay:      self = .airPlay
            case kAudioDeviceTransportTypeHDMI:         self = .hdmi
            case kAudioDeviceTransportTypeDisplayPort:  self = .displayPort
            case kAudioDeviceTransportTypeVirtual:      self = .virtual
            case kAudioDeviceTransportTypeAggregate:    self = .aggregate
            default:                                     self = .other
            }
        }
    }
}

/// Énumération et sélection de la sortie audio, AirPlay compris.
///
/// ## AirPlay
/// macOS expose chaque destination AirPlay active comme un périphérique de
/// sortie Core Audio ordinaire. Il n'existe pas de sélecteur AirPlay pour
/// `AVAudioEngine` comme `AVRoutePickerView` en offre un à `AVPlayer` : on
/// choisit donc la destination via la liste des périphériques, ce qui couvre du
/// même geste AirPlay, le Bluetooth et les interfaces externes.
///
/// L'utilisateur doit d'abord activer la destination AirPlay depuis le Centre
/// de contrôle ; elle apparaît alors dans cette liste.
@MainActor
final class AudioDeviceService: ObservableObject {

    @Published private(set) var devices: [AudioOutputDevice] = []
    /// `nil` = suivre la sortie par défaut du système.
    @Published private(set) var selectedDeviceID: AudioDeviceID?

    private weak var engine: AudioEngineService?
    private var listenerInstalled = false

    init(engine: AudioEngineService? = nil) {
        self.engine = engine
        refresh()
        installChangeListener()
    }

    func attach(engine: AudioEngineService) {
        self.engine = engine
    }

    var selectedDevice: AudioOutputDevice? {
        guard let selectedDeviceID else { return devices.first(where: \.isDefault) }
        return devices.first { $0.id == selectedDeviceID }
    }

    /// Reconstruit la liste des sorties disponibles.
    func refresh() {
        let defaultID = Self.defaultOutputDeviceID()
        devices = Self.outputDevices().map { device in
            AudioOutputDevice(id: device.id,
                              name: device.name,
                              manufacturer: device.manufacturer,
                              transport: device.transport,
                              isDefault: device.id == defaultID)
        }
        // La sortie sélectionnée a pu disparaître (casque débranché).
        if let selectedDeviceID, !devices.contains(where: { $0.id == selectedDeviceID }) {
            self.selectedDeviceID = nil
            engine?.setOutputDevice(nil)
        }
    }

    /// Bascule la lecture sur une sortie donnée ; `nil` rend la main au système.
    func select(_ device: AudioOutputDevice?) {
        selectedDeviceID = device?.id
        engine?.setOutputDevice(device?.id)
        UserDefaults.standard.set(device.map { Int($0.id) } ?? -1, forKey: "audio.outputDevice")
    }

    /// Réinstalle la liste dès qu'un périphérique apparaît ou disparaît.
    private func installChangeListener() {
        guard !listenerInstalled else { return }
        listenerInstalled = true

        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)

        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject),
                                            &address, DispatchQueue.main) { [weak self] _, _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    // MARK: - Core Audio

    private struct RawDevice {
        let id: AudioDeviceID
        let name: String
        let manufacturer: String?
        let transport: AudioOutputDevice.Transport
    }

    /// Périphériques disposant d'au moins un canal de sortie.
    private static func outputDevices() -> [RawDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject),
                                             &address, 0, nil, &dataSize) == noErr else { return [] }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                         &address, 0, nil, &dataSize, &ids) == noErr else { return [] }

        return ids.compactMap { id in
            guard hasOutputChannels(id) else { return nil }
            return RawDevice(id: id,
                             name: stringProperty(id, kAudioObjectPropertyName) ?? "Sortie \(id)",
                             manufacturer: stringProperty(id, kAudioObjectPropertyManufacturer),
                             transport: .init(rawTransportType: transportType(id)))
        }
    }

    private static func hasOutputChannels(_ id: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioObjectPropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain)

        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &dataSize) == noErr, dataSize > 0 else {
            return false
        }
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: Int(dataSize),
                                                      alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { buffer.deallocate() }
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &dataSize, buffer) == noErr else { return false }

        let list = UnsafeMutableAudioBufferListPointer(buffer.assumingMemoryBound(to: AudioBufferList.self))
        return list.contains { $0.mNumberChannels > 0 }
    }

    private static func stringProperty(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)

        var dataSize = UInt32(MemoryLayout<CFString?>.size)
        var value: CFString?
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(id, &address, 0, nil, &dataSize, pointer)
        }
        guard status == noErr, let value else { return nil }
        return value as String
    }

    private static func transportType(_ id: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)

        var value: UInt32 = 0
        var dataSize = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &dataSize, &value) == noErr else { return 0 }
        return value
    }

    /// Interrogation Core Audio pure : utilisable depuis la file du moteur audio.
    nonisolated static func defaultOutputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)

        var deviceID: AudioDeviceID = 0
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),
                                         &address, 0, nil, &dataSize, &deviceID) == noErr else { return nil }
        return deviceID
    }
}
