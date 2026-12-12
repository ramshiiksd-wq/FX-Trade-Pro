import SwiftUI
import UIKit

/// "App Icon" section: pick the home-screen icon with iOS alternate app icons.
/// The default (primary) icon is "Liquid Glass"; the others are separate .appiconset sets
/// named "AppIcon-<id>" (see ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES in project.yml).
/// The grid thumbnails are small 180 px copies in the "Thumbs" folder of the asset catalog.
struct AppIconOption: Identifiable, Equatable {
    let id: String              // thumbnail suffix
    let name: String            // shown in the grid
    let alternateName: String?  // nil = primary icon

    static let all: [AppIconOption] = [
        AppIconOption(id: "liquid-glass", name: "Liquid Glass", alternateName: nil),
        AppIconOption(id: "glass-bubble-dark", name: "Glass Dark", alternateName: "AppIcon-glass-bubble-dark"),
        AppIconOption(id: "gold-bars", name: "Gold Bars", alternateName: "AppIcon-gold-bars"),
        AppIconOption(id: "classic-photo", name: "Classic", alternateName: "AppIcon-classic-photo"),
        AppIconOption(id: "gold-bubble", name: "Gold Bubble", alternateName: "AppIcon-gold-bubble"),
        AppIconOption(id: "gold-silhouette", name: "Gold Silhouette", alternateName: "AppIcon-gold-silhouette"),
        AppIconOption(id: "gold-line", name: "Gold Line", alternateName: "AppIcon-gold-line")
    ]
}

struct AppIconPickerCard: View {
    @State private var currentAlternate: String? = UIApplication.shared.alternateIconName
    @State private var errorText: String = ""
    @State private var busy = false

    private let columns = [GridItem(.adaptive(minimum: 78), spacing: 12, alignment: .top)]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("APP ICON")
                .font(.caption.bold())
                .foregroundColor(.gray)

            LazyVGrid(columns: columns, alignment: .center, spacing: 14) {
                ForEach(AppIconOption.all) { option in
                    let selected = option.alternateName == currentAlternate
                    Button {
                        select(option)
                    } label: {
                        VStack(spacing: 6) {
                            ZStack(alignment: .topTrailing) {
                                Image("thumb-\(option.id)")
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 60, height: 60)
                                    .clipShape(RoundedRectangle(cornerRadius: 13.5, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13.5, style: .continuous)
                                            .stroke(selected ? Color.yellow : Color.white.opacity(0.12),
                                                    lineWidth: selected ? 2.5 : 1)
                                    )
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 18))
                                        .foregroundStyle(.black, Color.yellow)
                                        .offset(x: 6, y: -6)
                                }
                            }
                            .frame(width: 66, height: 66)
                            Text(option.name)
                                .font(.caption2.weight(selected ? .bold : .regular))
                                .foregroundColor(selected ? Color.yellow : .white.opacity(0.85))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .accessibilityLabel("\(option.name) app icon")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }

            if !errorText.isEmpty {
                Text(errorText)
                    .font(.caption)
                    .foregroundColor(.yellow)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("iPhone shows a short \"icon changed\" notice when you switch. That is normal.")
                    .font(.caption2)
                    .foregroundColor(.gray)
            }
        }
        .padding()
        .glassCard()
        .onAppear { currentAlternate = UIApplication.shared.alternateIconName }
    }

    private func select(_ option: AppIconOption) {
        guard option.alternateName != UIApplication.shared.alternateIconName else { return }
        guard UIApplication.shared.supportsAlternateIcons else {
            errorText = "This device does not allow changing the app icon."
            return
        }
        errorText = ""
        busy = true
        UIApplication.shared.setAlternateIconName(option.alternateName) { error in
            DispatchQueue.main.async {
                busy = false
                if let error = error {
                    errorText = "Could not change the icon: \(error.localizedDescription)"
                }
                currentAlternate = UIApplication.shared.alternateIconName
            }
        }
    }
}
