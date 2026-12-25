import MagicTrackCore
import SwiftUI

struct CornersView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                SectionPageHeader(
                    title: "Corner Quick Actions",
                    subtitle: "Tap any of the four trackpad corners while holding your activation modifier to trigger an instant action."
                )

                VStack(spacing: 14) {
                    cornerCard(
                        position: .topLeft,
                        title: "Top-Left Corner",
                        symbol: "arrow.up.left.square"
                    )
                    cornerCard(
                        position: .topRight,
                        title: "Top-Right Corner",
                        symbol: "arrow.up.right.square"
                    )
                    cornerCard(
                        position: .bottomLeft,
                        title: "Bottom-Left Corner",
                        symbol: "arrow.down.left.square"
                    )
                    cornerCard(
                        position: .bottomRight,
                        title: "Bottom-Right Corner",
                        symbol: "arrow.down.right.square"
                    )
                }

                StatusBanner(
                    style: .info,
                    title: "Corner Priority",
                    message: "Corner zones take priority over the left and right edge strips. Resize corner dimensions directly on the Overview trackpad map."
                )
            }
            .padding(24)
        }
    }

    private func cornerCard(position: CornerPosition, title: String, symbol: String) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Label(title, systemImage: symbol)
                    .font(.headline)

                ActionKindPicker(
                    label: "Tap Action",
                    selection: Binding(
                        get: { model.config.corners[position] },
                        set: { newAction in
                            model.updateConfig { $0.corners[position] = newAction }
                        }
                    ),
                    model: model,
                    showDNDTip: position == .topLeft
                )
            }
            .padding(6)
        }
    }
}
