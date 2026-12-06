import CoreAudio
import Foundation

@MainActor
enum AudioQuickActions {
    static func state(input: Bool) -> Bool? {
        guard let device = device(input: input) else { return nil }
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

    private struct Endpoint: Hashable {
        let device: AudioDeviceID
        let input: Bool
    }

    private static var savedVolumes: [Endpoint: [Float32]] = [:]

    static func toggle(input: Bool) throws {
        guard let device = device(input: input), let muted = state(input: input) else {
            throw QuickActionError.unavailable
        }
        let scope = input ? kAudioDevicePropertyScopeInput : kAudioDevicePropertyScopeOutput
        let mute = addresses(kAudioDevicePropertyMute, scope: scope, on: device)
        if !mute.isEmpty {
            for address in mute { try write(device, address, value: UInt32(muted ? 0 : 1)) }
            return
        }
        let volumes = addresses(kAudioDevicePropertyVolumeScalar, scope: scope, on: device)
        let endpoint = Endpoint(device: device, input: input)
        if muted {
            let saved = savedVolumes[endpoint] ?? []
            guard saved.count == volumes.count else { throw QuickActionError.unavailable }
            for (address, value) in zip(volumes, saved) { try write(device, address, value: value) }
            savedVolumes.removeValue(forKey: endpoint)
        } else {
            let saved = volumes.compactMap { read(device, $0, initial: Float32(0)) }
            guard saved.count == volumes.count else { throw QuickActionError.failed }
            savedVolumes[endpoint] = saved
            for address in volumes { try write(device, address, value: Float32(0)) }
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
        let candidates = (0...2).compactMap { channel -> AudioObjectPropertyAddress? in
            var address = AudioObjectPropertyAddress(
                mSelector: selector, mScope: scope, mElement: UInt32(channel))
            return AudioObjectHasProperty(device, &address) ? address : nil
        }
        return candidates.first?.mElement == 0 ? Array(candidates.prefix(1)) : candidates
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
