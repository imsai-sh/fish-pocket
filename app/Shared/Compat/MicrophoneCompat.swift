import AVFoundation

/// Microphone permission, the same on iOS 16 (`AVAudioSession`) and iOS 17+ (`AVAudioApplication`).
enum MicrophonePermissionState {
    case granted, denied, undecided
}

enum MicrophonePermission {
    static var state: MicrophonePermissionState {
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return .granted
            case .denied: return .denied
            default: return .undecided
            }
        }
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undecided
        }
    }

    static func request() async -> Bool {
        if #available(iOS 17.0, *) {
            return await AVAudioApplication.requestRecordPermission()
        }
        return await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }
}
