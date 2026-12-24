import SwiftUI
import UIKit

// Glass-and-blue look from the user's original project and old-design screenshot.
// Background stops match the reference PNG: #112353 → #070f25 → #040711.
enum Theme {
    static let accent = Color(red: 0.23, green: 0.55, blue: 1.0)
    static let up     = Color(red: 0.18, green: 0.90, blue: 0.65)
    static let down   = Color(red: 1.00, green: 0.36, blue: 0.45)
    static let muted  = Color(red: 0.55, green: 0.59, blue: 0.69)
    /// Translucent white wash. Looks navy only when the canvas behind it is navy, not black.
    static let card   = Color.white.opacity(0.055)
    static let cardStroke = Color.white.opacity(0.09)
    static let fieldFill = Color.white.opacity(0.10)
    static let screenTop    = Color(red: 17.0/255.0, green: 35.0/255.0, blue: 83.0/255.0)  // #112353
    static let screenMid    = Color(red:  7.0/255.0, green: 15.0/255.0, blue: 37.0/255.0)  // #070f25
    static let screenBottom = Color(red:  4.0/255.0, green:  7.0/255.0, blue: 17.0/255.0)  // #040711
    static let screenBG = LinearGradient(
        colors: [screenTop, screenMid, screenBottom],
        startPoint: .top, endPoint: .bottom)
    /// Solid fallback used to paint UIKit windows / hosting / nav controllers (dark mode defaults to black).
    static let canvasUIColor = UIColor(red: 17.0/255.0, green: 35.0/255.0, blue: 83.0/255.0, alpha: 1)
    /// Original TradingView page colour `#0a0d14`.
    static let webViewBG = UIColor(red: 10.0 / 255.0, green: 13.0 / 255.0, blue: 20.0 / 255.0, alpha: 1)
    static let webViewCSS = "#0a0d14"
    static let refreshTint = UIColor(red: 0.23, green: 0.55, blue: 1.0, alpha: 1)
    /// Extra scroll-content margin so the last card can be scrolled fully above the
    /// floating pill on the 17 Pro Max (440 x 956 pt). Content itself uses the full
    /// height and scrolls *behind* the pill — no dead empty gap above the bar.
    static let scrollTabClearance: CGFloat = 104

    /// Transparent nav chrome so the navy gradient is continuous under the large
    /// title and pull-to-refresh (no black bands). There is no native tab bar.
    static func applyChrome() {
        let tab = UITabBarAppearance()
        tab.configureWithTransparentBackground()
        tab.backgroundColor = .clear
        tab.shadowColor = .clear
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
        UITabBar.appearance().isTranslucent = true
        UITabBar.appearance().backgroundColor = .clear
        UITabBar.appearance().barTintColor = .clear
        UITabBar.appearance().shadowImage = UIImage()
        UITabBar.appearance().backgroundImage = UIImage()

        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.backgroundColor = .clear
        nav.shadowColor = .clear
        nav.backgroundEffect = nil
        nav.titleTextAttributes = [.foregroundColor: UIColor.white]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
        UINavigationBar.appearance().compactScrollEdgeAppearance = nav
        UINavigationBar.appearance().isTranslucent = true
        UINavigationBar.appearance().barTintColor = .clear
        UINavigationBar.appearance().backgroundColor = .clear
        UINavigationBar.appearance().setBackgroundImage(UIImage(), for: .default)
        UINavigationBar.appearance().shadowImage = UIImage()

        UIRefreshControl.appearance().tintColor = refreshTint
        UIRefreshControl.appearance().backgroundColor = .clear
        UIScrollView.appearance().backgroundColor = .clear
        UITableView.appearance().backgroundColor = .clear
        UITableViewCell.appearance().backgroundColor = .clear
        UICollectionView.appearance().backgroundColor = .clear
        UIWindow.appearance().backgroundColor = canvasUIColor
    }
}

/// Floating pill tab bar with a glowing active icon. Ported from the user's original project.
struct FloatingTabBar: View {
    @Binding var selection: Int
    let items: [(icon: String, label: String)]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                Button { selection = i } label: {
                    Image(systemName: items[i].icon)
                        .font(.system(size: items.count > 8 ? 16 : items.count > 6 ? 18 : 20, weight: .semibold))
                        .foregroundColor(selection == i ? .white : Theme.muted)
                        .frame(width: items.count > 8 ? 32 : items.count > 7 ? 36 : (items.count > 6 ? 40 : (items.count > 5 ? 46 : 52)), height: items.count > 6 ? 40 : (items.count > 5 ? 46 : 52))   // 3.2.29: six tabs fit 375 pt; 3.2.34: seven
                        .background(Circle().fill(selection == i ? Theme.accent : Color.clear))
                        .shadow(color: selection == i ? Theme.accent.opacity(0.6) : Color.clear, radius: 12, x: 0, y: 4)
                }
                .accessibilityLabel(items[i].label)
                if i < items.count - 1 { Spacer(minLength: 0) }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Capsule().fill(Color(red: 0.07, green: 0.10, blue: 0.18).opacity(0.94)))
        .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1))
        .padding(.horizontal, 24)
        .padding(.bottom, 6)
    }
}

/// Paints UIKit windows, hosting controllers and navigation controllers navy.
/// SwiftUI's gradient is otherwise covered by dark-mode system black.
struct FXSystemBackgroundPaint: UIViewRepresentable {
    func makeUIView(context: Context) -> FXNavyPaintView { FXNavyPaintView() }
    func updateUIView(_ uiView: FXNavyPaintView, context: Context) { uiView.paint() }
}

final class FXNavyPaintView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        paint()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        paint()
    }

    func paint() {
        let navy = Theme.canvasUIColor
        if let window {
            window.backgroundColor = navy
            Self.installGradient(on: window)
        }
        var view: UIView? = superview
        while let current = view {
            if current is UITabBar {
                current.isHidden = true
            } else if current is UIScrollView {
                current.backgroundColor = .clear
                (current as? UITableView)?.backgroundColor = .clear
            } else if !(current is UIWindow)
                        && !(current is UINavigationBar)
                        && !(current is UIToolbar)
                        && !(current is UIControl)
                        && !(current is UIVisualEffectView)
                        && !(current is UIImageView)
                        && !(current is UILabel)
                        && !(current is UITextField)
                        && !(current is UICollectionViewCell)
                        && !(current is UITableViewCell) {
                let typeName = String(describing: type(of: current))
                let isContainer = typeName.contains("Hosting")
                    || typeName.contains("NavigationController")
                    || typeName.contains("NavigationTransition")
                    || typeName.contains("TabBarController")
                    || typeName.contains("UIViewControllerWrapper")
                    || typeName.contains("SystemBackground")
                    || typeName.contains("BarBackground")
                let isBlackFill: Bool = {
                    guard let bg = current.backgroundColor else { return false }
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
                    guard bg.getRed(&r, green: &g, blue: &b, alpha: &a), a > 0.8 else {
                        return bg == .black || bg == .systemBackground || bg == .secondarySystemBackground
                    }
                    // Black, or the solid navy fallback — keep containers clear so the gradient shows.
                    let isNavySolid = abs(r - 17.0/255.0) < 0.02 && abs(g - 35.0/255.0) < 0.02 && abs(b - 83.0/255.0) < 0.02
                    return (r < 0.04 && g < 0.04 && b < 0.04) || isNavySolid
                }()
                if isContainer || isBlackFill {
                    current.backgroundColor = .clear
                }
            }
            view = current.superview
        }
        if let root = window?.rootViewController {
            Self.paintController(root)
        }
    }

    private static let gradientName = "fx.navy.gradient"

    private static func installGradient(on window: UIWindow) {
        if let existing = window.layer.sublayers?.first(where: { $0.name == gradientName }) as? CAGradientLayer {
            existing.frame = window.bounds
            return
        }
        let layer = CAGradientLayer()
        layer.name = gradientName
        layer.colors = [
            UIColor(red: 17.0/255.0, green: 35.0/255.0, blue: 83.0/255.0, alpha: 1).cgColor,
            UIColor(red:  7.0/255.0, green: 15.0/255.0, blue: 37.0/255.0, alpha: 1).cgColor,
            UIColor(red:  4.0/255.0, green:  7.0/255.0, blue: 17.0/255.0, alpha: 1).cgColor,
        ]
        layer.locations = [0, 0.5, 1]
        layer.startPoint = CGPoint(x: 0.5, y: 0)
        layer.endPoint = CGPoint(x: 0.5, y: 1)
        layer.frame = window.bounds
        window.layer.insertSublayer(layer, at: 0)
    }

    private static func paintController(_ vc: UIViewController) {
        vc.view.backgroundColor = .clear
        if let tab = vc as? UITabBarController {
            tab.tabBar.isHidden = true
            tab.tabBar.alpha = 0
        }
        vc.children.forEach { paintController($0) }
        if let presented = vc.presentedViewController {
            paintController(presented)
        }
    }
}

/// Solid filled action button so labels stay visible.
private struct SolidProminentButtonStyle: ButtonStyle {
    var tint: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(tint.opacity(configuration.isPressed ? 0.82 : 1.0))
            )
    }
}

private struct SolidBorderedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(configuration.isPressed ? 0.14 : 0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.10), lineWidth: 1)
            )
    }
}

struct ThemedScreenBackground: View {
    var body: some View {
        Theme.screenBG.ignoresSafeArea()
    }
}

extension View {
    /// Rounded navy card with a thin light border — exact style from the original project.
    func glassCard(radius: CGFloat = 20) -> some View {
        self
            .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 1))
    }

    /// Capsule chip. Selected chips keep a solid gold fill; others use a light wash (no Liquid Glass).
    func glassChip(selected: Bool = false, selectedColor: Color = Color.yellow, tint: Color = Color.clear) -> some View {
        modifier(GlassChipModifier(selected: selected, selectedColor: selectedColor, tint: tint))
    }

    func glassCardGroup() -> some View { self }

    func glassProminentButton(tint: Color = Theme.accent) -> some View {
        self.buttonStyle(SolidProminentButtonStyle(tint: tint))
    }

    func glassButton() -> some View {
        self.buttonStyle(SolidBorderedButtonStyle())
    }

    func tabScrollClearance() -> some View {
        self.contentMargins(.bottom, Theme.scrollTabClearance, for: .scrollContent)
    }

    func fxLargeTitle() -> some View {
        self
            .navigationBarTitleDisplayMode(.large)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
    }

    func fxThemedCanvas() -> some View {
        self
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .background {
                ZStack {
                    ThemedScreenBackground()
                    FXSystemBackgroundPaint()
                        .allowsHitTesting(false)
                }
                .ignoresSafeArea()
            }
            .onAppear { Theme.applyChrome() }
    }

    /// Put the navy gradient *inside* the NavigationStack (on the ScrollView)
    /// so it sits in front of the UIKit nav/scroll view, which is black in dark
    /// mode and was covering the canvas on tabs that were not visible at launch
    /// (Pairs, and any tab opened after Market).
    func fxNavyScroll() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background { ThemedScreenBackground() }
    }

    func fxNavyFill() -> some View {
        self.background { ThemedScreenBackground() }
    }

    func fxClearScrollBackground() -> some View {
        self.scrollContentBackground(.hidden)
    }

    func fxField() -> some View {
        self
            .foregroundStyle(Color.white)
            .tint(Theme.accent)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.fieldFill)
            )
    }

    /// SecureField's built-in prompt is often invisible on iOS 26 when a custom
    /// fill and `.foregroundStyle(.white)` are applied. Draw our own placeholder.
    func fxSecureField(placeholder: String, isEmpty: Bool) -> some View {
        self
            .padding(12)
            .foregroundStyle(Color.white)
            .tint(Theme.accent)
            .background(alignment: .leading) {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.fieldFill)
                    .overlay(alignment: .leading) {
                        if isEmpty {
                            Text(placeholder)
                                .foregroundColor(Color.white.opacity(0.45))
                                .padding(.leading, 12)
                                .allowsHitTesting(false)
                        }
                    }
            }
    }
}

private struct GlassChipModifier: ViewModifier {
    let selected: Bool
    let selectedColor: Color
    let tint: Color

    func body(content: Content) -> some View {
        if selected {
            content
                .foregroundStyle(Color.black)
                .background(selectedColor, in: Capsule())
        } else if tint != Color.clear {
            content.background(tint, in: Capsule())
        } else {
            content.background(Color.white.opacity(0.08), in: Capsule())
        }
    }
}
