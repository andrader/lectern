import AppKit
import IOKit.hid
import LecternCore

/// Takes over Bluetooth shutter remotes (a device whose product name matches `ShutterRemote`) and turns each
/// press into "next slide" (after a 250 ms wait) or, for two quick presses, "previous slide". The device is
/// opened exclusively (seized), so its Volume Up / Down presses never reach the system and the Mac volume does
/// not change. Works whichever app is in front.
///
/// The manager only watches for devices at first; a device is opened (which needs the Input Monitoring
/// permission) when one that matches is attached, so no permission prompt appears for people without a remote.
/// Devices attached later are picked up the same way, and released when they go away. Everything runs on the main
/// run loop, so the C callbacks reach this object through `MainActor.assumeIsolated`.
@MainActor
final class RemoteHandler {
    /// A pending press belongs to the deck being shown, so it is dropped when the controller changes.
    weak var controller: PresentationController? {
        didSet { cancelPending() }
    }
    private let names: [String]
    private var decoder = ShutterPressDecoder()
    private var expiry: DispatchWorkItem?
    private var manager: IOHIDManager?
    /// Devices taken over, by object identity (an `IOHIDDevice` is not hashable).
    private var open: [UnsafeMutableRawPointer: IOHIDDevice] = [:]
    private var requestedAccess = false

    init(names: [String]) {
        self.names = names.isEmpty ? ShutterRemote.defaultNames : names
    }

    func install() {
        guard manager == nil else { return }
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerSetDeviceMatching(manager, nil)
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<RemoteHandler>.fromOpaque(context).takeUnretainedValue().deviceAttached(device)
            }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<RemoteHandler>.fromOpaque(context).takeUnretainedValue().deviceRemoved(device)
            }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        self.manager = manager
    }

    func uninstall() {
        cancelPending()
        guard let manager else { return }
        for device in open.values { release(device) }
        open = [:]
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        self.manager = nil
    }

    // MARK: - Devices

    private static func productName(of device: IOHIDDevice) -> String? {
        IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String
    }

    private static func identity(of device: IOHIDDevice) -> UnsafeMutableRawPointer {
        Unmanaged.passUnretained(device).toOpaque()
    }

    private func deviceAttached(_ device: IOHIDDevice) {
        let name = Self.productName(of: device)
        guard ShutterRemote.matches(productName: name, names: names) else { return }
        // A remote shows up as several HID interfaces (consumer control, keyboard); each is seized.
        let id = Self.identity(of: device)
        guard open[id] == nil else { return }
        requestAccessIfNeeded()
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeSeizeDevice))
        guard result == kIOReturnSuccess else {
            let hex = String(format: "0x%08x", result)
            let message = "could not take over the remote \"\(name ?? "?")\" (IOKit \(hex)); is Input Monitoring allowed for Lectern?"
            Log.app.error("\(message)")
            printStderr("lectern: \(message)")
            return
        }
        IOHIDDeviceRegisterInputValueCallback(device, { context, _, _, value in
            guard let context else { return }
            let element = IOHIDValueGetElement(value)
            let page = Int(IOHIDElementGetUsagePage(element))
            let usage = Int(IOHIDElementGetUsage(element))
            let pressed = IOHIDValueGetIntegerValue(value)
            MainActor.assumeIsolated {
                Unmanaged<RemoteHandler>.fromOpaque(context).takeUnretainedValue()
                    .handle(page: page, usage: usage, value: pressed)
            }
        }, Unmanaged.passUnretained(self).toOpaque())
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        open[id] = device
        Log.app.info("took over the remote \"\(name ?? "?")\"")
    }

    private func deviceRemoved(_ device: IOHIDDevice) {
        guard let known = open.removeValue(forKey: Self.identity(of: device)) else { return }
        release(known)
        Log.app.info("remote \"\(Self.productName(of: known) ?? "?")\" went away")
    }

    private func release(_ device: IOHIDDevice) {
        IOHIDDeviceRegisterInputValueCallback(device, nil, nil)
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    /// Seizing needs the Input Monitoring permission. Requests it once per launch, and only now that a remote is
    /// attached. macOS shows no prompt for this service: the request adds Lectern to the Input Monitoring list
    /// switched off, so the message tells the user to switch it on and relaunch.
    private func requestAccessIfNeeded() {
        guard !requestedAccess, IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) != kIOHIDAccessTypeGranted else { return }
        requestedAccess = true
        _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        let message = "a shutter remote is attached but Lectern is not allowed to read it: enable Lectern in "
            + "System Settings > Privacy & Security > Input Monitoring, then relaunch"
        Log.app.error("\(message)")
        printStderr("lectern: \(message)")
    }

    // MARK: - Input

    private func handle(page: Int, usage: Int, value: Int) {
        guard ShutterRemote.isPress(usagePage: page, usage: usage, value: value) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        // A pending press whose window ended before its timer ran (main thread busy) still advances first.
        if let late = decoder.expire(at: now) {
            expiry?.cancel()
            expiry = nil
            send(late)
        }
        if let command = decoder.press(at: now) {
            // A double press: the pending press is gone, so nothing else follows.
            cancelPending()
            send(command)
        } else {
            scheduleExpiry()
        }
    }

    /// One main-run-loop work item for the pending press's deadline. It checks the clock again when it fires and
    /// reschedules if it ran early, so `.next` is never sent before the window has really ended.
    private func scheduleExpiry() {
        expiry?.cancel()
        guard let deadline = decoder.deadline else { return }
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.expire() }
        }
        expiry = item
        let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func expire() {
        expiry = nil
        if let command = decoder.expire(at: ProcessInfo.processInfo.systemUptime) {
            send(command)
        } else if decoder.deadline != nil {
            scheduleExpiry()
        }
    }

    /// Drops the pending press (and its timer) without sending anything.
    private func cancelPending() {
        expiry?.cancel()
        expiry = nil
        decoder.reset()
    }

    private func send(_ command: KeyCommand) {
        guard let controller, NSApp.modalWindow == nil else { return }
        let keyCode: UInt16
        switch command {
        case .previous: keyCode = KeyCode.leftArrow
        case .next: keyCode = KeyCode.rightArrow
        default: return
        }
        controller.audience.hideCursorIfFullscreen()
        // The same path as a hardware arrow key: go-to buffer, 30 ms throttle.
        controller.handleKey(KeyInput(keyCode: keyCode), hardware: true)
    }
}
