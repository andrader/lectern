import CoreGraphics
import Foundation

public struct ScreenInfo: Equatable, Sendable {
    public var id: Int
    public var frame: CGRect
    public var isMain: Bool

    public init(id: Int, frame: CGRect, isMain: Bool) {
        self.id = id
        self.frame = frame
        self.isMain = isMain
    }
}

public enum ScreenPlanner {
    public struct Plan: Equatable, Sendable {
        /// Screen the audience window belongs on. nil with fewer than 2 screens. With `--windowed` and 2+
        /// screens it is a placement hint only (`audienceFullscreen` is false).
        public var audienceScreen: Int?
        public var presenterScreen: Int
        public var audienceFullscreen: Bool

        public init(audienceScreen: Int?, presenterScreen: Int, audienceFullscreen: Bool) {
            self.audienceScreen = audienceScreen
            self.presenterScreen = presenterScreen
            self.audienceFullscreen = audienceFullscreen
        }
    }

    /// Decides window placement.
    ///
    /// - 0 or 1 screen: windowed, presenter on that screen (id 0 when there are none), swap is a no-op.
    /// - 2+ screens: the presenter goes on the main screen and the audience on the first non-main screen
    ///   (array order), full screen unless `windowed`. `swapped` exchanges them.
    /// - If no screen is flagged main, the first one is treated as main.
    public static func plan(screens: [ScreenInfo], windowed: Bool, swapped: Bool) -> Plan {
        guard let main = screens.first(where: { $0.isMain }) ?? screens.first else {
            return Plan(audienceScreen: nil, presenterScreen: 0, audienceFullscreen: false)
        }
        guard let other = screens.first(where: { $0.id != main.id }) else {
            return Plan(audienceScreen: nil, presenterScreen: main.id, audienceFullscreen: false)
        }
        let audience = swapped ? main : other
        let presenter = swapped ? other : main
        return Plan(
            audienceScreen: audience.id,
            presenterScreen: presenter.id,
            audienceFullscreen: !windowed
        )
    }
}
