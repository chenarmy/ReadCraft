import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// v1.4 配色（docs/design/v1.4-spec.md 第 7 节）：暖纸底、墨色文字、橙色主色。
/// 卡片默认不描边，靠留白和柔和阴影分层。
enum Arco {
    private static func hex(_ v: UInt32) -> Color {
        Color(
            red: Double((v >> 16) & 0xFF) / 255.0,
            green: Double((v >> 8) & 0xFF) / 255.0,
            blue: Double(v & 0xFF) / 255.0
        )
    }

    static let primary = hex(0xE2551B)
    static let primaryLight = hex(0xFCE7D8)
    static let primaryBorder = hex(0xF5C4A8)

    static let success = hex(0x2E9E4F)
    static let successLight = hex(0xE3F3E7)
    /// 浅绿底上的深绿字
    static let successDeep = hex(0x1E7A39)

    static let warning = hex(0xD97706)
    static let warningLight = hex(0xFFF1DB)
    /// 浅黄底上的深棕字
    static let warningDeep = hex(0x9A4D00)

    static let danger = hex(0xD93A3A)
    static let dangerLight = hex(0xFBE3E1)

    static let cyan = hex(0x0F8B8B)
    static let cyanLight = hex(0xDDF3F1)

    static let review = hex(0x3D6FD6)
    static let reviewLight = hex(0xE5EDFC)

    /// 荧光笔：标出读错的地方
    static let highlight = hex(0xFFE066)

    static let pageBg = hex(0xF4EEE3)
    static let cardBg = hex(0xFFFDF8)
    static let fillSubtle = hex(0xF8F2E8)
    static let border = hex(0xEADFCF)
    static let borderStrong = hex(0xD6C9B6)

    static let textPrimary = hex(0x2B2520)
    static let textSecondary = hex(0x6E645B)
    static let textMuted = hex(0x7D7368)

    /// 卡片投影用的墨色（低透明度）
    static let shadow = Color(red: 43 / 255.0, green: 37 / 255.0, blue: 32 / 255.0).opacity(0.10)

    /// 诗文正文：系统楷体；找不到时系统会自动回退到默认字体
    static func paperFont(_ size: CGFloat) -> Font {
        .custom("Kaiti SC", size: size)
    }

    /// 今天任务卡用的主色渐变
    static let todayGradient = LinearGradient(
        colors: [hex(0xF07A3A), primary, hex(0xD0440E)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// 可点区域的最小边长（规格 7：不小于 44pt）
    static let minTapSize: CGFloat = 44
}

/// 卡片：默认不描边，靠留白和柔和阴影分层。
/// 只有显式传入 borderColor（如错句卡的黄边 / 红边、已读准的绿边）时才画 1.5pt 边框。
struct ArcoCard<Content: View>: View {
    var borderColor: Color? = nil
    var bgColor: Color = Arco.cardBg
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(bgColor)
                .shadow(color: Arco.shadow, radius: 6, x: 0, y: 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(borderColor ?? Arco.border.opacity(0.75), lineWidth: borderColor != nil ? 1.5 : 0.75)
        )
    }
}

/// 小标签：底色 + 文字色
struct ArcoTag: View {
    let text: String
    var bg: Color = Arco.fillSubtle
    var fg: Color = Arco.textSecondary

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(fg)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(bg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// 主按钮：整行宽、至少 52pt 高、圆角 16，一屏只放一个
struct RcPrimaryButtonStyle: ButtonStyle {
    var color: Color = Arco.primary
    var textColor: Color = .white
    var minHeight: CGFloat = 52
    var cornerRadius: CGFloat = 16
    var fontSize: CGFloat = 17

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: fontSize, weight: .bold))
            .foregroundColor(textColor)
            .lineLimit(1)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: minHeight)
            .background(color.opacity(configuration.isPressed ? 0.82 : 1))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// 次按钮：浅色底、同色字，至少 48pt 高
struct RcSecondaryButtonStyle: ButtonStyle {
    var color: Color = Arco.primary
    var bg: Color = Arco.primaryLight

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(color)
            .lineLimit(1)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(bg.opacity(configuration.isPressed ? 0.7 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Arco.primaryBorder, lineWidth: 0.75)
            )
    }
}

/// 筛选用的胶囊标签：放在横向滚动容器里，外层触控高度不小于 44pt，视觉胶囊精致轻盈
struct RcChip: View {
    let text: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(.system(size: 13, weight: selected ? .semibold : .regular))
                .foregroundColor(selected ? .white : Arco.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(selected ? Arco.primary : Arco.cardBg, in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(selected ? Arco.primary : Arco.border, lineWidth: 0.75)
                )
                .frame(minHeight: Arco.minTapSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 小文字按钮（如「归档」「删除」「再测」）：字号 13，但可点区域高度不小于 44pt
struct RcTextButton: View {
    let title: String
    var color: Color = Arco.primary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(color)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .frame(minHeight: Arco.minTapSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct LoadMoreFooter: View {
    let shownCount: Int
    let total: Int
    let hasMore: Bool
    let onLoadMore: () -> Void

    var body: some View {
        HStack {
            Spacer()
            if hasMore {
                Button(action: onLoadMore) {
                    Text("加载更多（已显示 \(shownCount) / \(total)）")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Arco.primary)
                        .padding(.horizontal, 16)
                        .frame(minHeight: Arco.minTapSize)
                        .background(Arco.cardBg, in: Capsule())
                        .overlay(Capsule().stroke(Arco.border, lineWidth: 0.75))
                }
                .buttonStyle(.plain)
            } else if total > 0 {
                Text("已显示全部 \(total) 条")
                    .font(.system(size: 13))
                    .foregroundColor(Arco.textMuted)
            }
            Spacer()
        }
        .padding(.vertical, 8)
    }
}

struct PageSwitcherBar: View {
    let page: Int
    let totalPages: Int
    var subtitle: String = ""
    let onChange: (Int) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: { if page > 1 { onChange(page - 1) } }) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(page > 1 ? Arco.primary : Arco.borderStrong)
                    .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                    .background(page > 1 ? Arco.primaryLight : Arco.fillSubtle, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(page <= 1)
            .accessibilityLabel("上一段")

            VStack(spacing: 2) {
                Text("第 \(page) / \(totalPages) 段")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Arco.textPrimary)
                    .lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundColor(Arco.textMuted)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)

            Button(action: { if page < totalPages { onChange(page + 1) } }) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(page < totalPages ? Arco.primary : Arco.borderStrong)
                    .frame(width: Arco.minTapSize, height: Arco.minTapSize)
                    .background(page < totalPages ? Arco.primaryLight : Arco.fillSubtle, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(page >= totalPages)
            .accessibilityLabel("下一段")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Arco.cardBg, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Arco.shadow, radius: 8, y: 2)
    }
}

// MARK: - 轻提示

/// 代替 Android 的 Toast：顶部浮出一条提示，两秒多后自动消失，不打断操作
struct RcToastModifier: ViewModifier {
    @Binding var message: String?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let msg = message {
                    Text(msg)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Arco.textPrimary)
                        .lineLimit(3)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Arco.cardBg, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .shadow(color: Arco.shadow, radius: 10, y: 3)
                        .padding(.horizontal, 24)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .task {
                            // 只收起自己这一条：期间若换成了新的提示，由新提示的 task 负责收起
                            try? await Task.sleep(nanoseconds: 2_400_000_000)
                            if message == msg { message = nil }
                        }
                        .onTapGesture { message = nil }
                }
            }
            .animation(.easeInOut(duration: 0.25), value: message)
    }
}

extension View {
    func rcToast(_ message: Binding<String?>) -> some View {
        modifier(RcToastModifier(message: message))
    }
}

// MARK: - 系统选择器

struct CameraPickerView: UIViewControllerRepresentable {
    var sourceType: UIImagePickerController.SourceType = .camera
    let onPicked: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let vc = UIImagePickerController()
        vc.sourceType = UIImagePickerController.isSourceTypeAvailable(sourceType) ? sourceType : .photoLibrary
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UINavigationControllerDelegate, UIImagePickerControllerDelegate {
        let parent: CameraPickerView
        init(_ parent: CameraPickerView) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage {
                parent.onPicked(img)
            }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            parent.dismiss()
        }
    }
}

struct DocumentPickerView: UIViewControllerRepresentable {
    let types: [UTType]
    let onPicked: (URL) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: types, asCopy: true)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: DocumentPickerView
        init(_ parent: DocumentPickerView) { self.parent = parent }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { parent.onPicked(url) }
            parent.dismiss()
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.dismiss()
        }
    }
}

/// 要框选的一张照片。框选页用 `fullScreenCover(item:)` 由它驱动：
/// 之前用 `isPresented` + 同一次更新里先放图，框选页读到的是旧的空值，整屏空白。
struct CropImageItem: Identifiable {
    let id = UUID()
    let image: UIImage
}

struct ImageCropperSheet: View {
    let image: UIImage
    let onCancel: () -> Void
    let onConfirm: (UIImage) -> Void

    @State private var cropRect = CropRectPct.preset("free")
    @State private var dragStartRect: CropRectPct? = nil
    @State private var activeHandle: String = ""

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 4) {
                Text("框选识别区域")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                Text("拖动四角缩放或拖动框体移动，也可以用下方的快捷范围")
                    .font(.system(size: 13))
                    .foregroundColor(Color(white: 0.78))
            }
            .padding(.top, 16)

            GeometryReader { geo in
                let upright = image.normalizedUpright(maxDim: 1200)
                let ratio = upright.size.width / max(1, upright.size.height)
                let stageW = min(geo.size.width, geo.size.height * ratio)
                let stageH = stageW / ratio

                ZStack {
                    Image(uiImage: upright)
                        .resizable()
                        .frame(width: stageW, height: stageH)
                        .overlay(
                            Canvas { ctx, size in
                                let l = cropRect.left * size.width
                                let t = cropRect.top * size.height
                                let r = cropRect.right * size.width
                                let b = cropRect.bottom * size.height
                                let mask = Color.black.opacity(0.55)

                                ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: t)), with: .color(mask))
                                ctx.fill(Path(CGRect(x: 0, y: b, width: size.width, height: size.height - b)), with: .color(mask))
                                ctx.fill(Path(CGRect(x: 0, y: t, width: l, height: b - t)), with: .color(mask))
                                ctx.fill(Path(CGRect(x: r, y: t, width: size.width - r, height: b - t)), with: .color(mask))

                                ctx.stroke(Path(CGRect(x: l, y: t, width: r - l, height: b - t)), with: .color(Arco.primary), lineWidth: 2.5)
                                let pts = [CGPoint(x: l, y: t), CGPoint(x: r, y: t), CGPoint(x: l, y: b), CGPoint(x: r, y: b)]
                                for pt in pts {
                                    ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 10, y: pt.y - 10, width: 20, height: 20)), with: .color(.white))
                                    ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 7, y: pt.y - 7, width: 14, height: 14)), with: .color(Arco.primary))
                                }
                            }
                        )
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { val in
                                    if dragStartRect == nil {
                                        dragStartRect = cropRect
                                        let p = val.startLocation
                                        let l = cropRect.left * stageW
                                        let t = cropRect.top * stageH
                                        let r = cropRect.right * stageW
                                        let b = cropRect.bottom * stageH
                                        let tol: CGFloat = 34
                                        if hypot(p.x - l, p.y - t) <= tol { activeHandle = "tl" }
                                        else if hypot(p.x - r, p.y - t) <= tol { activeHandle = "tr" }
                                        else if hypot(p.x - l, p.y - b) <= tol { activeHandle = "bl" }
                                        else if hypot(p.x - r, p.y - b) <= tol { activeHandle = "br" }
                                        else if p.x >= l && p.x <= r && p.y >= t && p.y <= b { activeHandle = "move" }
                                        else { activeHandle = "" }
                                    }
                                    guard let base = dragStartRect, !activeHandle.isEmpty else { return }
                                    let dx = val.translation.width / max(1, stageW)
                                    let dy = val.translation.height / max(1, stageH)
                                    switch activeHandle {
                                    case "move":
                                        let w = base.right - base.left
                                        let h = base.bottom - base.top
                                        let nl = min(max(base.left + dx, 0), 1 - w)
                                        let nt = min(max(base.top + dy, 0), 1 - h)
                                        cropRect = CropRectPct(left: nl, top: nt, right: nl + w, bottom: nt + h)
                                    case "tl":
                                        cropRect = CropRectPct.normalized(CropRectPct(left: base.left + dx, top: base.top + dy, right: base.right, bottom: base.bottom))
                                    case "tr":
                                        cropRect = CropRectPct.normalized(CropRectPct(left: base.left, top: base.top + dy, right: base.right + dx, bottom: base.bottom))
                                    case "bl":
                                        cropRect = CropRectPct.normalized(CropRectPct(left: base.left + dx, top: base.top, right: base.right, bottom: base.bottom + dy))
                                    case "br":
                                        cropRect = CropRectPct.normalized(CropRectPct(left: base.left, top: base.top, right: base.right + dx, bottom: base.bottom + dy))
                                    default: break
                                    }
                                }
                                .onEnded { _ in
                                    dragStartRect = nil
                                    activeHandle = ""
                                }
                        )
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach([("free", "默认"), ("topHalf", "上半页"), ("bottomHalf", "下半页"), ("centerBand", "中段"), ("full", "整页")], id: \.0) { item in
                        Button(action: { cropRect = CropRectPct.preset(item.0) }) {
                            Text(item.1)
                                .font(.system(size: 13))
                                .foregroundColor(.white)
                                .padding(.horizontal, 14)
                                .frame(minHeight: Arco.minTapSize)
                                .background(Color.white.opacity(0.15), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 14)

            HStack(spacing: 10) {
                Button(action: onCancel) {
                    Text("取消")
                        .font(.system(size: 15))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .frame(minHeight: Arco.minTapSize)
                        .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                Button(action: { onConfirm(image) }) {
                    Text("整图识别")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Arco.primaryBorder)
                        .padding(.horizontal, 16)
                        .frame(minHeight: Arco.minTapSize)
                        .background(Arco.primary.opacity(0.25), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                Button(action: { onConfirm(image.cropped(to: cropRect)) }) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark")
                        Text("裁剪并识别")
                    }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, minHeight: Arco.minTapSize)
                    .background(Arco.primary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 22)
        }
        .background(Arco.textPrimary.ignoresSafeArea())
    }
}
