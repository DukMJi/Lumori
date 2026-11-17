import SwiftUI

struct LumoriPlusView: View {

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {

                header

                featureList

                developmentMessage
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 40)
        }
        .navigationTitle("Lumori+")
        .navigationBarTitleDisplayMode(.inline)
        .preferredColorScheme(.dark)
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 14) {

            Image(systemName: "sparkles")
                .font(
                    .system(
                        size: 34,
                        weight: .light
                    )
                )
                .symbolRenderingMode(.hierarchical)

            Text("Lumori+")
                .font(
                    .title2.weight(.semibold)
                )

            Text(
                "A little more space for the two of you."
            )
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
    }

    // MARK: - Features

    private var featureList: some View {
        VStack(spacing: 0) {
            ForEach(
                Array(
                    LumoriPlusFeature
                        .allCases
                        .enumerated()
                ),
                id: \.element.id
            ) { index, feature in

                featureRow(feature)

                if index <
                    LumoriPlusFeature
                        .allCases
                        .count - 1 {

                    Divider()
                        .padding(.leading, 44)
                }
            }
        }
    }

    private func featureRow(
        _ feature: LumoriPlusFeature
    ) -> some View {

        HStack(
            alignment: .top,
            spacing: 14
        ) {

            Image(
                systemName:
                    feature.symbolName
            )
            .font(.system(size: 17))
            .frame(width: 28)
            .padding(.top, 2)

            VStack(
                alignment: .leading,
                spacing: 4
            ) {

                Text(feature.title)
                    .font(
                        .body.weight(.medium)
                    )

                Text(
                    feature.description
                )
                .font(.footnote)
                .foregroundStyle(
                    .secondary
                )
                .fixedSize(
                    horizontal: false,
                    vertical: true
                )
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 14)
    }

    // MARK: - Development Message

    private var developmentMessage: some View {
        VStack(spacing: 8) {

            Text(
                "Lumori+ is in development"
            )
            .font(.headline)

            Text(
                "These features are planned for a future update. "
                + "Lumori will remain free to use."
            )
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .padding(.top, 4)
    }
}

// MARK: - Preview

#Preview {
    NavigationStack {
        LumoriPlusView()
    }
}
