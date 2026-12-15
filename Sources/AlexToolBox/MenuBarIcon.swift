import AppKit
import SwiftUI

/// 菜单栏图标：自绘模板图形（工具箱），不再随耳机连接状态切换形态。
///
/// 旧实现用 `computermouse` / `headphones` 两个 SF Symbol 来回换：菜单栏图标是 App 的身份，
/// 形态跳动会让它在系统项里难以定位；耳机状态改由面板分段控件上的圆点表示。
/// 18×18 画布、模板渲染，由系统按 1x / 2x 栅格化，深浅色菜单栏都自动着色。
enum MenuBarIcon {
    static let image = Image(nsImage: makeImage()).renderingMode(.template)

    private static func makeImage() -> NSImage {
        let side: CGFloat = 18
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { _ in
            draw()
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func draw() {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.setFillColor(gray: 0, alpha: 1)
        context.setStrokeColor(gray: 0, alpha: 1)

        // 提手：上半圆拱，两脚落进箱体顶边，接口被箱体盖住。
        context.setLineWidth(1.8)
        context.setLineCap(.butt)
        context.addArc(center: CGPoint(x: 9, y: 12.4),
                       radius: 2.7,
                       startAngle: 0,
                       endAngle: .pi,
                       clockwise: false)
        context.strokePath()

        // 箱体与盖缝。盖缝用 even-odd 挖空成透明，模板图里即露出菜单栏底色。
        let body = CGPath(roundedRect: CGRect(x: 1.6, y: 2.4, width: 14.8, height: 10.0),
                          cornerWidth: 3.0,
                          cornerHeight: 3.0,
                          transform: nil)
        let seam = CGPath(rect: CGRect(x: 1.6, y: 8.3, width: 14.8, height: 1.2),
                          transform: nil)
        let shell = CGMutablePath()
        shell.addPath(body)
        shell.addPath(seam)
        context.addPath(shell)
        context.fillPath(using: .evenOdd)
    }
}
