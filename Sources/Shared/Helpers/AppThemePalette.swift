import SwiftUI

struct ThemePalette {
    let primary: Color
    let onPrimary: Color
    let primaryText: Color
    let primaryButtonFill: Color
    let success: Color
    let onSuccess: Color
    let warning: Color
    let onWarning: Color
    let risk: Color
    let onRisk: Color
    let doc: Color
    let onDoc: Color
    let finance: Color
    let onFinance: Color
    let inventory: Color
    let people: Color
    let journal: Color
    let photo: Color
    let calculations: Color
    let quotation: Color
    let primarySurface: Color
    let primarySurfaceSubtle: Color
    let riskSurface: Color
    let warningSurface: Color
    let docSurfaceSubtle: Color
    let successSurfaceSubtle: Color
    let financeSurface: Color
    let mutedSurface: Color
    let canvasBackground: Color
    let cardBackground: Color
    let subCardBackground: Color
    let engineeringStroke: Color
    let primaryUIColor: UIColor
    let successUIColor: UIColor
    let warningUIColor: UIColor
    let riskUIColor: UIColor
    let docUIColor: UIColor
    let financeUIColor: UIColor
    let inventoryUIColor: UIColor
    let peopleUIColor: UIColor
    let journalUIColor: UIColor
    let photoUIColor: UIColor
    let calculationsUIColor: UIColor
    let quotationUIColor: UIColor

    static func make(
        primary: (light: UIColor, dark: UIColor),
        onPrimary: Color,
        success: (light: UIColor, dark: UIColor),
        warning: (light: UIColor, dark: UIColor),
        risk: (light: UIColor, dark: UIColor),
        doc: (light: UIColor, dark: UIColor),
        finance: (light: UIColor, dark: UIColor),
        inventory: (light: UIColor, dark: UIColor),
        people: (light: UIColor, dark: UIColor),
        journal: (light: UIColor, dark: UIColor),
        photo: (light: UIColor, dark: UIColor),
        calculations: (light: UIColor, dark: UIColor),
        quotation: (light: UIColor, dark: UIColor),
        canvasBackground: Color = ThemeSurfaceDefaults.canvasBackground,
        cardBackground: Color = ThemeSurfaceDefaults.cardBackground,
        subCardBackground: Color = ThemeSurfaceDefaults.subCardBackground,
        engineeringStroke: Color = ThemeSurfaceDefaults.engineeringStroke,
        increasedContrast: Bool = false
    ) -> ThemePalette {
        let contrast = ThemeContrast(increased: increasedContrast)
        let onSemantic = Color(light: .white, dark: .black)
        return ThemePalette(
            primary: Color(light: primary.light, dark: primary.dark),
            onPrimary: onPrimary,
            primaryText: contrast.text(primary),
            primaryButtonFill: contrast.buttonFill(primary.light),
            success: contrast.text(success),
            onSuccess: onSemantic,
            warning: contrast.text(warning),
            onWarning: onSemantic,
            risk: contrast.text(risk),
            onRisk: onSemantic,
            doc: contrast.text(doc),
            onDoc: onSemantic,
            finance: contrast.text(finance),
            onFinance: onSemantic,
            inventory: contrast.text(inventory),
            people: contrast.text(people),
            journal: contrast.text(journal),
            photo: contrast.text(photo),
            calculations: contrast.text(calculations),
            quotation: contrast.text(quotation),
            primarySurface: contrast.surface(primary, light: 0.14, dark: 0.24),
            primarySurfaceSubtle: contrast.surface(primary, light: 0.08, dark: 0.16),
            riskSurface: contrast.surface(risk, light: 0.13, dark: 0.22),
            warningSurface: contrast.surface(warning, light: 0.12, dark: 0.22),
            docSurfaceSubtle: contrast.surface(doc, light: 0.10, dark: 0.20),
            successSurfaceSubtle: contrast.surface(success, light: 0.10, dark: 0.20),
            financeSurface: contrast.surface(finance, light: 0.12, dark: 0.22),
            mutedSurface: contrast.surface(people, light: 0.12, dark: 0.22),
            canvasBackground: canvasBackground,
            cardBackground: cardBackground,
            subCardBackground: subCardBackground,
            engineeringStroke: contrast.adaptiveStroke(standard: engineeringStroke),
            primaryUIColor: primary.light,
            successUIColor: success.light,
            warningUIColor: warning.light,
            riskUIColor: risk.light,
            docUIColor: doc.light,
            financeUIColor: finance.light,
            inventoryUIColor: inventory.light,
            peopleUIColor: people.light,
            journalUIColor: journal.light,
            photoUIColor: photo.light,
            calculationsUIColor: calculations.light,
            quotationUIColor: quotation.light
        )
    }
}

private struct ThemeContrast {
    let increased: Bool

    // Mix the opaque sRGB pigments once per palette. Keep the original pigments
    // for swatches and washes. Tests cover both plain and tinted reading surfaces.
    func text(_ pigment: (light: UIColor, dark: UIColor)) -> Color {
        adaptive(
            light: mix(pigment.light, toward: 0, amount: 0.28),
            dark: mix(pigment.dark, toward: 1, amount: 0.28),
            highLight: mix(pigment.light, toward: 0, amount: 0.48),
            highDark: mix(pigment.dark, toward: 1, amount: 0.55)
        )
    }

    // White labels require a dark fill even in dark appearance.
    func buttonFill(_ pigment: UIColor) -> Color {
        adaptive(
            light: mix(pigment, toward: 0, amount: 0.20),
            dark: mix(pigment, toward: 0, amount: 0.16),
            highLight: mix(pigment, toward: 0, amount: 0.40),
            highDark: mix(pigment, toward: 0, amount: 0.37)
        )
    }

    func surface(_ pigment: (light: UIColor, dark: UIColor), light: CGFloat, dark: CGFloat) -> Color {
        adaptive(
            light: pigment.light.withAlphaComponent(light),
            dark: pigment.dark.withAlphaComponent(dark),
            highLight: pigment.light.withAlphaComponent(min(light, 0.10)),
            highDark: pigment.dark.withAlphaComponent(min(dark, 0.17))
        )
    }

    func adaptiveStroke(standard: Color) -> Color {
        if increased { return ThemeSurfaceDefaults.highContrastStroke }
        let normal = UIColor(standard)
        let strong = UIColor(ThemeSurfaceDefaults.highContrastStroke)
        return Color(uiColor: UIColor { traits in
            (traits.accessibilityContrast == .high ? strong : normal).resolvedColor(with: traits)
        })
    }

    private func adaptive(light: UIColor, dark: UIColor, highLight: UIColor, highDark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            let high = increased || traits.accessibilityContrast == .high
            if traits.userInterfaceStyle == .dark { return high ? highDark : dark }
            return high ? highLight : light
        })
    }

    private func mix(_ color: UIColor, toward target: CGFloat, amount: CGFloat) -> UIColor {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return color }
        func channel(_ value: CGFloat) -> CGFloat { value + (target - value) * amount }
        return UIColor(red: channel(red), green: channel(green), blue: channel(blue), alpha: alpha)
    }
}

private enum ThemeSurfaceDefaults {
    static let canvasBackground = Color(
        light: UIColor(red: 0.949, green: 0.953, blue: 0.961, alpha: 1),
        dark: UIColor(red: 0.055, green: 0.071, blue: 0.090, alpha: 1)
    )
    static let cardBackground = Color(
        light: UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 1),
        dark: UIColor(red: 0.086, green: 0.110, blue: 0.137, alpha: 1)
    )
    static let subCardBackground = Color(
        light: UIColor(red: 0.969, green: 0.973, blue: 0.980, alpha: 1),
        dark: UIColor(red: 0.118, green: 0.149, blue: 0.188, alpha: 1)
    )
    static let engineeringStroke = Color(
        light: UIColor(red: 0.847, green: 0.871, blue: 0.902, alpha: 1),
        dark: UIColor(red: 0.176, green: 0.216, blue: 0.267, alpha: 1)
    )
    static let highContrastCanvas = Color(
        light: UIColor(red: 0.922, green: 0.933, blue: 0.949, alpha: 1),
        dark: UIColor(red: 0.020, green: 0.027, blue: 0.039, alpha: 1)
    )
    static let highContrastCard = Color(
        light: UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 1),
        dark: UIColor(red: 0.063, green: 0.078, blue: 0.102, alpha: 1)
    )
    static let highContrastSubCard = Color(
        light: UIColor(red: 0.953, green: 0.961, blue: 0.973, alpha: 1),
        dark: UIColor(red: 0.102, green: 0.125, blue: 0.161, alpha: 1)
    )
    static let highContrastStroke = Color(
        light: UIColor(red: 0.451, green: 0.502, blue: 0.561, alpha: 1),
        dark: UIColor(red: 0.420, green: 0.486, blue: 0.569, alpha: 1)
    )
}

enum AppTheme: String, CaseIterable {
    case warmAmber = "warm_amber"
    case dropboxBlue = "dropbox_blue"
    case jiangnanSpring = "jiangnan_spring"
    case highContrast = "high_contrast"

    var displayName: String {
        switch self {
        case .dropboxBlue: return AppLocalization.string("晴空蓝")
        case .jiangnanSpring: return AppLocalization.string("江南春")
        case .warmAmber: return AppLocalization.string("暖橙")
        case .highContrast: return AppLocalization.string("theme.highContrast")
        }
    }

    static var current: AppTheme {
        UserPreferencesStore.shared.currentTheme
    }

    func apply() {
        UserPreferencesStore.shared.set(rawValue, for: UserPreferenceKeys.appTheme)
    }

    var palette: ThemePalette {
        switch self {
        case .dropboxBlue: Palettes.dropboxBlue
        case .jiangnanSpring: Palettes.jiangnanSpring
        case .warmAmber: Palettes.warmAmber
        case .highContrast: Palettes.highContrast
        }
    }

    // Cache only the immutable providers. AppTheme.current still observes theme changes,
    // and each color resolves against the view's current light or dark appearance.
    private enum Palettes {
        static let dropboxBlue = ThemePalette.make(
            primary: (UIColor(red: 0.082, green: 0.341, blue: 0.600, alpha: 1),
                      UIColor(red: 0.302, green: 0.608, blue: 0.941, alpha: 1)),
            onPrimary: Color(light: .white, dark: .black),
            success: (UIColor(red: 0.078, green: 0.478, blue: 0.282, alpha: 1),
                      UIColor(red: 0.259, green: 0.831, blue: 0.541, alpha: 1)),
            warning: (UIColor(red: 0.725, green: 0.392, blue: 0.000, alpha: 1),
                      UIColor(red: 0.969, green: 0.690, blue: 0.271, alpha: 1)),
            risk: (UIColor(red: 0.788, green: 0.165, blue: 0.165, alpha: 1),
                   UIColor(red: 1.000, green: 0.420, blue: 0.420, alpha: 1)),
            doc: (UIColor(red: 0.082, green: 0.341, blue: 0.600, alpha: 1),
                  UIColor(red: 0.302, green: 0.608, blue: 0.941, alpha: 1)),
            finance: (UIColor(red: 0.725, green: 0.392, blue: 0.000, alpha: 1),
                      UIColor(red: 0.969, green: 0.690, blue: 0.271, alpha: 1)),
            inventory: (UIColor(red: 0.078, green: 0.478, blue: 0.282, alpha: 1),
                        UIColor(red: 0.259, green: 0.831, blue: 0.541, alpha: 1)),
            people: (UIColor(red: 0.322, green: 0.396, blue: 0.478, alpha: 1),
                     UIColor(red: 0.576, green: 0.655, blue: 0.745, alpha: 1)),
            journal: (UIColor(red: 0.082, green: 0.341, blue: 0.600, alpha: 1),
                      UIColor(red: 0.302, green: 0.608, blue: 0.941, alpha: 1)),
            photo: (UIColor(red: 0.788, green: 0.165, blue: 0.165, alpha: 1),
                    UIColor(red: 1.000, green: 0.420, blue: 0.420, alpha: 1)),
            calculations: (UIColor(red: 0.082, green: 0.341, blue: 0.600, alpha: 1),
                           UIColor(red: 0.302, green: 0.608, blue: 0.941, alpha: 1)),
            quotation: (UIColor(red: 0.725, green: 0.392, blue: 0.000, alpha: 1),
                        UIColor(red: 0.969, green: 0.690, blue: 0.271, alpha: 1))
        )

        static let jiangnanSpring = ThemePalette.make(
            primary: (UIColor(red: 0.078, green: 0.424, blue: 0.325, alpha: 1),
                      UIColor(red: 0.302, green: 0.714, blue: 0.675, alpha: 1)),
            onPrimary: Color(light: .white, dark: .black),
            success: (UIColor(red: 0.125, green: 0.502, blue: 0.239, alpha: 1),
                      UIColor(red: 0.427, green: 0.835, blue: 0.549, alpha: 1)),
            warning: (UIColor(red: 0.780, green: 0.420, blue: 0.040, alpha: 1),
                      UIColor(red: 0.940, green: 0.580, blue: 0.200, alpha: 1)),
            risk: (UIColor(red: 0.788, green: 0.165, blue: 0.196, alpha: 1),
                   UIColor(red: 0.950, green: 0.380, blue: 0.410, alpha: 1)),
            doc: (UIColor(red: 0.180, green: 0.430, blue: 0.600, alpha: 1),
                  UIColor(red: 0.520, green: 0.720, blue: 0.860, alpha: 1)),
            finance: (UIColor(red: 0.740, green: 0.450, blue: 0.100, alpha: 1),
                      UIColor(red: 0.880, green: 0.680, blue: 0.320, alpha: 1)),
            inventory: (UIColor(red: 0.450, green: 0.380, blue: 0.640, alpha: 1),
                        UIColor(red: 0.700, green: 0.640, blue: 0.820, alpha: 1)),
            people: (UIColor(red: 0.300, green: 0.480, blue: 0.500, alpha: 1),
                     UIColor(red: 0.600, green: 0.740, blue: 0.740, alpha: 1)),
            journal: (UIColor(red: 0.620, green: 0.520, blue: 0.360, alpha: 1),
                      UIColor(red: 0.850, green: 0.790, blue: 0.670, alpha: 1)),
            photo: (UIColor(red: 0.700, green: 0.340, blue: 0.340, alpha: 1),
                    UIColor(red: 0.840, green: 0.540, blue: 0.520, alpha: 1)),
            calculations: (UIColor(red: 0.180, green: 0.430, blue: 0.600, alpha: 1),
                           UIColor(red: 0.540, green: 0.720, blue: 0.860, alpha: 1)),
            quotation: (UIColor(red: 0.680, green: 0.460, blue: 0.240, alpha: 1),
                        UIColor(red: 0.860, green: 0.690, blue: 0.500, alpha: 1))
        )

        // Both amber fills have higher contrast with black text.
        static let warmAmber = ThemePalette.make(
            primary: (UIColor(red: 0.851, green: 0.365, blue: 0.078, alpha: 1),
                      UIColor(red: 0.961, green: 0.510, blue: 0.220, alpha: 1)),
            onPrimary: .black,
            success: (UIColor(red: 0.078, green: 0.478, blue: 0.282, alpha: 1),
                      UIColor(red: 0.247, green: 0.820, blue: 0.518, alpha: 1)),
            warning: (UIColor(red: 0.710, green: 0.384, blue: 0.000, alpha: 1),
                      UIColor(red: 0.969, green: 0.690, blue: 0.271, alpha: 1)),
            risk: (UIColor(red: 0.788, green: 0.165, blue: 0.165, alpha: 1),
                   UIColor(red: 1.000, green: 0.420, blue: 0.420, alpha: 1)),
            doc: (UIColor(red: 0.098, green: 0.353, blue: 0.651, alpha: 1),
                  UIColor(red: 0.384, green: 0.659, blue: 0.973, alpha: 1)),
            finance: (UIColor(red: 0.851, green: 0.365, blue: 0.078, alpha: 1),
                      UIColor(red: 0.961, green: 0.510, blue: 0.220, alpha: 1)),
            inventory: (UIColor(red: 0.078, green: 0.478, blue: 0.282, alpha: 1),
                        UIColor(red: 0.247, green: 0.820, blue: 0.518, alpha: 1)),
            people: (UIColor(red: 0.353, green: 0.396, blue: 0.447, alpha: 1),
                     UIColor(red: 0.604, green: 0.651, blue: 0.706, alpha: 1)),
            journal: (UIColor(red: 0.098, green: 0.353, blue: 0.651, alpha: 1),
                      UIColor(red: 0.384, green: 0.659, blue: 0.973, alpha: 1)),
            photo: (UIColor(red: 0.788, green: 0.165, blue: 0.165, alpha: 1),
                    UIColor(red: 1.000, green: 0.420, blue: 0.420, alpha: 1)),
            calculations: (UIColor(red: 0.098, green: 0.353, blue: 0.651, alpha: 1),
                           UIColor(red: 0.384, green: 0.659, blue: 0.973, alpha: 1)),
            quotation: (UIColor(red: 0.710, green: 0.384, blue: 0.000, alpha: 1),
                        UIColor(red: 0.969, green: 0.690, blue: 0.271, alpha: 1))
        )

        // Sunlight Field High-Contrast mode for direct outdoor glare.
        static let highContrast = ThemePalette.make(
            primary: (UIColor(red: 0.067, green: 0.067, blue: 0.067, alpha: 1),
                      UIColor(red: 1.000, green: 0.831, blue: 0.231, alpha: 1)),
            onPrimary: Color(light: .white, dark: .black),
            success: (UIColor(red: 0.043, green: 0.420, blue: 0.212, alpha: 1),
                      UIColor(red: 0.298, green: 0.910, blue: 0.541, alpha: 1)),
            warning: (UIColor(red: 0.702, green: 0.325, blue: 0.000, alpha: 1),
                      UIColor(red: 1.000, green: 0.741, blue: 0.231, alpha: 1)),
            risk: (UIColor(red: 0.722, green: 0.047, blue: 0.047, alpha: 1),
                   UIColor(red: 1.000, green: 0.400, blue: 0.400, alpha: 1)),
            doc: (UIColor(red: 0.043, green: 0.302, blue: 0.635, alpha: 1),
                  UIColor(red: 0.400, green: 0.698, blue: 1.000, alpha: 1)),
            finance: (UIColor(red: 0.702, green: 0.325, blue: 0.000, alpha: 1),
                      UIColor(red: 1.000, green: 0.831, blue: 0.231, alpha: 1)),
            inventory: (UIColor(red: 0.043, green: 0.420, blue: 0.212, alpha: 1),
                        UIColor(red: 0.298, green: 0.910, blue: 0.541, alpha: 1)),
            people: (UIColor(red: 0.231, green: 0.251, blue: 0.275, alpha: 1),
                     UIColor(red: 0.816, green: 0.843, blue: 0.871, alpha: 1)),
            journal: (UIColor(red: 0.043, green: 0.302, blue: 0.635, alpha: 1),
                      UIColor(red: 0.400, green: 0.698, blue: 1.000, alpha: 1)),
            photo: (UIColor(red: 0.722, green: 0.047, blue: 0.047, alpha: 1),
                    UIColor(red: 1.000, green: 0.400, blue: 0.400, alpha: 1)),
            calculations: (UIColor(red: 0.043, green: 0.302, blue: 0.635, alpha: 1),
                           UIColor(red: 0.400, green: 0.698, blue: 1.000, alpha: 1)),
            quotation: (UIColor(red: 0.702, green: 0.325, blue: 0.000, alpha: 1),
                        UIColor(red: 1.000, green: 0.741, blue: 0.231, alpha: 1)),
            canvasBackground: ThemeSurfaceDefaults.highContrastCanvas,
            cardBackground: ThemeSurfaceDefaults.highContrastCard,
            subCardBackground: ThemeSurfaceDefaults.highContrastSubCard,
            engineeringStroke: ThemeSurfaceDefaults.highContrastStroke,
            increasedContrast: true
        )
    }
}
