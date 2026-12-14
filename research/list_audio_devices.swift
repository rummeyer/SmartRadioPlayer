// Listet die Audio-Ausgabegeräte (inkl. Transporttyp), wie CoreAudio sie sieht.
import CoreAudio
import Foundation

func prop<T>(_ id: AudioObjectID, _ sel: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, _ value: inout T) -> OSStatus {
    var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &value)
}
var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
var size: UInt32 = 0
AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size)
var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &ids)
var def = AudioObjectID(0); _ = prop(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, &def)
for id in ids {
    var name: CFString = "" as CFString; _ = prop(id, kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, &name)
    var transport: UInt32 = 0; _ = prop(id, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, &transport)
    var sAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
    var sSize: UInt32 = 0; AudioObjectGetPropertyDataSize(id, &sAddr, 0, nil, &sSize)
    let t = withUnsafeBytes(of: transport.bigEndian) { String(decoding: $0, as: UTF8.self) }
    print("\(id == def ? "*" : " ") \(name) | transport=\(t) | outStreams=\(sSize / 4)")
}
