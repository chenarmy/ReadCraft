import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum Arco {
    static let primary = Color(red: 22/255, green: 93/255, blue: 255/255)
    static let primaryLight = Color(red: 232/255, green: 243/255, blue: 255/255)
    static let primaryBorder = Color(red: 190/255, green: 218/255, blue: 255/255)

    static let success = Color(red: 0/255, green: 180/255, blue: 42/255)
    static let successLight = Color(red: 232/255, green: 255/255, blue: 234/255)

    static let warning = Color(red: 255/255, green: 125/255, blue: 0/255)
    static let warningLight = Color(red: 255/255, green: 247/255, blue: 232/255)

    static let danger = Color(red: 245/255, green: 63/255, blue: 63/255)
    static let dangerLight = Color(red: 255/255, green: 236/255, blue: 232/255)

    static let cyan = Color(red: 20/255, green: 201/255, blue: 201/255)
    static let cyanLight = Color(red: 232/255, green: 255/255, blue: 251/255)

    static let pageBg = Color(red: 242/255, green: 243/255, blue: 245/255)
    static let fillSubtle = Color(red: 247/255, green: 248/255, blue: 250/255)
    static let border = Color(red: 229/255, green: 230/255, blue: 235/255)
    static let borderStrong = Color(red: 201/255, green: 205/255, blue: 212/255)

    static let textPrimary = Color(red: 29/255, green: 33/255, blue: 41/255)
    static let textSecondary = Color(red: 78/255, green: 89/255, blue: 105/255)
    static let textMuted = Color(red: 134/255, green: 144/255, blue: 156/255)
}

struct ArcoCard<Content: View>: View {
    var borderColor: Color = Arco.border
    var bgColor: Color = .white
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(bgColor)
        .cornerRadius(12)
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(borderColor, lineWidth: 1)
        )
    }
}

struct ArcoTag: View {
    let text: String
    var bg: Color = Arco.pageBg
    var fg: Color = Arco.textSecondary

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(fg)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(bg)
            .cornerRadius(4)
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
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Arco.primary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color.white)
                        .cornerRadius(8)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Arco.border, lineWidth: 1))
                }
            } else if total > 0 {
                Text("已加载全部共 \(total) 条记录")
                    .font(.system(size: 12))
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
        HStack {
            Button(action: { if page > 1 { onChange(page - 1) } }) {
                Text("上一页")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(page > 1 ? Arco.primary : Arco.borderStrong)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(page > 1 ? Arco.primaryLight : Arco.pageBg)
                    .cornerRadius(6)
            }
            .disabled(page <= 1)

            Spacer()
            VStack(spacing: 2) {
                Text("第 \(page) / \(totalPages) 页")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Arco.textPrimary)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundColor(Arco.textMuted)
                }
            }
            Spacer()

            Button(action: { if page < totalPages { onChange(page + 1) } }) {
                Text("下一页")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(page < totalPages ? Arco.primary : Arco.borderStrong)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(page < totalPages ? Arco.primaryLight : Arco.pageBg)
                    .cornerRadius(6)
            }
            .disabled(page >= totalPages)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Color.white)
        .cornerRadius(10)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Arco.border, lineWidth: 1))
    }
}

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

struct ImageCropperSheet: View {
    let image: UIImage
    let onCancel: () -> Void
    let onConfirm: (UIImage) -> Void

    @State private var cropRect = CropRectPct.preset("free")
    @State private var dragStartRect: CropRectPct? = nil
    @State private var activeHandle: String = ""

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 3) {
                Text("框选识别区域")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                Text("拖动四角缩放或拖动框体移动，亦可使用快捷预设")
                    .font(.system(size: 11))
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

            HStack(spacing: 6) {
                ForEach([("free", "默认"), ("topHalf", "上半页"), ("bottomHalf", "下半页"), ("centerBand", "中段"), ("full", "整页")], id: \.0) { item in
                    Button(action: { cropRect = CropRectPct.preset(item.0) }) {
                        Text(item.1)
                            .font(.system(size: 11))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(Color.white.opacity(0.15))
                            .cornerRadius(6)
                    }
                }
            }
            .padding(.horizontal, 14)

            HStack(spacing: 8) {
                Button(action: onCancel) {
                    Text("取消")
                        .font(.system(size: 13))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(Color.white.opacity(0.15))
                        .cornerRadius(8)
                }
                Button(action: { onConfirm(image) }) {
                    Text("整图识别")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Arco.primaryBorder)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .background(Arco.primary.opacity(0.25))
                        .cornerRadius(8)
                }
                Button(action: { onConfirm(image.cropped(to: cropRect)) }) {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                        Text("裁剪并识别")
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Arco.primary)
                    .cornerRadius(8)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 22)
        }
        .background(Arco.textPrimary.ignoresSafeArea())
    }
}
