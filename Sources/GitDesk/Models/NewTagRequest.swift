import Foundation

struct NewTagRequest: Identifiable {
    let id = UUID()
    let commitSHA: String
    /// "a1b2c3d4 Fix login" — shown in the sheet so it's clear what gets tagged.
    let commitTitle: String
}
