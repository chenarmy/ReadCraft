import SwiftUI

/// 首次启动引导（只在全新安装时出现）：
/// 第 1 步 这是什么 → 第 2 步（家长）配好识别服务，可跳过 → 第 3 步 去背诵库选第一篇。
/// 任一出口都由调用方把 onboardingDone 置为 true；从家长中心回来时停在第 3 步。
struct OnboardingView: View {
    let aiClient: AiClient
    let appUpdater: AppUpdater
    let onOpenLibrary: () -> Void
    let onFinished: () -> Void

    @State private var step: Int
    @State private var showSettings: Bool = false

    init(
        initialStep: Int,
        aiClient: AiClient,
        appUpdater: AppUpdater,
        onOpenLibrary: @escaping () -> Void,
        onFinished: @escaping () -> Void
    ) {
        self.aiClient = aiClient
        self.appUpdater = appUpdater
        self.onOpenLibrary = onOpenLibrary
        self.onFinished = onFinished
        _step = State(initialValue: min(max(0, initialStep), 2))
    }

    /// 每一步的标题和说明（文案见规格 4.1）
    private var copy: (title: String, body: String) {
        switch step {
        case 0: return ("读伴", "孩子对着手机背，哪里读错当场标出来，家长看一眼结果就行。")
        case 1: return ("先配好识别服务", "录音查错和拍照认字要用 DeepSeek 的识别服务，需要一个 API Key。现在配，或者以后在右上角的「家长中心」里配。")
        default: return ("选一篇试试", "背诵库里有古诗文、名著、散文、作文和英语名篇。选一篇，孩子就可以开始背了。")
        }
    }

    var body: some View {
        // 内容不足一屏时撑满居中；小屏或系统大字号放不下时可以滚动，文字不会被挤掉
        GeometryReader { geo in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Spacer(minLength: 24)

                    // 进度点：三步，当前及之前的拉长
                    HStack(spacing: 6) {
                        ForEach(0..<3, id: \.self) { i in
                            Capsule()
                                .fill(i <= step ? Arco.primary : Arco.borderStrong)
                                .frame(width: i <= step ? 24 : 10, height: 10)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)

                    Spacer(minLength: 32)

                    // 插画单独占一块区域，上下各留 32 以上，不与文字重叠
                    BookMarkIllustration()
                        .frame(width: 180, height: 150)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)

                    Spacer(minLength: 32)

                    VStack(alignment: .leading, spacing: 12) {
                        Text(copy.title)
                            .font(Arco.paperFont(30).weight(.bold))
                            .foregroundColor(Arco.textPrimary)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(copy.body)
                            .font(.system(size: 17))
                            .lineSpacing(8)
                            .foregroundColor(Arco.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Spacer(minLength: 24)

                    VStack(spacing: 12) {
                        switch step {
                        case 0:
                            primaryButton("我是家长，先设置") { step = 1 }
                            secondaryButton("直接开始") { onFinished() }
                        case 1:
                            primaryButton("去配置") { showSettings = true }
                            secondaryButton("先跳过") { step = 2 }
                        default:
                            primaryButton("去背诵库选一篇") { onOpenLibrary() }
                            secondaryButton("完成") { onFinished() }
                        }
                    }

                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 28)
                .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
            .background(Arco.pageBg.ignoresSafeArea())
        }
        .sheet(isPresented: $showSettings, onDismiss: {
            // 家长中心关掉后回到第 3 步，不管有没有配成功
            step = 2
        }) {
            ParentCenterView(aiClient: aiClient, appUpdater: appUpdater)
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
        }
        .buttonStyle(RcPrimaryButtonStyle())
    }

    private func secondaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
        }
        .buttonStyle(RcSecondaryButtonStyle(color: Arco.textPrimary, bg: Arco.cardBg))
    }
}

/// 一本翻开的书和一道荧光笔：用几个色块画出来，不依赖图片资源。
/// 荧光笔压在左页第一行下面，和上下两行字各留一点空隙，不压到字上。
private struct BookMarkIllustration: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let lineH = max(1, h * 0.016)
            let radius = w * 0.07

            // 封面
            ctx.fill(
                Path(roundedRect: CGRect(x: w * 0.06, y: h * 0.10, width: w * 0.88, height: h * 0.80), cornerRadius: radius),
                with: .color(Arco.primary)
            )
            // 左右两页
            let pageRadius = w * 0.03
            ctx.fill(
                Path(roundedRect: CGRect(x: w * 0.13, y: h * 0.17, width: w * 0.36, height: h * 0.66), cornerRadius: pageRadius),
                with: .color(Arco.cardBg)
            )
            ctx.fill(
                Path(roundedRect: CGRect(x: w * 0.51, y: h * 0.17, width: w * 0.36, height: h * 0.66), cornerRadius: pageRadius),
                with: .color(Arco.cardBg)
            )
            // 页面上的字行：每行之间留出间隙
            for i in 0...3 {
                let y = h * (0.30 + CGFloat(i) * 0.115)
                var left = Path()
                left.move(to: CGPoint(x: w * 0.19, y: y))
                left.addLine(to: CGPoint(x: w * 0.43, y: y))
                ctx.stroke(left, with: .color(Arco.borderStrong), style: StrokeStyle(lineWidth: lineH, lineCap: .round))
                var right = Path()
                right.move(to: CGPoint(x: w * 0.57, y: y))
                right.addLine(to: CGPoint(x: w * 0.81, y: y))
                ctx.stroke(right, with: .color(Arco.borderStrong), style: StrokeStyle(lineWidth: lineH, lineCap: .round))
            }
            // 荧光笔
            var mark = Path()
            mark.move(to: CGPoint(x: w * 0.19, y: h * 0.355))
            mark.addLine(to: CGPoint(x: w * 0.43, y: h * 0.355))
            ctx.stroke(mark, with: .color(Arco.highlight), style: StrokeStyle(lineWidth: h * 0.045, lineCap: .round))
        }
    }
}
