#if os(macOS)
import SwiftUI
import WorkbenchCore

/// 卡片背景：控件底色 + 细边框，深浅色模式都由系统颜色决定。
struct Card: ViewModifier {
    var padding: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
    }
}

extension View {
    func card(padding: CGFloat = 16) -> some View { modifier(Card(padding: padding)) }
}

/// 页面统一的外框：标题 + 副标题，内容最宽 1100、左对齐，超出时整页滚动。
struct Page<Content: View, Accessory: View>: View {
    let title: String
    var subtitle: String = ""
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.largeTitle.weight(.semibold))
                        if !subtitle.isEmpty {
                            Text(subtitle).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    accessory()
                }
                content()
            }
            .padding(28)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

extension Page where Accessory == EmptyView {
    init(title: String, subtitle: String = "", @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, subtitle: subtitle, accessory: { EmptyView() }, content: content)
    }
}

struct SectionHeader<Accessory: View>: View {
    let title: String
    var detail: String = ""
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title).font(.title3.weight(.semibold))
            if !detail.isEmpty {
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            accessory()
        }
    }
}

extension SectionHeader where Accessory == EmptyView {
    init(_ title: String, detail: String = "") {
        self.init(title: title, detail: detail, accessory: { EmptyView() })
    }
}

/// 空列表提示
struct EmptyNote: View {
    let text: String
    var body: some View {
        Text(text).foregroundStyle(.secondary).card()
    }
}

/// 小标签（补卡、时间重叠等）
struct Badge: View {
    let text: String
    var color: Color = .accentColor
    var body: some View {
        Text(text)
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .background(Capsule().fill(color.opacity(0.15)))
    }
}

/// 自动换行的横向排列（资源标签）。
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

enum Style {
    static func priorityColor(_ priority: String) -> Color {
        switch priority {
        case Priorities.urgent: .red
        case Priorities.high: .orange
        case Priorities.low: .green
        default: .blue
        }
    }

    static func resourceIcon(_ kind: String) -> String {
        switch kind {
        case ResourceKinds.file: "doc"
        case ResourceKinds.app: "app.dashed"
        default: "globe"
        }
    }
}
#endif
