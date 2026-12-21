//
//  AppPreferences.swift
//  JellyBoi
//
//  Created by Garrett Butchko on 11/05/26.
//

import SwiftUI
import Observation

/// Available accent colors in JellyBoi
public enum AppAccentColor: String, CaseIterable, Identifiable, Sendable {
    case indigo
    case blue
    case purple
    case pink
    case red
    case orange
    case yellow
    case green
    case mint
    case teal
    case cyan

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .blue: return "Blue"
        case .purple: return "Purple"
        case .indigo: return "Indigo"
        case .pink: return "Pink"
        case .red: return "Red"
        case .orange: return "Orange"
        case .yellow: return "Yellow"
        case .green: return "Green"
        case .mint: return "Mint"
        case .teal: return "Teal"
        case .cyan: return "Cyan"
        }
    }

    public var color: Color {
        switch self {
        case .blue: return Color.blue
        case .purple: return Color.purple
        case .indigo: return Color.indigo
        case .pink: return Color.pink
        case .red: return Color.red
        case .orange: return Color.orange
        case .yellow: return Color.yellow
        case .green: return Color.green
        case .mint: return Color.mint
        case .teal: return Color.teal
        case .cyan: return Color.cyan
        }
    }
}

/// Centralized user preferences backed by UserDefaults.
@Observable
public final class AppPreferences: @unchecked Sendable {
    private(set) static weak var active: AppPreferences?

    private enum Keys {
        // Keep the existing UserDefaults key so saved preferences persist across the rename.
        static let showHomeHero = "app_pref_show_home_trailer_hero"
        static let showDetailBlurredBackdrop = "app_pref_show_detail_blurred_backdrop"
        static let accentColor = "app_pref_accent_color"
    }

    public var showHomeHero: Bool {
        didSet {
            UserDefaults.standard.set(showHomeHero, forKey: Keys.showHomeHero)
        }
    }

    public var showDetailBlurredBackdrop: Bool {
        didSet {
            UserDefaults.standard.set(showDetailBlurredBackdrop, forKey: Keys.showDetailBlurredBackdrop)
        }
    }

    public var accentColorChoice: AppAccentColor {
        didSet {
            UserDefaults.standard.set(accentColorChoice.rawValue, forKey: Keys.accentColor)
        }
    }

    public var accentColor: Color {
        accentColorChoice.color
    }

    public init(registerAsActive: Bool = true) {
        let defaults = UserDefaults.standard

        if defaults.object(forKey: Keys.showHomeHero) == nil {
            self.showHomeHero = true
        } else {
            self.showHomeHero = defaults.bool(forKey: Keys.showHomeHero)
        }

        if defaults.object(forKey: Keys.showDetailBlurredBackdrop) == nil {
            self.showDetailBlurredBackdrop = true
        } else {
            self.showDetailBlurredBackdrop = defaults.bool(forKey: Keys.showDetailBlurredBackdrop)
        }

        if let savedAccent = defaults.string(forKey: Keys.accentColor),
           let choice = AppAccentColor(rawValue: savedAccent) {
            self.accentColorChoice = choice
        } else {
            self.accentColorChoice = .indigo
        }

        if registerAsActive {
            Self.active = self
        }
    }

    public func resetToDefaults() {
        showHomeHero = true
        showDetailBlurredBackdrop = true
        accentColorChoice = .indigo
    }
}

extension Color {
    /// App-wide dynamic accent color based on user preferences.
    public static var appAccent: Color {
        AppPreferences.active?.accentColorChoice.color ?? .indigo
    }
}
