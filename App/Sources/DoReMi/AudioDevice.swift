import CoreAudio
import Foundation

/// A microphone, speaker or pair of headphones, as macOS describes it.
struct AudioDevice: Equatable {
    enum Kind { case headphones, speakers, bluetooth }

    let id: AudioDeviceID

    static var defaultOutput: AudioDevice? { systemDevice(kAudioHardwarePropertyDefaultOutputDevice) }

    /// The chosen microphone. Bluetooth mics sound poor and add delay, so use the Mac's own one instead if it has one.
    static var microphone: AudioDevice? {
        let chosen = systemDevice(kAudioHardwarePropertyDefaultInputDevice)
        if let chosen, !chosen.isBluetooth { return chosen }
        let system = AudioObjectID(kAudioObjectSystemObject)
        let builtIn = list(system, kAudioHardwarePropertyDevices, of: AudioDeviceID.self)
            .map(AudioDevice.init)
            .first { $0.transport == kAudioDeviceTransportTypeBuiltIn && !$0.streams(input: true).isEmpty }
        return builtIn ?? chosen
    }

    var name: String {
        var address = Self.address(kAudioObjectPropertyName)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr, let name else { return "Unknown" }
        return name.takeRetainedValue() as String
    }

    var sampleRate: Double { Self.value(id, kAudioDevicePropertyNominalSampleRate, or: 0.0) }

    /// What this output most likely is. Only the Mac's own speakers are certain; screens and AirPlay usually are too.
    var outputKind: Kind {
        if isBluetooth { return .bluetooth }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            let source: UInt32 = Self.value(id, kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput, or: 0)
            return source == 0x6973_706B ? .speakers : .headphones // "ispk", the internal speakers
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeAirPlay:
            return .speakers
        default:
            return .headphones
        }
    }

    /// Seconds between the sound in the air and the sound in the computer, as reported by macOS.
    func delay(input: Bool) -> Double {
        guard sampleRate > 0 else { return 0 }
        let scope = input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
        let device: UInt32 = Self.value(id, kAudioDevicePropertyLatency, scope: scope, or: 0)
        let stream: UInt32 = streams(input: input).first.map { Self.value($0, kAudioStreamPropertyLatency, or: 0) } ?? 0
        return Double(device + stream) / sampleRate
    }

    private var transport: UInt32 { Self.value(id, kAudioDevicePropertyTransportType, or: 0) }
    private var isBluetooth: Bool {
        [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE].contains(transport)
    }

    private func streams(input: Bool) -> [AudioStreamID] {
        Self.list(id, kAudioDevicePropertyStreams,
                  scope: input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput, of: AudioStreamID.self)
    }

    private static func systemDevice(_ selector: AudioObjectPropertySelector) -> AudioDevice? {
        let id: AudioDeviceID = value(AudioObjectID(kAudioObjectSystemObject), selector, or: 0)
        return id == 0 ? nil : AudioDevice(id: id)
    }

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static func value<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                 scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, or fallback: T) -> T {
        var address = address(selector, scope), result = fallback
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result) == noErr ? result : fallback
    }

    private static func list<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, of: T.Type) -> [T] {
        var address = address(selector, scope), size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        return Array(unsafeUninitializedCapacity: Int(size) / MemoryLayout<T>.stride) { buffer, count in
            let status = AudioObjectGetPropertyData(object, &address, 0, nil, &size, buffer.baseAddress!)
            count = status == noErr ? Int(size) / MemoryLayout<T>.stride : 0
        }
    }
}
