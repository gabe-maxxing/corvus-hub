import AppKit
import CoreAudio
import AudioToolbox
import CoreMediaIO
import CoreWLAN
import IOKit
import IOKit.ps

struct MenuSensors {
    var camera: Bool?
    var battery: Int?
    var charging = false
    var minutes: Int?
    var cycles: Int?
    var capacity: Int?
    var wifi: String?
    var rssi: Int?
    var vpn = false

    static func read() -> Self {
        var result = Self()
        result.camera = cameraRunning()
        if let blob = ((IOPSCopyPowerSourcesInfo()?.takeRetainedValue()) as CFTypeRef?),
           let sources = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                guard let info = IOPSGetPowerSourceDescription(blob, source)?.takeUnretainedValue() as? [String:Any],
                      info[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
                if let current = info[kIOPSCurrentCapacityKey] as? Int,
                   let max = info[kIOPSMaxCapacityKey] as? Int, max > 0 {
                    result.battery = Int((Double(current) / Double(max) * 100).rounded())
                }
                result.charging = info[kIOPSIsChargingKey] as? Bool ?? false
                let time = (info[result.charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int) ?? -1
                result.minutes = time > 0 ? time : nil
                break
            }
        }
        let battery = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        if battery != 0 {
            defer { IOObjectRelease(battery) }
            func value(_ key: String) -> Int? {
                IORegistryEntryCreateCFProperty(battery, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Int
            }
            result.cycles = value("CycleCount")
            if let max = value("AppleRawMaxCapacity"), let design = value("DesignCapacity"), design > 0 {
                let ratio = Double(max) / Double(design)
                if (0.25...1.25).contains(ratio) { result.capacity = Int((100 * ratio).rounded()) }
            }
        }
        if let interface = CWWiFiClient.shared().interface() {
            result.wifi = interface.ssid()
            let signal = interface.rssiValue()
            if signal < 0 { result.rssi = signal }
        }
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&interfaces) == 0 {
            defer { freeifaddrs(interfaces) }
            var cursor = interfaces
            while let entry = cursor {
                let item = entry.pointee
                let name = String(cString: item.ifa_name)
                if name.hasPrefix("utun"), item.ifa_flags & UInt32(IFF_UP) != 0,
                   item.ifa_addr?.pointee.sa_family == sa_family_t(AF_INET) { result.vpn = true; break }
                cursor = item.ifa_next
            }
        }
        return result
    }

    private static func cameraRunning() -> Bool? {
        var address = CMIOObjectPropertyAddress(mSelector: UInt32(kCMIOHardwarePropertyDevices),
                                                 mScope: UInt32(kCMIOObjectPropertyScopeGlobal), mElement: 0)
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(system,&address,0,nil,&size) == noErr else { return nil }
        guard size > 0 else { return false }
        guard size.isMultiple(of:UInt32(MemoryLayout<CMIOObjectID>.size)),size<=8192 else { return nil }
        var devices = [CMIOObjectID](repeating:0,count:Int(size)/MemoryLayout<CMIOObjectID>.size)
        let result = devices.withUnsafeMutableBytes { raw in
            CMIOObjectGetPropertyData(system,&address,0,nil,size,&size,raw.baseAddress!)
        }
        guard result == noErr else { return nil }
        var supported = false
        for device in devices {
            address.mSelector = UInt32(kCMIODevicePropertyDeviceIsRunningSomewhere)
            var running: UInt32 = 0
            let length = UInt32(MemoryLayout<UInt32>.size)
            var used = length
            if CMIOObjectGetPropertyData(device,&address,0,nil,length,&used,&running) == noErr {
                supported = true
                if running != 0 { return true }
            }
        }
        return supported ? false : nil
    }
}

enum OutputVolume {
    private static func device() -> AudioObjectID? {
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultOutputDevice,
                                                  mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&address,0,nil,&size,&id) == noErr && id != 0 ? id : nil
    }

    static func get() -> Double? {
        guard let id = device() else { return nil }
        var address = AudioObjectPropertyAddress(mSelector:kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                  mScope:kAudioDevicePropertyScopeOutput,mElement:kAudioObjectPropertyElementMain)
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectGetPropertyData(id,&address,0,nil,&size,&value) == noErr ? Double(value) : nil
    }

    static func set(_ target: Double) {
        guard let id = device() else { return }
        var address = AudioObjectPropertyAddress(mSelector:kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                                                  mScope:kAudioDevicePropertyScopeOutput,mElement:kAudioObjectPropertyElementMain)
        var value = Float32(target)
        _ = AudioObjectSetPropertyData(id,&address,0,nil,UInt32(MemoryLayout<Float32>.size),&value)
    }
}
