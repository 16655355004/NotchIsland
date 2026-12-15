import AppKit
import AudioToolbox
import CoreAudio
import Foundation
import IOKit.ps

enum SystemHUDKind: Equatable {
    case powerConnected(percent: Int, watts: Int?, timeToFullMinutes: Int?)
    case powerDisconnected(percent: Int, remainingMinutes: Int?)
    case lowBattery(percent: Int)
    case audioDeviceChanged(name: String, isBluetooth: Bool, isAirPods: Bool, batteryPercent: Int?)
    case volume(level: Float, isMuted: Bool)

    var displayDuration: TimeInterval {
        switch self {
        case .volume: return 1.5
        case .powerConnected, .powerDisconnected: return 3.0
        case .lowBattery: return 4.0
        case .audioDeviceChanged: return 3.2
        }
    }
}

struct SystemHUDEvent: Equatable, Identifiable {
    let id: UUID
    let kind: SystemHUDKind
    let timestamp: Date

    init(kind: SystemHUDKind) {
        self.id = UUID()
        self.kind = kind
        self.timestamp = Date()
    }
}

@MainActor
final class SystemEventsMonitor: ObservableObject {
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: enabledKey)
        }
    }

    @Published private(set) var batteryPercent: Int = 100
    @Published private(set) var isOnACPower: Bool = false
    @Published private(set) var isCharging: Bool = false
    @Published private(set) var adapterWatts: Int?
    @Published private(set) var timeRemainingMinutes: Int?
    @Published private(set) var timeToFullMinutes: Int?
    @Published private(set) var hasBattery: Bool = true

    @Published private(set) var volumeLevel: Float = 0.5
    @Published private(set) var isMuted: Bool = false
    @Published private(set) var outputDeviceName: String = "扬声器"
    @Published private(set) var canControlVolume: Bool = true

    var onSystemEvent: ((SystemHUDEvent) -> Void)?

    private let enabledKey = "com.dwh.NotchIsland.systemEventsEnabled"

    // Power state tracking
    nonisolated(unsafe) private var powerRunLoopSource: CFRunLoopSource?
    private var lastIsACPower: Bool?
    private var lastLowBatteryNotified = false

    deinit {
        if let source = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
        }
    }

    // CoreAudio state tracking
    private var currentOutputDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var outputDeviceListenerBlock: AudioObjectPropertyListenerBlock?
    private var volumeListenerBlock: AudioObjectPropertyListenerBlock?
    private var muteListenerBlock: AudioObjectPropertyListenerBlock?
    private var listeningVolumeAddress: AudioObjectPropertyAddress?
    private var listeningMuteAddress: AudioObjectPropertyAddress?
    private var lastVolume: Float = -1
    private var lastMuted: Bool?
    private var lastDeviceSwitchTime: Date = .distantPast

    init() {
        if UserDefaults.standard.object(forKey: enabledKey) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = UserDefaults.standard.bool(forKey: enabledKey)
        }
    }

    func start() {
        seedInitialPowerState()
        registerPowerNotifications()
        registerDefaultOutputDeviceListener()
        attachVolumeListenersToCurrentDevice(emitDeviceEvent: false)
    }

    func stop() {
        if let source = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .defaultMode)
            powerRunLoopSource = nil
        }
        detachVolumeListeners()
        if let block = outputDeviceListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(
                AudioObjectID(kAudioObjectSystemObject),
                &addr,
                DispatchQueue.main,
                block
            )
            outputDeviceListenerBlock = nil
        }
    }

    // MARK: - Power & Battery (IOKit.ps — Zero Permissions)
    private func seedInitialPowerState() {
        if let info = Self.readPowerInfo() {
            applyPowerInfo(info)
            lastIsACPower = info.isOnAC
            lastLowBatteryNotified = info.percent <= 20 && !info.isOnAC
        } else {
            hasBattery = false
        }
    }

    func refreshLiveStatus() {
        if let info = Self.readPowerInfo() {
            applyPowerInfo(info)
        }
        let dev = currentOutputDeviceID != kAudioObjectUnknown ? currentOutputDeviceID : Self.getDefaultOutputDeviceID()
        if dev != kAudioObjectUnknown {
            if let v = Self.readVolume(deviceID: dev) {
                volumeLevel = v
                lastVolume = v
                canControlVolume = true
            } else {
                canControlVolume = false
            }
            let m = Self.readMuted(deviceID: dev) ?? false
            isMuted = m
            lastMuted = m
            if let name = Self.readDeviceName(deviceID: dev) {
                outputDeviceName = name
            }
        }
    }

    private func applyPowerInfo(_ info: PowerInfo) {
        hasBattery = true
        batteryPercent = info.percent
        isOnACPower = info.isOnAC
        isCharging = info.isCharging
        adapterWatts = info.adapterWatts
        timeRemainingMinutes = info.timeRemainingMinutes
        timeToFullMinutes = info.timeToFullMinutes
    }

    private func registerPowerNotifications() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { ctx in
            guard let ctx else { return }
            let monitor = Unmanaged<SystemEventsMonitor>.fromOpaque(ctx).takeUnretainedValue()
            Task { @MainActor in
                monitor.handlePowerSourceChanged()
            }
        }
        if let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            powerRunLoopSource = source
        }
    }

    private func handlePowerSourceChanged() {
        guard let info = Self.readPowerInfo() else { return }
        applyPowerInfo(info)
        defer { lastIsACPower = info.isOnAC }

        guard isEnabled else { return }

        if let prevAC = lastIsACPower, prevAC != info.isOnAC {
            if info.isOnAC {
                lastLowBatteryNotified = false
                onSystemEvent?(SystemHUDEvent(kind: .powerConnected(
                    percent: info.percent,
                    watts: info.adapterWatts,
                    timeToFullMinutes: info.timeToFullMinutes
                )))
            } else {
                onSystemEvent?(SystemHUDEvent(kind: .powerDisconnected(
                    percent: info.percent,
                    remainingMinutes: info.timeRemainingMinutes
                )))
            }
            return
        }

        // Low battery alert once when crossing <= 20% on battery
        if !info.isOnAC && info.percent <= 20 && !lastLowBatteryNotified {
            lastLowBatteryNotified = true
            onSystemEvent?(SystemHUDEvent(kind: .lowBattery(percent: info.percent)))
        } else if info.percent >= 25 || info.isOnAC {
            lastLowBatteryNotified = false
        }
    }

    private struct PowerInfo {
        let percent: Int
        let isOnAC: Bool
        let isCharging: Bool
        let adapterWatts: Int?
        let timeRemainingMinutes: Int?
        let timeToFullMinutes: Int?
    }

    nonisolated private static func readPowerInfo() -> PowerInfo? {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef],
              !list.isEmpty else {
            return nil
        }

        var percent = 100
        var isOnAC = false
        var isCharging = false
        var remaining: Int?
        var timeToFull: Int?

        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(snapshot, ps)?.takeUnretainedValue() as? [String: Any] else {
                continue
            }
            if let cur = desc[kIOPSCurrentCapacityKey as String] as? Int,
               let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int, maxCap > 0 {
                percent = min(100, max(0, Int((Double(cur) / Double(maxCap) * 100).rounded())))
            }
            if let state = desc[kIOPSPowerSourceStateKey as String] as? String {
                isOnAC = (state == kIOPSACPowerValue as String)
            }
            if let charging = desc[kIOPSIsChargingKey as String] as? Bool {
                isCharging = charging
            }
            if let t = desc[kIOPSTimeToEmptyKey as String] as? Int, t > 0 && t < 2000 {
                remaining = t
            }
            if let tf = desc[kIOPSTimeToFullChargeKey as String] as? Int, tf > 0 && tf < 1000 {
                timeToFull = tf
            }
            break
        }

        var watts: Int?
        if isOnAC,
           let adapter = IOPSCopyExternalPowerAdapterDetails()?.takeRetainedValue() as? [String: Any],
           let w = adapter[kIOPSPowerAdapterWattsKey as String] as? Int, w > 0 {
            watts = w
        }

        return PowerInfo(
            percent: percent,
            isOnAC: isOnAC,
            isCharging: isCharging || (isOnAC && percent < 100),
            adapterWatts: watts,
            timeRemainingMinutes: remaining,
            timeToFullMinutes: timeToFull
        )
    }

    // MARK: - CoreAudio Output Device & Volume/Mute Listeners (Zero Permissions)
    private func registerDefaultOutputDeviceListener() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                self?.attachVolumeListenersToCurrentDevice(emitDeviceEvent: true)
            }
        }
        outputDeviceListenerBlock = block
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            DispatchQueue.main,
            block
        )
    }

    private func attachVolumeListenersToCurrentDevice(emitDeviceEvent: Bool) {
        let newDevice = Self.getDefaultOutputDeviceID()
        guard newDevice != kAudioObjectUnknown else { return }

        let changed = (newDevice != currentOutputDeviceID)
        if changed {
            detachVolumeListeners()
            currentOutputDeviceID = newDevice
            lastDeviceSwitchTime = Date()
        }

        // Seed current volume/mute on the new device without firing a phantom volume HUD
        if let v = Self.readVolume(deviceID: newDevice) {
            lastVolume = v
            volumeLevel = v
            canControlVolume = true
        } else {
            canControlVolume = false
        }
        let mutedNow = Self.readMuted(deviceID: newDevice) ?? false
        lastMuted = mutedNow
        isMuted = mutedNow
        if let devName = Self.readDeviceName(deviceID: newDevice) {
            outputDeviceName = devName
        }

        if changed {
            attachVolumeAndMuteBlocks(to: newDevice)
        }

        if emitDeviceEvent && changed && isEnabled {
            let name = Self.readDeviceName(deviceID: newDevice) ?? "音频设备"
            let transport = Self.readDeviceTransport(deviceID: newDevice)
            let isBT = (transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE)
            let isAirPods = name.localizedCaseInsensitiveContains("airpods")
            let deviceNameCopy = name

            if isBT {
                // Async fetch Bluetooth battery % without blocking main thread
                Task.detached(priority: .utility) {
                    let batt = Self.lookupBluetoothBatteryPercent(matchingDeviceName: deviceNameCopy)
                    await MainActor.run { [weak self] in
                        self?.onSystemEvent?(SystemHUDEvent(kind: .audioDeviceChanged(
                            name: deviceNameCopy,
                            isBluetooth: true,
                            isAirPods: isAirPods,
                            batteryPercent: batt
                        )))
                    }
                }
            } else {
                onSystemEvent?(SystemHUDEvent(kind: .audioDeviceChanged(
                    name: deviceNameCopy,
                    isBluetooth: false,
                    isAirPods: false,
                    batteryPercent: nil
                )))
            }
        }
    }

    private func attachVolumeAndMuteBlocks(to deviceID: AudioDeviceID) {
        // Prefer VirtualMainVolume (works on MacBook speakers & AirPods), fallback to channel 1 scalar
        let candidateAddresses = [
            AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: 1
            )
        ]

        for var addr in candidateAddresses {
            if AudioObjectHasProperty(deviceID, &addr) {
                let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                    Task { @MainActor in
                        self?.handleVolumeOrMuteChanged()
                    }
                }
                if AudioObjectAddPropertyListenerBlock(deviceID, &addr, DispatchQueue.main, block) == noErr {
                    volumeListenerBlock = block
                    listeningVolumeAddress = addr
                    break
                }
            }
        }

        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &muteAddr) {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                Task { @MainActor in
                    self?.handleVolumeOrMuteChanged()
                }
            }
            if AudioObjectAddPropertyListenerBlock(deviceID, &muteAddr, DispatchQueue.main, block) == noErr {
                muteListenerBlock = block
                listeningMuteAddress = muteAddr
            }
        }
    }

    private func detachVolumeListeners() {
        guard currentOutputDeviceID != kAudioObjectUnknown else { return }
        if var addr = listeningVolumeAddress, let block = volumeListenerBlock {
            AudioObjectRemovePropertyListenerBlock(currentOutputDeviceID, &addr, DispatchQueue.main, block)
        }
        if var addr = listeningMuteAddress, let block = muteListenerBlock {
            AudioObjectRemovePropertyListenerBlock(currentOutputDeviceID, &addr, DispatchQueue.main, block)
        }
        volumeListenerBlock = nil
        muteListenerBlock = nil
        listeningVolumeAddress = nil
        listeningMuteAddress = nil
    }

    private func handleVolumeOrMuteChanged() {
        guard currentOutputDeviceID != kAudioObjectUnknown else { return }

        let vol = Self.readVolume(deviceID: currentOutputDeviceID) ?? max(0, lastVolume)
        let muted = Self.readMuted(deviceID: currentOutputDeviceID) ?? false

        volumeLevel = vol
        isMuted = muted

        guard isEnabled else {
            lastVolume = vol
            lastMuted = muted
            return
        }
        // Ignore transient volume sync events right after switching audio devices
        guard Date().timeIntervalSince(lastDeviceSwitchTime) > 0.35 else { return }

        let volChanged = abs(vol - lastVolume) >= 0.005
        let muteChanged = (lastMuted != nil && lastMuted != muted)
        guard volChanged || muteChanged else { return }

        lastVolume = vol
        lastMuted = muted
        onSystemEvent?(SystemHUDEvent(kind: .volume(level: vol, isMuted: muted || vol <= 0.001)))
    }

    // MARK: - Direct Zero-Permission System Volume & Mute Control
    func setSystemVolume(_ level: Float) {
        let clamped = min(1, max(0, level))
        let dev = currentOutputDeviceID != kAudioObjectUnknown ? currentOutputDeviceID : Self.getDefaultOutputDeviceID()
        guard dev != kAudioObjectUnknown else { return }
        if clamped > 0.005 && isMuted {
            _ = Self.writeMuted(deviceID: dev, muted: false)
            isMuted = false
            lastMuted = false
        }
        if Self.writeVolume(deviceID: dev, level: clamped) {
            volumeLevel = clamped
            lastVolume = clamped
        }
    }

    func toggleSystemMute() {
        let dev = currentOutputDeviceID != kAudioObjectUnknown ? currentOutputDeviceID : Self.getDefaultOutputDeviceID()
        guard dev != kAudioObjectUnknown else { return }
        let target = !isMuted
        if Self.writeMuted(deviceID: dev, muted: target) {
            isMuted = target
            lastMuted = target
        } else {
            // Fallback for devices without a hardware mute flag: toggle volume between 0 and 0.4
            let fallbackVol: Float = volumeLevel > 0.01 ? 0 : 0.4
            setSystemVolume(fallbackVol)
        }
    }

    // MARK: - CoreAudio Helpers
    nonisolated private static func getDefaultOutputDeviceID() -> AudioDeviceID {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID)
        return status == noErr ? deviceID : kAudioObjectUnknown
    }

    nonisolated private static func readVolume(deviceID: AudioDeviceID) -> Float? {
        let candidates = [
            AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: 1
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            )
        ]

        for var addr in candidates where AudioObjectHasProperty(deviceID, &addr) {
            var vol: Float32 = 0
            var size = UInt32(MemoryLayout<Float32>.size)
            if AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &vol) == noErr {
                return min(1, max(0, vol))
            }
        }
        return nil
    }

    nonisolated private static func readMuted(deviceID: AudioDeviceID) -> Bool? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &addr) else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &muted) == noErr else { return nil }
        return muted != 0
    }

    nonisolated private static func writeVolume(deviceID: AudioDeviceID, level: Float) -> Bool {
        var vol = Float32(min(1, max(0, level)))
        let size = UInt32(MemoryLayout<Float32>.size)
        let candidates = [
            AudioObjectPropertyAddress(
                mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: kAudioObjectPropertyElementMain
            ),
            AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: 1
            )
        ]

        var wroteAny = false
        for var addr in candidates where AudioObjectHasProperty(deviceID, &addr) {
            var settable: DarwinBoolean = false
            if AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr, settable.boolValue {
                if AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &vol) == noErr {
                    wroteAny = true
                    if addr.mSelector == kAudioHardwareServiceDeviceProperty_VirtualMainVolume {
                        return true
                    }
                }
            }
        }
        // Also write channel 2 if stereo scalar was written on channel 1
        if wroteAny {
            var ch2 = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: 2
            )
            var settable: DarwinBoolean = false
            if AudioObjectHasProperty(deviceID, &ch2),
               AudioObjectIsPropertySettable(deviceID, &ch2, &settable) == noErr,
               settable.boolValue {
                _ = AudioObjectSetPropertyData(deviceID, &ch2, 0, nil, size, &vol)
            }
        }
        return wroteAny
    }

    nonisolated private static func writeMuted(deviceID: AudioDeviceID, muted: Bool) -> Bool {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var settable: DarwinBoolean = false
        guard AudioObjectHasProperty(deviceID, &addr),
              AudioObjectIsPropertySettable(deviceID, &addr, &settable) == noErr,
              settable.boolValue else {
            return false
        }
        var val: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectSetPropertyData(deviceID, &addr, 0, nil, size, &val) == noErr
    }

    nonisolated private static func readDeviceName(deviceID: AudioDeviceID) -> String? {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var nameRef: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &nameRef)
        guard status == noErr, let cfStr = nameRef?.takeRetainedValue() else { return nil }
        return cfStr as String
    }

    nonisolated private static func readDeviceTransport(deviceID: AudioDeviceID) -> UInt32 {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        guard AudioObjectGetPropertyData(deviceID, &addr, 0, nil, &size, &transport) == noErr else { return 0 }
        return transport
    }

    /// Reads Bluetooth device battery percentage cleanly via `ioreg` (no Bluetooth TCC prompt).
    nonisolated private static func lookupBluetoothBatteryPercent(matchingDeviceName name: String) -> Int? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/ioreg")
        proc.arguments = ["-r", "-c", "AppleDeviceManagementHIDEventService", "-l"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        do {
            try proc.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        guard let output = String(data: data, encoding: .utf8) else { return nil }

        let targetLower = name.lowercased()
        let blocks = output.components(separatedBy: "+-o ")
        for block in blocks {
            guard block.lowercased().contains(targetLower) || (targetLower.contains("airpods") && block.lowercased().contains("airpods")) else {
                continue
            }
            if let range = block.range(of: #""BatteryPercent"\s*=\s*(\d+)"#, options: .regularExpression) {
                let matched = String(block[range])
                let digits = matched.filter(\.isNumber)
                if let pct = Int(digits) {
                    return min(100, max(0, pct))
                }
            }
        }
        return nil
    }
}
