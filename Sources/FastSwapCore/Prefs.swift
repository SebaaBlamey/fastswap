import CoreFoundation
import Darwin
import Foundation

public enum Prefs {
    public static let swipeKey = "instantSwipe"
    public static let keysKey = "instantKeys"
    public static let travelKey = "switchTravel"

    public static var swipeEnabled: Bool {
        UserDefaults.standard.object(forKey: swipeKey) as? Bool ?? true
    }

    public static var keysEnabled: Bool {
        UserDefaults.standard.object(forKey: keysKey) as? Bool ?? true
    }

    /// Advanced escape hatch: raise it if black landings ever come back.
    public static var travelOverride: Double? {
        UserDefaults.standard.object(forKey: travelKey) as? Double
    }

    public static var naturalScrolling: Bool {
        CFPreferencesCopyAppValue("com.apple.swipescrolldirection" as CFString,
                                  kCFPreferencesAnyApplication) as? Bool ?? true
    }

    public static func macOSMajorVersion() -> Int {
        var buffer = [CChar](repeating: 0, count: 32)
        var size = buffer.count
        guard sysctlbyname("kern.osproductversion", &buffer, &size, nil, 0) == 0,
              let major = Int(String(cString: buffer).split(separator: ".").first ?? "")
        else { return 0 }
        return major
    }
}
