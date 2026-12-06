import SwiftUI
import Combine

enum AppTheme: String, CaseIterable, Identifiable {
    case sakuraLavender = "sakura_lavender"
    case liquidCrystal  = "liquid_crystal"
    case midnightAurora = "midnight_aurora"
    case emeraldClinic  = "emerald_clinic"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .sakuraLavender: return "Sakura Glass 🌸"
        case .liquidCrystal:  return "Liquid Crystal 💎"
        case .midnightAurora: return "Midnight Aurora 🌙"
        case .emeraldClinic:  return "Emerald Clinic 🩺"
        }
    }

    var accentColor: Color {
        switch self {
        case .sakuraLavender: return Color(red: 0.88, green: 0.42, blue: 0.68)
        case .liquidCrystal:  return Color(red: 0.22, green: 0.60, blue: 0.96)
        case .midnightAurora: return Color(red: 0.52, green: 0.46, blue: 0.98)
        case .emeraldClinic:  return Color(red: 0.16, green: 0.74, blue: 0.56)
        }
    }

    var secondaryAccent: Color {
        switch self {
        case .sakuraLavender: return Color(red: 0.62, green: 0.48, blue: 0.92)
        case .liquidCrystal:  return Color(red: 0.18, green: 0.82, blue: 0.88)
        case .midnightAurora: return Color(red: 0.24, green: 0.76, blue: 0.96)
        case .emeraldClinic:  return Color(red: 0.20, green: 0.64, blue: 0.86)
        }
    }

    var backgroundGradient: LinearGradient {
        switch self {
        case .sakuraLavender:
            return LinearGradient(
                colors: [
                    Color(red: 0.95, green: 0.84, blue: 0.96).opacity(0.32),
                    Color(red: 0.84, green: 0.86, blue: 0.99).opacity(0.24),
                    Color.clear,
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .liquidCrystal:
            return LinearGradient(
                colors: [
                    Color(red: 0.72, green: 0.90, blue: 1.00).opacity(0.30),
                    Color(red: 0.80, green: 0.82, blue: 0.98).opacity(0.20),
                    Color.clear,
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .midnightAurora:
            return LinearGradient(
                colors: [
                    Color(red: 0.18, green: 0.14, blue: 0.36).opacity(0.45),
                    Color(red: 0.08, green: 0.22, blue: 0.34).opacity(0.35),
                    Color.clear,
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .emeraldClinic:
            return LinearGradient(
                colors: [
                    Color(red: 0.72, green: 0.96, blue: 0.88).opacity(0.28),
                    Color(red: 0.76, green: 0.90, blue: 0.98).opacity(0.20),
                    Color.clear,
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

@MainActor
final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()

    private let storageKey = "macmedic.selectedTheme.v3"

    @Published var currentTheme: AppTheme {
        didSet {
            UserDefaults.standard.set(currentTheme.rawValue, forKey: storageKey)
        }
    }

    private init() {
        let saved = UserDefaults.standard.string(forKey: storageKey) ?? ""
        currentTheme = AppTheme(rawValue: saved) ?? .sakuraLavender
    }
}

// MARK: - Liquid Glass View Modifier

struct LiquidGlassCardModifier: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0.42),
                                Color.white.opacity(0.12),
                                Color.primary.opacity(0.06),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: Color.black.opacity(0.06), radius: 8, x: 0, y: 3)
    }
}

extension View {
    func liquidGlassCard(cornerRadius: CGFloat = 14) -> some View {
        modifier(LiquidGlassCardModifier(cornerRadius: cornerRadius))
    }
}
