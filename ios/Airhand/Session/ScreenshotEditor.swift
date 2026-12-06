import SwiftUI
import UIKit

/// 远程画面快速截图与手指批注编辑器（双击悬浮球或菜单触发）：
/// 0 延迟定格当前远程高清画面 → 手指直接画圈/框选/箭头/裁剪 → 一键写入 Mac 系统剪贴板或直接 `⌘V` 粘贴给 AI
struct ScreenshotEditor: View {
    let image: UIImage
    let onSend: (_ png: Data, _ autoPaste: Bool) -> Void
    let onCancel: () -> Void

    enum Tool: String, CaseIterable {
        case pen, rect, arrow, crop

        var icon: String {
            switch self {
            case .pen: return "pencil.tip"
            case .rect: return "rectangle"
            case .arrow: return "arrow.up.right"
            case .crop: return "crop"
            }
        }
    }

    struct Stroke: Identifiable {
        let id = UUID()
        var tool: Tool
        var color: UIColor
        var points: [CGPoint] // 归一化到整张原图 [0...1]
    }

    private static let palette: [UIColor] = [
        UIColor(red: 1.0, green: 0.27, blue: 0.23, alpha: 1), // 醒目红（默认）
        UIColor(red: 1.0, green: 0.84, blue: 0.04, alpha: 1), // 高亮黄
        UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1), // 极光青
    ]

    @State private var tool: Tool = .pen
    @State private var colorIdx = 0
    @State private var strokes: [Stroke] = []
    @State private var activeStroke: Stroke?
    /// 裁剪区域（归一化到整张原图 [0...1]，默认整屏）
    @State private var cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
    @State private var dragCropHandle: CropHandle?
    @State private var dragStartCrop: CGRect = .zero
    @State private var sending = false

    private enum CropHandle { case tl, tr, bl, br, move, newBox(CGPoint) }

    private var currentColor: UIColor { Self.palette[colorIdx % Self.palette.count] }
    private var isCropped: Bool {
        cropRect.minX > 0.005 || cropRect.minY > 0.005 || cropRect.maxX < 0.995 || cropRect.maxY < 0.995
    }

    var body: some View {
        ZStack {
            Color(hex: 0x06080F).ignoresSafeArea()
            VStack(spacing: 0) {
                canvasArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                bottomToolbar
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
    }

    private var canvasArea: some View {
        GeometryReader { geo in
            let pad: CGFloat = 14
            let avail = CGRect(
                x: pad,
                y: pad,
                width: max(geo.size.width - pad * 2, 40),
                height: max(geo.size.height - pad * 2, 40)
            )
            let imgRect = aspectFitRect(imageSize: image.size, in: avail)

            ZStack(alignment: .topLeading) {
                // 1. 定格的远程高清原图
                Image(uiImage: image)
                    .resizable()
                    .frame(width: imgRect.width, height: imgRect.height)
                    .position(x: imgRect.midX, y: imgRect.midY)

                // 2. 批注绘制层（红笔圈画 / 矩形框 / 箭头）
                Canvas { ctx, _ in
                    let all = strokes + (activeStroke.map { [$0] } ?? [])
                    for s in all {
                        drawStroke(s, in: imgRect, ctx: &ctx)
                    }
                }
                .allowsHitTesting(false)

                // 3. 裁剪遮罩与四角手柄
                cropOverlay(in: imgRect)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        handleDragChanged(v, in: imgRect)
                    }
                    .onEnded { v in
                        handleDragEnded(v, in: imgRect)
                    }
            )
        }
    }

    private func cropOverlay(in imgRect: CGRect) -> some View {
        let cr = CGRect(
            x: imgRect.minX + cropRect.minX * imgRect.width,
            y: imgRect.minY + cropRect.minY * imgRect.height,
            width: cropRect.width * imgRect.width,
            height: cropRect.height * imgRect.height
        )
        let showHandles = tool == .crop || isCropped
        return ZStack {
            if isCropped {
                // 裁剪区外柔和压暗
                Path { p in
                    p.addRect(imgRect)
                    p.addRect(cr)
                }
                .fill(Color.black.opacity(0.56), style: FillStyle(eoFill: true))
            }
            Rectangle()
                .stroke(showHandles ? Color.white.opacity(0.88) : Color.white.opacity(0.24), lineWidth: showHandles ? 1.4 : 0.75)
                .frame(width: cr.width, height: cr.height)
                .position(x: cr.midX, y: cr.midY)

            // 四角 L 形手柄：任何工具下按住四角都能直接顺手裁边
            cornerBrackets(for: cr, accent: tool == .crop ? Theme.c3 : .white)
        }
    }

    private func cornerBrackets(for r: CGRect, accent: Color) -> some View {
        let len: CGFloat = 18
        return Path { p in
            // 左上
            p.move(to: CGPoint(x: r.minX, y: r.minY + len))
            p.addLine(to: CGPoint(x: r.minX, y: r.minY))
            p.addLine(to: CGPoint(x: r.minX + len, y: r.minY))
            // 右上
            p.move(to: CGPoint(x: r.maxX - len, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.minY + len))
            // 左下
            p.move(to: CGPoint(x: r.minX, y: r.maxY - len))
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.minX + len, y: r.maxY))
            // 右下
            p.move(to: CGPoint(x: r.maxX - len, y: r.maxY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
            p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - len))
        }
        .stroke(accent, style: StrokeStyle(lineWidth: 3.2, lineCap: .round, lineJoin: .round))
        .shadow(color: .black.opacity(0.65), radius: 3)
    }

    private var bottomToolbar: some View {
        HStack(spacing: 8) {
            // 取消
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onCancel()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.11), in: Circle())
            }
            .buttonStyle(TactileButtonStyle(scale: 0.92))

            // 批注 / 裁剪工具组
            HStack(spacing: 4) {
                ForEach(Tool.allCases, id: \.self) { t in
                    let on = (tool == t)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        tool = t
                    } label: {
                        Image(systemName: t.icon)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(on ? .white : Color.white.opacity(0.68))
                            .frame(width: 32, height: 30)
                            .background {
                                if on {
                                    RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.gradient)
                                }
                            }
                    }
                    .buttonStyle(TactileButtonStyle(scale: 0.92))
                }

                Divider().frame(height: 18).overlay(Color.white.opacity(0.16)).padding(.horizontal, 2)

                // 颜色切换圆点
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    colorIdx = (colorIdx + 1) % Self.palette.count
                } label: {
                    Circle()
                        .fill(Color(uiColor: currentColor))
                        .frame(width: 17, height: 17)
                        .overlay(Circle().stroke(Color.white.opacity(0.85), lineWidth: 1.5))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(TactileButtonStyle(scale: 0.9))

                // 撤销
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    if !strokes.isEmpty {
                        strokes.removeLast()
                    } else if isCropped {
                        cropRect = CGRect(x: 0, y: 0, width: 1, height: 1)
                    }
                } label: {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle((!strokes.isEmpty || isCropped) ? .white : Color.white.opacity(0.32))
                        .frame(width: 30, height: 30)
                }
                .disabled(strokes.isEmpty && !isCropped)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color(hex: 0x151A28), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.7))

            Spacer(minLength: 4)

            // 单一智能按钮：写入 Mac 系统剪贴板；若 Mac 当前正好激活了输入框，自动顺手 ⌘V 粘贴进去
            Button {
                exportAndSend(autoPaste: true)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.on.clipboard.fill")
                        .font(.system(size: 11.5, weight: .bold))
                    Text(L.t("shot_done_btn"))
                        .font(.system(size: 13, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(height: 34)
                .background(Theme.gradient, in: Capsule())
                .shadow(color: Theme.c2.opacity(0.38), radius: 8, y: 2)
            }
            .buttonStyle(TactileButtonStyle(scale: 0.94))
            .disabled(sending)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(Color(hex: 0x0B0E17).opacity(0.95))
        .overlay(alignment: .top) { Divider().overlay(Color.white.opacity(0.12)) }
    }

    // ───────────────────────────── 手势 ─────────────────────────────

    private func handleDragChanged(_ v: DragGesture.Value, in imgRect: CGRect) {
        guard imgRect.width > 1, imgRect.height > 1 else { return }
        if dragCropHandle == nil && activeStroke == nil {
            if let handle = hitCropHandle(at: v.startLocation, in: imgRect) {
                dragCropHandle = handle
                dragStartCrop = cropRect
            } else if tool == .crop {
                let n = normalize(v.startLocation, in: imgRect)
                dragCropHandle = .newBox(n)
                dragStartCrop = cropRect
            } else {
                let n = normalize(v.startLocation, in: imgRect)
                activeStroke = Stroke(tool: tool, color: currentColor, points: [n, n])
            }
        }

        if let handle = dragCropHandle {
            updateCrop(handle: handle, current: v.location, start: v.startLocation, in: imgRect)
            return
        }

        if var s = activeStroke {
            let n = normalize(v.location, in: imgRect)
            if s.tool == .pen {
                if let last = s.points.last, hypot(last.x - n.x, last.y - n.y) > 0.0025 {
                    s.points.append(n)
                }
            } else {
                if s.points.count >= 2 { s.points[1] = n } else { s.points.append(n) }
            }
            activeStroke = s
        }
    }

    private func handleDragEnded(_ v: DragGesture.Value, in imgRect: CGRect) {
        dragCropHandle = nil
        if let s = activeStroke {
            activeStroke = nil
            if let first = s.points.first, let last = s.points.last,
               s.tool == .pen ? s.points.count >= 2 : hypot(last.x - first.x, last.y - first.y) > 0.008 {
                strokes.append(s)
            }
        }
    }

    private func hitCropHandle(at pt: CGPoint, in imgRect: CGRect) -> CropHandle? {
        let cr = CGRect(
            x: imgRect.minX + cropRect.minX * imgRect.width,
            y: imgRect.minY + cropRect.minY * imgRect.height,
            width: cropRect.width * imgRect.width,
            height: cropRect.height * imgRect.height
        )
        let r: CGFloat = 28
        if hypot(pt.x - cr.minX, pt.y - cr.minY) <= r { return .tl }
        if hypot(pt.x - cr.maxX, pt.y - cr.minY) <= r { return .tr }
        if hypot(pt.x - cr.minX, pt.y - cr.maxY) <= r { return .bl }
        if hypot(pt.x - cr.maxX, pt.y - cr.maxY) <= r { return .br }
        if tool == .crop && isCropped && cr.insetBy(dx: 16, dy: 16).contains(pt) { return .move }
        return nil
    }

    private func updateCrop(handle: CropHandle, current: CGPoint, start: CGPoint, in imgRect: CGRect) {
        let minSide: CGFloat = 0.08
        let cur = normalize(current, in: imgRect)
        switch handle {
        case .tl:
            let x = min(max(cur.x, 0), dragStartCrop.maxX - minSide)
            let y = min(max(cur.y, 0), dragStartCrop.maxY - minSide)
            cropRect = CGRect(x: x, y: y, width: dragStartCrop.maxX - x, height: dragStartCrop.maxY - y)
        case .tr:
            let maxX = max(min(cur.x, 1), dragStartCrop.minX + minSide)
            let y = min(max(cur.y, 0), dragStartCrop.maxY - minSide)
            cropRect = CGRect(x: dragStartCrop.minX, y: y, width: maxX - dragStartCrop.minX, height: dragStartCrop.maxY - y)
        case .bl:
            let x = min(max(cur.x, 0), dragStartCrop.maxX - minSide)
            let maxY = max(min(cur.y, 1), dragStartCrop.minY + minSide)
            cropRect = CGRect(x: x, y: dragStartCrop.minY, width: dragStartCrop.maxX - x, height: maxY - dragStartCrop.minY)
        case .br:
            let maxX = max(min(cur.x, 1), dragStartCrop.minX + minSide)
            let maxY = max(min(cur.y, 1), dragStartCrop.minY + minSide)
            cropRect = CGRect(x: dragStartCrop.minX, y: dragStartCrop.minY, width: maxX - dragStartCrop.minX, height: maxY - dragStartCrop.minY)
        case .move:
            let dx = (current.x - start.x) / imgRect.width
            let dy = (current.y - start.y) / imgRect.height
            let nx = min(max(dragStartCrop.minX + dx, 0), 1 - dragStartCrop.width)
            let ny = min(max(dragStartCrop.minY + dy, 0), 1 - dragStartCrop.height)
            cropRect = CGRect(x: nx, y: ny, width: dragStartCrop.width, height: dragStartCrop.height)
        case .newBox(let origin):
            let x1 = min(origin.x, cur.x), x2 = max(origin.x, cur.x)
            let y1 = min(origin.y, cur.y), y2 = max(origin.y, cur.y)
            if x2 - x1 >= minSide && y2 - y1 >= minSide {
                cropRect = CGRect(x: x1, y: y1, width: x2 - x1, height: y2 - y1)
            }
        }
    }

    private func normalize(_ pt: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(
            x: min(max((pt.x - rect.minX) / rect.width, 0), 1),
            y: min(max((pt.y - rect.minY) / rect.height, 0), 1)
        )
    }

    private func aspectFitRect(imageSize: CGSize, in bounds: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return bounds }
        let s = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let w = imageSize.width * s, h = imageSize.height * s
        return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h)
    }

    // ───────────────────────────── 实时渲染 ─────────────────────────────

    private func drawStroke(_ s: Stroke, in rect: CGRect, ctx: inout GraphicsContext) {
        let map: (CGPoint) -> CGPoint = { p in
            CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height)
        }
        let color = Color(uiColor: s.color)
        let lw = max(3.0, min(rect.width, rect.height) * 0.0085)
        let style = StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round)

        switch s.tool {
        case .pen:
            guard let first = s.points.first else { return }
            var p = Path()
            p.move(to: map(first))
            for pt in s.points.dropFirst() { p.addLine(to: map(pt)) }
            ctx.stroke(p, with: .color(color), style: style)
        case .rect:
            guard let a = s.points.first, let b = s.points.last else { return }
            let p1 = map(a), p2 = map(b)
            let r = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
            ctx.stroke(Path(roundedRect: r, cornerRadius: 5), with: .color(color), style: style)
        case .arrow:
            guard let a = s.points.first, let b = s.points.last else { return }
            let p1 = map(a), p2 = map(b)
            ctx.stroke(arrowPath(from: p1, to: p2, headLen: lw * 4.2), with: .color(color), style: style)
        case .crop:
            break
        }
    }

    private func arrowPath(from p1: CGPoint, to p2: CGPoint, headLen: CGFloat) -> Path {
        var p = Path()
        p.move(to: p1)
        p.addLine(to: p2)
        let angle = atan2(p2.y - p1.y, p2.x - p1.x)
        let spread: CGFloat = .pi / 6
        let left = CGPoint(x: p2.x - headLen * cos(angle - spread), y: p2.y - headLen * sin(angle - spread))
        let right = CGPoint(x: p2.x - headLen * cos(angle + spread), y: p2.y - headLen * sin(angle + spread))
        p.move(to: left)
        p.addLine(to: p2)
        p.addLine(to: right)
        return p
    }

    // ───────────────────────────── 导出 PNG ─────────────────────────────

    private func exportAndSend(autoPaste: Bool) {
        guard !sending else { return }
        sending = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        let img = image
        let rect = cropRect
        let drawn = strokes
        DispatchQueue.global(qos: .userInitiated).async {
            let png = Self.renderPNG(image: img, cropRect: rect, strokes: drawn)
            DispatchQueue.main.async {
                sending = false
                if let png {
                    onSend(png, autoPaste)
                } else {
                    onCancel()
                }
            }
        }
    }

    private static func renderPNG(image: UIImage, cropRect: CGRect, strokes: [Stroke]) -> Data? {
        guard let cg = image.cgImage else { return nil }
        let fullW = CGFloat(cg.width), fullH = CGFloat(cg.height)
        let pixelCrop = CGRect(
            x: (cropRect.minX * fullW).rounded(),
            y: (cropRect.minY * fullH).rounded(),
            width: max((cropRect.width * fullW).rounded(), 16),
            height: max((cropRect.height * fullH).rounded(), 16)
        ).intersection(CGRect(x: 0, y: 0, width: fullW, height: fullH))
        guard pixelCrop.width >= 16, pixelCrop.height >= 16,
              let cropped = cg.cropping(to: pixelCrop) else { return nil }

        // 控制最大分辨率在 1800px 内并确保 PNG <= 1.6 MiB（安全落在 Bulk 2 MiB 上限内）
        let maxDim: CGFloat = 1800
        var scale = min(1.0, maxDim / max(pixelCrop.width, pixelCrop.height))
        for _ in 0..<4 {
            let outSize = CGSize(
                width: max((pixelCrop.width * scale).rounded(), 16),
                height: max((pixelCrop.height * scale).rounded(), 16)
            )
            let fmt = UIGraphicsImageRendererFormat()
            fmt.scale = 1
            fmt.opaque = true
            let rendered = UIGraphicsImageRenderer(size: outSize, format: fmt).image { ctx in
                UIImage(cgImage: cropped).draw(in: CGRect(origin: .zero, size: outSize))
                let cgCtx = ctx.cgContext
                cgCtx.setLineCap(.round)
                cgCtx.setLineJoin(.round)
                let lw = max(3.5, min(fullW, fullH) * 0.0055 * scale)
                cgCtx.setLineWidth(lw)

                let mapPt: (CGPoint) -> CGPoint = { norm in
                    CGPoint(
                        x: (norm.x * fullW - pixelCrop.minX) * scale,
                        y: (norm.y * fullH - pixelCrop.minY) * scale
                    )
                }

                for s in strokes {
                    cgCtx.setStrokeColor(s.color.cgColor)
                    switch s.tool {
                    case .pen:
                        guard let first = s.points.first else { continue }
                        cgCtx.beginPath()
                        cgCtx.move(to: mapPt(first))
                        for pt in s.points.dropFirst() { cgCtx.addLine(to: mapPt(pt)) }
                        cgCtx.strokePath()
                    case .rect:
                        guard let a = s.points.first, let b = s.points.last else { continue }
                        let p1 = mapPt(a), p2 = mapPt(b)
                        let r = CGRect(x: min(p1.x, p2.x), y: min(p1.y, p2.y), width: abs(p2.x - p1.x), height: abs(p2.y - p1.y))
                        let path = UIBezierPath(roundedRect: r, cornerRadius: max(4, lw * 1.4))
                        cgCtx.addPath(path.cgPath)
                        cgCtx.strokePath()
                    case .arrow:
                        guard let a = s.points.first, let b = s.points.last else { continue }
                        let p1 = mapPt(a), p2 = mapPt(b)
                        let headLen = lw * 4.2
                        let angle = atan2(p2.y - p1.y, p2.x - p1.x)
                        let spread: CGFloat = .pi / 6
                        let left = CGPoint(x: p2.x - headLen * cos(angle - spread), y: p2.y - headLen * sin(angle - spread))
                        let right = CGPoint(x: p2.x - headLen * cos(angle + spread), y: p2.y - headLen * sin(angle + spread))
                        cgCtx.beginPath()
                        cgCtx.move(to: p1); cgCtx.addLine(to: p2)
                        cgCtx.move(to: left); cgCtx.addLine(to: p2); cgCtx.addLine(to: right)
                        cgCtx.strokePath()
                    case .crop:
                        break
                    }
                }
            }
            if let data = rendered.pngData(), data.count <= 1_600_000 {
                return data
            }
            scale *= 0.72
        }
        return nil
    }
}
