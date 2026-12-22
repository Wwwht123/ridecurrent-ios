import SwiftUI

enum Theme {
    static let bg = Color(red: 0.945, green: 0.965, blue: 0.955)
    static let ink = Color(red: 0.07, green: 0.13, blue: 0.12)
    static let sub = Color(red: 0.36, green: 0.43, blue: 0.41)
    static let green = Color(red: 0.055, green: 0.33, blue: 0.285)
    static let greenDark = Color(red: 0.035, green: 0.23, blue: 0.20)
    static let accent = Color(red: 0.08, green: 0.55, blue: 0.45)
    static let line = Color(red: 0.87, green: 0.91, blue: 0.89)
    static let soft = Color(red: 0.955, green: 0.975, blue: 0.968)
    static let danger = Color(red: 0.72, green: 0.23, blue: 0.18)
    static let amber = Color(red: 0.72, green: 0.45, blue: 0.08)
}

struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 3)
    }
}

extension View {
    func card() -> some View { modifier(CardModifier()) }
}

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = Theme.green
    var height: CGFloat = 46

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(color.opacity(configuration.isPressed ? 0.78 : 1.0))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    var height: CGFloat = 42

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .medium))
            .foregroundColor(Theme.green)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(Theme.soft.opacity(configuration.isPressed ? 0.55 : 1.0))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Theme.line, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct SectionTitle: View {
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(Theme.accent)
                .frame(width: 4, height: 17)
            Text(title)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(Theme.ink)
            Spacer()
            if let trailing = trailing {
                Text(trailing)
                    .font(.system(size: 12))
                    .foregroundColor(Theme.sub)
            }
        }
    }
}