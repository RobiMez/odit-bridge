import AppKit
import BridgeCore
import SwiftUI

/// Whose text it is: the bank's logo on a white plate, or its first letter,
/// with a badge for which way the money went. As on the iPhone and Android.
struct ProviderMark: View {
    let provider: Senders.Provider?
    let name: String
    var way = BridgeCore.Transaction.Way.unknown
    var size: CGFloat = 40

    @Environment(\.colorScheme) private var scheme

    /// Logos that are whole square icons, drawn edge to edge.
    private static let wholeTiles: Set<String> = ["amharabank", "apollo", "berhanbank", "cbebirr", "hibretbank"]

    var body: some View {
        let shape = Theme.corner(size * 0.27)
        tile.frame(width: size, height: size)
            .clipShape(shape)
            .overlay(alignment: .bottomTrailing) { badge.offset(x: 3, y: 3) }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var tile: some View {
        if let key = provider?.providerKey.lowercased(), let logo = NSImage(named: "provider.\(key)") {
            if Self.wholeTiles.contains(key) {
                Image(nsImage: logo).resizable().interpolation(.high).scaledToFill()
            } else {
                Image(nsImage: logo).resizable().interpolation(.high).scaledToFit()
                    .padding(size * 0.12)
                    .frame(width: size, height: size)
                    .background(.white)
            }
        } else {
            let colors = scheme == .dark ? provider?.colors?.dark : provider?.colors?.light
            Text(name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "?")
                .font(.lexend(size * 0.4))
                .foregroundStyle(Color(hex: colors?.fg) ?? Theme.inkSecondary)
                .frame(width: size, height: size)
                .background(Color(hex: colors?.bg) ?? Theme.cardHigh)
        }
    }

    @ViewBuilder private var badge: some View {
        if way != .unknown {
            let out = way == .outgoing
            Icon(out ? "arrow.up.right.plain" : "arrow.down.left.plain", size: 11)
                .foregroundStyle(out ? Theme.onOutBadge : Theme.onInBadge)
                .frame(width: 16, height: 16)
                .background(out ? Theme.outBadge : Theme.inBadge, in: Theme.corner(5))
        }
    }
}
