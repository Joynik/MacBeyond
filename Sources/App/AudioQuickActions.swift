import CoreAudio
import Foundation

@MainActor
enum AudioQuickActions {
    static func state(input: Bool) -> Bool? {
        guard let device = device(input: input) else { return nil }
        return state(device: device, input: input)
    }

    private static func state(device: AudioDeviceID, input: Bool) -> Bool? {
        let scope = input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
        let mute = addresses(kAudioDevicePropertyMute, scope: scope, on: device)
        if !mute.isEmpty {
            let states = mute.compactMap { read(device, $0, initial: UInt32(0)) }
            return states.count == mute.count ? states.allSatisfy { $0 != 0 } : nil
        }
        let volumes = addresses(kAudioDevicePropertyVolumeScalar, scope: scope, on: device)
        let values = volumes.compactMap { read(device, $0, initial: Float32(0)) }
        return !values.isEmpty && values.count == volumes.count
            ? values.allSatisfy { $0 == 0 } : nil
    }

    static func toggle(input: Bool) async throws {
        guard let device = device(input: input), let muted = state(device: device, input: input)
        else {
            throw QuickActionError.unavailable
        }
        let scope = input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
        let mute = addresses(kAudioDevicePropertyMute, scope: scope, on: device)
        if !mute.isEmpty {
            for address in mute { try write(device, address, value: UInt32(muted ? 0 : 1)) }
            try await verify(device, input: input, muted: !muted)
            return
        }
        let volumes = addresses(kAudioDevicePropertyVolumeScalar, scope: scope, on: device)
        guard !volumes.isEmpty, let uid = identifier(device) else {
            throw QuickActionError.unavailable
        }
        let backup = VolumeBackup(uid: uid, input: input)
        if muted {
            guard let saved = backup.load(count: volumes.count) else {
                throw QuickActionError.unavailable
            }
            for (address, value) in zip(volumes, saved) { try write(device, address, value: value) }
            try await verify(device, input: input, muted: false)
            backup.clear()
        } else {
            let saved = volumes.compactMap { read(device, $0, initial: Float32(0)) }
            guard saved.count == volumes.count else { throw QuickActionError.failed }
            backup.save(saved)
            for address in volumes { try write(device, address, value: Float32(0)) }
            try await verify(device, input: input, muted: true)
        }
    }

    private static func device(input: Bool) -> AudioDeviceID? {
        let address = AudioObjectPropertyAddress(
            mSelector: input
                ? kAudioHardwarePropertyDefaultInputDevice
                : kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard
            let device = read(
                AudioObjectID(kAudioObjectSystemObject), address, initial: AudioDeviceID(0)),
            device != kAudioObjectUnknown
        else { return nil }
        return device
    }

    private static func addresses(
        _ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope,
        on device: AudioDeviceID
    ) -> [AudioObjectPropertyAddress] {
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: 0)
        if AudioObjectHasProperty(device, &address) { return [address] }
        let elements = AudioControls.elements(count: channelCount(device, scope: scope)) {
            address.mElement = $0
            return AudioObjectHasProperty(device, &address)
        }
        return elements.map {
            AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: $0)
        }
    }

    private static func channelCount(
        _ device: AudioDeviceID, scope: AudioObjectPropertyScope
    ) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration, mScope: scope, mElement: 0)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr,
            size >= MemoryLayout<UInt32>.size
        else { return 0 }
        let buffer = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { buffer.deallocate() }
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, buffer) == noErr
        else { return 0 }
        let list = buffer.assumingMemoryBound(to: AudioBufferList.self)
        return UnsafeMutableAudioBufferListPointer(list).reduce(0) { $0 + $1.mNumberChannels }
    }

    private static func identifier(_ device: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: 0)
        var uid: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: uid))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr,
            let uid
        else { return nil }
        return uid.takeRetainedValue() as String
    }

    private static func verify(_ device: AudioDeviceID, input: Bool, muted: Bool) async throws {
        for _ in 0..<10 {
            if state(device: device, input: input) == muted { return }
            try await Task.sleep(for: .milliseconds(30))
        }
        throw QuickActionError.failed
    }

    private static func read<T>(
        _ device: AudioObjectID, _ property: AudioObjectPropertyAddress, initial: T
    ) -> T?
    where T: BitwiseCopyable {
        var address = property
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr
            ? value : nil
    }

    private static func write<T>(
        _ device: AudioDeviceID, _ property: AudioObjectPropertyAddress, value: T
    ) throws
    where T: BitwiseCopyable {
        var address = property
        var mutable = value
        guard
            AudioObjectSetPropertyData(
                device, &address, 0, nil, UInt32(MemoryLayout<T>.size), &mutable) == noErr
        else { throw QuickActionError.failed }
    }
}
