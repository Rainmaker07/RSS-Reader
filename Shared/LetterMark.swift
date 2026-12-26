import SwiftUI

/// Letter tile for a feed, coloured by its address.
struct LetterMark: View {
    var title: String
    var url: String
    var size: CGFloat = 30

    private static let palette: [Color] = [
        Color(red: 0.14, green: 0.29, blue: 0.40), Color(red: 0.24, green: 0.48, blue: 0.44),
        Color(red: 0.70, green: 0.23, blue: 0.28), Color(red: 0.29, green: 0.31, blue: 0.61),
        Color(red: 0.54, green: 0.35, blue: 0.00), Color(red: 0.12, green: 0.44, blue: 0.70),
        Color(red: 0.36, green: 0.38, blue: 0.43), Color(red: 0.48, green: 0.25, blue: 0.50),
    ]

    var body: some View {
        let hash = url.unicodeScalars.reduce(UInt32(2_166_136_261)) { ($0 ^ $1.value) &* 16_777_619 }
        let seed = (hash ^ (hash >> 15)) >> 4
        Text(title.first.map { String($0).uppercased() } ?? "•")
            .font(.system(size: size * 0.56, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Self.palette[Int(seed % UInt32(Self.palette.count))], in: .rect(cornerRadius: size * 0.28, style: .continuous))
            .accessibilityHidden(true)
    }
}
