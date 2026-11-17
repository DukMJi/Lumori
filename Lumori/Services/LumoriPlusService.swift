import Foundation
import Combine

// MARK: - Lumori Plus Feature

enum LumoriPlusFeature: String, CaseIterable, Identifiable {
    case seaHistory
    case seenIndicator
    case notifications
    case unlimitedShares
    case lighthouseThemes
    case soundtracks

    var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .seaHistory:
            return "Sea & Beacon History"

        case .seenIndicator:
            return "Seen Indicator"

        case .notifications:
            return "Beacon Notifications"

        case .unlimitedShares:
            return "Unlimited Feeling Shares"

        case .lighthouseThemes:
            return "Lighthouse Themes"

        case .soundtracks:
            return "Additional Soundtracks"
        }
    }

    var description: String {
        switch self {
        case .seaHistory:
            return "Return to previous beacons as they drift through Sea."

        case .seenIndicator:
            return "Quietly know when your beacon has been opened."

        case .notifications:
            return "Receive an optional quiet notification when a beacon is shared."

        case .unlimitedShares:
            return "Share more than one feeling when one beacon isn't enough."

        case .lighthouseThemes:
            return "Choose new lighthouse scenes for your shared space."

        case .soundtracks:
            return "Choose from additional ambient soundscapes."
        }
    }

    var symbolName: String {
        switch self {
        case .seaHistory:
            return "water.waves"

        case .seenIndicator:
            return "circle.fill"

        case .notifications:
            return "bell"

        case .unlimitedShares:
            return "infinity"

        case .lighthouseThemes:
            return "paintpalette"

        case .soundtracks:
            return "music.note"
        }
    }
}

// MARK: - Lumori Plus Service

@MainActor
final class LumoriPlusService: ObservableObject {

    static let shared = LumoriPlusService()

    /// Lumori+ has not launched yet.
    @Published private(set)
    var isPlusAvailable = false

    /// Nobody has Lumori+ during the initial free launch.
    ///
    /// Later this will come from the verified subscription
    /// and shared connection entitlement.
    @Published private(set)
    var hasPlus = false

    private init() {}

    // MARK: - Feature Access

    func hasAccess(
        to feature: LumoriPlusFeature
    ) -> Bool {
        isPlusAvailable && hasPlus
    }
}
