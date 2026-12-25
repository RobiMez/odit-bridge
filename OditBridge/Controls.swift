import SwiftUI

/// A few choices side by side, one of them on.
struct Choices<Value: Hashable>: View {
    let values: [Value]
    @Binding var selection: Value
    let name: (Value) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(values, id: \.self) { value in
                let isOn = value == selection
                Button { selection = value } label: {
                    Text(name(value))
                        .font(.small)
                        .foregroundStyle(isOn ? Theme.ink : Theme.inkSecondary)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(isOn ? Theme.cardHigh : .clear, in: Theme.corner(8))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Theme.card, in: Theme.corner())
    }
}

/// A line to type in, on a filled box that reads as open for typing.
struct FieldBox: ViewModifier {
    var isMono = false

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(isMono ? .system(size: 13, design: .monospaced) : .body)
            .labelsHidden()
            .padding(.horizontal, 12)
            .frame(minHeight: 38)
            .background(Theme.card, in: Theme.corner(10))
    }
}

extension View {
    func fieldBox(mono: Bool = false) -> some View { modifier(FieldBox(isMono: mono)) }
}

/// A category's colour, or none.
struct CategoryDot: View {
    let hex: String?
    var size: CGFloat = 8

    var body: some View {
        Theme.corner(size * 0.36).fill(Color(hex: hex) ?? Theme.inkTertiary.opacity(0.5)).frame(width: size, height: size)
    }
}
