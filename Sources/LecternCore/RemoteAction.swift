/// Where the current page's video stands, as far as a shutter remote is concerned.
public enum RemoteVideoState: Sendable {
    /// The page has no video link, or only one that is missing or unsupported.
    case none
    /// A playable video link, nothing started.
    case notStarted
    case playing
    case paused
    case ended
}

/// What a shutter-remote gesture does.
public enum RemoteAction: Equatable, Sendable {
    case next
    case previous
    case playVideo
    case pauseVideo
    case resumeVideo
    /// Stop and hide the video, so the page shows the slide as it was before playing (state `.notStarted`): a
    /// tap then plays it from the start, and another double tap goes back a page.
    case stopVideo

    /// A tap plays, pauses and resumes the page's video, else goes to the next page (also after the video has
    /// ended). A double tap stops a video that has been started, else goes back a page. A hold always goes to
    /// the next page, so a started video can always be left.
    public static func action(for gesture: RemoteGesture, video: RemoteVideoState) -> RemoteAction {
        switch gesture {
        case .tap:
            switch video {
            case .none, .ended: return .next
            case .notStarted: return .playVideo
            case .playing: return .pauseVideo
            case .paused: return .resumeVideo
            }
        case .doubleTap:
            switch video {
            case .none, .notStarted: return .previous
            case .playing, .paused, .ended: return .stopVideo
            }
        case .hold:
            return .next
        }
    }
}
