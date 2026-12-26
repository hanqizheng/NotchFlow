import SwiftUI

struct WorkflowProgress: View {
    let row: WorkOverview.Row

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Color.white.opacity(0.15)
                row.accent.frame(width: geometry.size.width * row.item.overallProgress)
            }
        }
        .frame(height: 2)
        .clipShape(Capsule())
    }
}
