import SwiftUI

/// Shown while the person chooses what a screenshot should show.
struct CaptureBar: View {
    let tab: Tab
    let capturing: Tab.Capturing

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "camera.viewfinder").font(Theme.symbol).foregroundStyle(.secondary)
            Text(description).fontWeight(.medium).monospacedDigit().lineLimit(1)
            if capturing.isWorking {
                ProgressView().controlSize(.small)
            } else if capturing.size == nil {
                Button("Visible Part") { tab.capture(whole: false) }.buttonStyle(.standard)
                Button("Whole Page") { tab.capture(whole: true) }.buttonStyle(.standard)
            } else {
                Button("Copy") { tab.copyCapture() }.buttonStyle(.standard)
                Button("Save…") { tab.saveCapture() }.buttonStyle(.main)
            }
            Button("Cancel", systemImage: "xmark") { tab.stopCapturing() }.buttonStyle(QuietButtonStyle()).help("Cancel").padding(.leading, -4)
        }
        .padding(.leading, 16).padding(.trailing, 8).frame(height: 48)
        .floating()
        .accessibilityElement(children: .contain).accessibilityLabel("Screenshot")
    }

    private var description: String {
        guard let size = capturing.size else { return "Drag over an area, or click something" }
        return capturing.isWhole ? "Whole page" : "\(Int(size.width.rounded())) × \(Int(size.height.rounded()))"
    }
}
