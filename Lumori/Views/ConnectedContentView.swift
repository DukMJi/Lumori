import SwiftUI

// MARK: - App Navigation

/// Provides Lumori's three primary destinations.
///
/// Beacon shows the connected person's current emotional update.
/// Sea is reserved for Lumori+.
/// Share lets the current user create or update today's beacon.
struct ConnectedContentView: View {

    // MARK: - Environment

    @EnvironmentObject
    private var beaconStore: BeaconStore

    @EnvironmentObject
    private var partnerBeaconStore: PartnerBeaconStore

    @EnvironmentObject
    private var lumoriPlusService: LumoriPlusService

    // MARK: - Body

    var body: some View {
        TabView {

            // MARK: Beacon

            PartnerBeaconView(
                partnerBeacon:
                    partnerBeaconStore.currentBeacon
            )
            .tabItem {
                Label(
                    "Beacon",
                    systemImage: "light.beacon.max"
                )
            }

            // MARK: Sea

            seaDestination
                .tabItem {
                    Label(
                        "Sea",
                        systemImage: "water.waves"
                    )
                }

            // MARK: Share

            MyBeaconView()
                .tabItem {
                    Label(
                        "Share",
                        systemImage: "square.and.pencil"
                    )
                }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
    }

    // MARK: - Sea Destination

    @ViewBuilder
    private var seaDestination: some View {
        if lumoriPlusService.hasAccess(
            to: .seaHistory
        ) {
            LanternHistoryView(
                myEntries:
                    beaconStore.historicalEntries,
                partnerEntries:
                    partnerBeaconStore.historicalEntries
            )
        } else {
            NavigationStack {
                LumoriPlusView()
            }
        }
    }
}

// MARK: - Preview

#Preview {
    ConnectedContentView()
        .environmentObject(
            BeaconStore()
        )
        .environmentObject(
            PartnerBeaconStore()
        )
        .environmentObject(
            LumoriPlusService.shared
        )
}
