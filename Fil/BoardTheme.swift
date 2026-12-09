import SwiftUI

struct BoardTheme: Identifiable, Equatable {
    let id: String
    let title: String
    let lightSquare: Color
    let darkSquare: Color
    let lastMove: Color
    let selection: Color

    /// A premove is drawn like the last move, in a light red that stays readable on every theme.
    var premove: Color {
        Color(red: 0.93, green: 0.52, blue: 0.52)
    }
}

/// Board colours come from the asset catalog, in `BoardThemes/<Theme>/theme<Theme><Role>`.
enum BoardThemes {
    static let all: [BoardTheme] = [
        BoardTheme(
            id: "green",
            title: "Green",
            lightSquare: Color("themeGreenLight"),
            darkSquare: Color("themeGreenDark"),
            lastMove: Color("themeGreenLastMove"),
            selection: Color("themeGreenSelection")
        ),
        BoardTheme(
            id: "brown",
            title: "Brown",
            lightSquare: Color("themeBrownLight"),
            darkSquare: Color("themeBrownDark"),
            lastMove: Color("themeBrownLastMove"),
            selection: Color("themeBrownSelection")
        ),
        BoardTheme(
            id: "blue",
            title: "Blue",
            lightSquare: Color("themeBlueLight"),
            darkSquare: Color("themeBlueDark"),
            lastMove: Color("themeBlueLastMove"),
            selection: Color("themeBlueSelection")
        ),
        BoardTheme(
            id: "gray",
            title: "Gray",
            lightSquare: Color("themeGrayLight"),
            darkSquare: Color("themeGrayDark"),
            lastMove: Color("themeGrayLastMove"),
            selection: Color("themeGraySelection")
        ),
        BoardTheme(
            id: "midnight",
            title: "Midnight",
            lightSquare: Color("themeMidnightLight"),
            darkSquare: Color("themeMidnightDark"),
            lastMove: Color("themeMidnightLastMove"),
            selection: Color("themeMidnightSelection")
        )
    ]

    static let fallback = all[0]

    static func theme(id: String) -> BoardTheme {
        all.first { $0.id == id } ?? fallback
    }
}
