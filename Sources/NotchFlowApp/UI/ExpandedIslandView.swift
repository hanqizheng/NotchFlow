import SwiftUI

struct WorkflowProgress: View {
    let row: WorkOverview.Row

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Color.white.opacity(0.15)
                row.accent.frame(width: geometry.size.width * (row.measuredFraction ?? 0))
            }
        }
        .frame(height: 2)
        .clipShape(Capsule())
    }
}
