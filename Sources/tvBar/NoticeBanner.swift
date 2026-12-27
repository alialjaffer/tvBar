import SwiftUI

struct NoticeBanner: View {
    let client: WebOSClient

    private let palette = TVBarPalette.signature

    var body: some View {
        ZStack {
            if let notice = client.notice {
                Label(notice, systemImage: "exclamationmark.circle.fill")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.accentText)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(11)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(palette.critical))
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 2)
                    .padding(12)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .allowsHitTesting(false)
        .animation(.smooth(duration: 0.18), value: client.notice)
    }
}
