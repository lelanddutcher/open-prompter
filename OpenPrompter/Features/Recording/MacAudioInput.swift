//
//  MacAudioInput.swift
//  OpenPrompter
//
//  Voice tracking listens through `AVAudioEngine`, which on a Mac always
//  opens the system default input. Point it at the mic picked in Settings
//  instead, so voice tracking and recording hear the same microphone.
//

#if os(macOS)
import AVFoundation
import CoreAudio

enum MacAudioInput {
    /// Call before reading the input node's format. No pick, or a pick that
    /// is unplugged, leaves the system default in place.
    static func applyPick(to engine: AVAudioEngine) {
        let pin = Prefs.recordingMicSource ?? MicInputPlan.builtInPin
        guard pin != MicInputPlan.builtInPin, pin != MicInputPlan.autoPin,
              let id = deviceID(forUID: pin) else { return }
        try? engine.inputNode.auAudioUnit.setDeviceID(id)
    }

    private static func deviceID(forUID uid: String) -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslateUIDToDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var cfUID = uid as CFString
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = withUnsafeMutablePointer(to: &cfUID) {
            AudioObjectGetPropertyData(
                AudioObjectID(kAudioObjectSystemObject), &address,
                UInt32(MemoryLayout<CFString>.size), $0, &size, &device
            )
        }
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }
}
#endif
