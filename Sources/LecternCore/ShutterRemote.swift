import Foundation

/// Decisions about Bluetooth camera-shutter remotes, kept free of IOKit so they can be tested.
///
/// These remotes pose as a keyboard plus a consumer-control device and send Volume Up / Volume Down on each
/// press (alternating). Lectern takes the device over (so the Mac volume does not change) and turns every press
/// into "next slide".
public enum ShutterRemote {
    /// Product names that identify a shutter remote when `--remote` is not given. Case-insensitive substrings.
    public static let defaultNames = ["Selfie", "Shutter"]

    public static let consumerPage = 0x0C
    public static let volumeIncrement = 0xE9
    public static let volumeDecrement = 0xEA

    /// Whether a device with this product name is to be taken over: its name contains one of `names`
    /// (case-insensitive). Never matches by vendor, so other keyboards keep their volume keys.
    public static func matches(productName: String?, names: [String] = defaultNames) -> Bool {
        guard let productName, !productName.isEmpty else { return false }
        return names.contains { name in
            !name.isEmpty && productName.range(of: name, options: [.caseInsensitive, .diacriticInsensitive]) != nil
        }
    }

    /// The command of one HID input value: both Volume Increment and Volume Decrement on the Consumer page, on
    /// press (value 1), are `.next`. Releases (0), other usages and the report-level elements (usage 0xffffffff)
    /// give nil.
    public static func command(usagePage: Int, usage: Int, value: Int) -> KeyCommand? {
        guard usagePage == consumerPage, value == 1 else { return nil }
        switch usage {
        case volumeIncrement, volumeDecrement: return .next
        default: return nil
        }
    }
}
