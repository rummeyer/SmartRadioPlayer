#if os(macOS)
import CoreAudio
import Foundation

/// Erkennt, ob der Ton dieser App gerade lokal ausgegeben wird. Bei AirPlay über die Auswahl im Player
/// übernimmt ein Systemdienst die Ausgabe, der eigene Prozess spielt dann nichts.
enum AirPlayRoute {
    /// `nil`, wenn das System keine Auskunft gibt (vor macOS 14.2).
    static func isOutputLocal() -> Bool? {
        guard #available(macOS 14.2, *) else { return nil }
        var pid = getpid()
        var process = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                         UInt32(MemoryLayout<pid_t>.size), &pid, &size, &process) == noErr else { return nil }
        guard process != kAudioObjectUnknown else { return false }
        var running: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        address.mSelector = kAudioProcessPropertyIsRunningOutput
        guard AudioObjectGetPropertyData(process, &address, 0, nil, &size, &running) == noErr else { return nil }
        return running != 0
    }
}
#endif
