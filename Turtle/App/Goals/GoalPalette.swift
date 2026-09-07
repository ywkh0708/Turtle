import SwiftUI

/// Fixed palette for goal color tags (stored as a name string on `Goal.colorTag`).
enum GoalPalette {
    static let names = ["turtle", "blue", "purple", "orange", "pink", "teal", "red"]

    static func color(_ name: String) -> Color {
        switch name {
        case "blue": return .blue
        case "purple": return .purple
        case "orange": return .orange
        case "pink": return .pink
        case "teal": return .teal
        case "red": return .red
        default: return Color(red: 0.30, green: 0.66, blue: 0.50) // turtle green
        }
    }
}
