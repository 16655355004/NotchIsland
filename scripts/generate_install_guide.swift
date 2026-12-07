#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

/// Generates a crisp, beginner-friendly vector PDF installation guide:
/// `首次打不开请点我（图文指南）.pdf`
/// Bundled inside both NotchIsland.zip and NotchIsland.dmg so users can open it
/// without any Gatekeeper warning.

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: swift generate_install_guide.swift <output_pdf_path> [version]\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let version = CommandLine.arguments.count >= 3 ? CommandLine.arguments[2] : "1.2.0"
let outputURL = URL(fileURLWithPath: outputPath)

let pageWidth: CGFloat = 595   // A4 width (pt)
let pageHeight: CGFloat = 842  // A4 height (pt)
var mediaBox = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)

guard let consumer = CGDataConsumer(url: outputURL as CFURL),
      let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
    fputs("Error: failed to create PDF context at \(outputPath)\n", stderr)
    exit(1)
}

func nsColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> NSColor {
    NSColor(calibratedRed: r, green: g, blue: b, alpha: a)
}

func fillRoundedRect(_ rect: CGRect, radius: CGFloat, fill: NSColor, stroke: NSColor? = nil, lineWidth: CGFloat = 1) {
    let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    fill.setFill()
    path.fill()
    if let stroke {
        stroke.setStroke()
        path.lineWidth = lineWidth
        path.stroke()
    }
}

func drawText(
    _ text: String,
    in rect: CGRect,
    font: NSFont,
    color: NSColor,
    alignment: NSTextAlignment = .left,
    lineSpacing: CGFloat = 4
) {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.lineSpacing = lineSpacing
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .paragraphStyle: style
    ]
    NSAttributedString(string: text, attributes: attrs).draw(in: rect)
}

ctx.beginPDFPage(nil)

// Flip to top-left origin so layout coordinates are natural
let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = nsCtx
ctx.translateBy(x: 0, y: pageHeight)
ctx.scaleBy(x: 1, y: -1)

// Background canvas
nsColor(0.97, 0.98, 0.995).setFill()
ctx.fill(CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight))

// Top Hero Header Card
let heroRect = CGRect(x: 32, y: 30, width: pageWidth - 64, height: 112)
fillRoundedRect(heroRect, radius: 18, fill: nsColor(0.06, 0.08, 0.13))

// Top accent bar inside hero
fillRoundedRect(CGRect(x: 52, y: 48, width: 108, height: 22), radius: 11, fill: nsColor(0.22, 0.56, 1.0, 0.22), stroke: nsColor(0.35, 0.72, 1.0, 0.55), lineWidth: 0.8)
drawText(
    "NotchIsland v\(version)",
    in: CGRect(x: 52, y: 52, width: 108, height: 18),
    font: .systemFont(ofSize: 10.5, weight: .semibold),
    color: nsColor(0.55, 0.84, 1.0),
    alignment: .center
)

drawText(
    "小白 30 秒安装指南（首次打不开请看这里）",
    in: CGRect(x: 52, y: 76, width: pageWidth - 104, height: 28),
    font: .systemFont(ofSize: 20, weight: .bold),
    color: .white
)

drawText(
    "本软件为免费开源软件（未购买苹果商业签名），首次打开会被 macOS 拦截。按以下 3 步纯鼠标点按即可，之后永久秒开！",
    in: CGRect(x: 52, y: 108, width: pageWidth - 104, height: 26),
    font: .systemFont(ofSize: 10.5, weight: .regular),
    color: nsColor(0.80, 0.84, 0.92),
    lineSpacing: 2.5
)

// Helper to draw each numbered step card
func drawStepCard(
    y: CGFloat,
    height: CGFloat,
    number: String,
    badgeColor: NSColor,
    title: String,
    body: String,
    calloutText: String? = nil,
    calloutFill: NSColor = nsColor(0.95, 0.97, 1.0),
    calloutBorder: NSColor = nsColor(0.76, 0.85, 0.98),
    calloutTextColor: NSColor = nsColor(0.14, 0.34, 0.68)
) {
    let cardRect = CGRect(x: 32, y: y, width: pageWidth - 64, height: height)
    fillRoundedRect(cardRect, radius: 14, fill: .white, stroke: nsColor(0.88, 0.90, 0.94), lineWidth: 1)

    // Number circle badge
    let badgeRect = CGRect(x: 48, y: y + 18, width: 28, height: 28)
    fillRoundedRect(badgeRect, radius: 14, fill: badgeColor)
    drawText(
        number,
        in: CGRect(x: 48, y: y + 23, width: 28, height: 20),
        font: .systemFont(ofSize: 14, weight: .bold),
        color: .white,
        alignment: .center
    )

    drawText(
        title,
        in: CGRect(x: 88, y: y + 20, width: pageWidth - 136, height: 24),
        font: .systemFont(ofSize: 15, weight: .bold),
        color: nsColor(0.10, 0.13, 0.20)
    )

    drawText(
        body,
        in: CGRect(x: 88, y: y + 48, width: pageWidth - 136, height: 64),
        font: .systemFont(ofSize: 11.5, weight: .regular),
        color: nsColor(0.28, 0.32, 0.40),
        lineSpacing: 4.5
    )

    if let calloutText {
        let boxRect = CGRect(x: 88, y: y + height - 42, width: pageWidth - 140, height: 28)
        fillRoundedRect(boxRect, radius: 8, fill: calloutFill, stroke: calloutBorder, lineWidth: 0.9)
        drawText(
            calloutText,
            in: CGRect(x: 98, y: y + height - 36, width: pageWidth - 160, height: 20),
            font: .systemFont(ofSize: 10.5, weight: .semibold),
            color: calloutTextColor
        )
    }
}

// Step 1
drawStepCard(
    y: 162,
    height: 120,
    number: "1",
    badgeColor: nsColor(0.18, 0.50, 0.98),
    title: "把 NotchIsland 拖进 Applications（应用程序）文件夹",
    body: "将安装包里的 NotchIsland.app 拖到右侧的 Applications（应用程序）快捷方式里。\n随后打开「访达 → 应用程序」或「启动台」，双击 NotchIsland 图标。",
    calloutText: "提示：请先拖进 Applications 再运行，不要直接在下载目录或磁盘镜像里运行。"
)

// Step 2
drawStepCard(
    y: 298,
    height: 138,
    number: "2",
    badgeColor: nsColor(0.95, 0.56, 0.12),
    title: "遇到安全弹窗时，点「完成」（千万别点蓝色按钮！）",
    body: "第一次打开时，macOS 会弹出「无法打开 NotchIsland / Apple 无法验证」提示框。\n请点击左边的灰色「完成」或「好」按钮关闭弹窗，切勿点击蓝色「移到废纸篓」。",
    calloutText: "✅ 点击左边「完成 / 好」      ❌ 千万不要点右边蓝色的「移到废纸篓」！",
    calloutFill: nsColor(1.0, 0.96, 0.92),
    calloutBorder: nsColor(0.98, 0.78, 0.52),
    calloutTextColor: nsColor(0.74, 0.34, 0.04)
)

// Step 3
drawStepCard(
    y: 452,
    height: 132,
    number: "3",
    badgeColor: nsColor(0.14, 0.72, 0.42),
    title: "在「系统设置」里点一次「仍要打开」",
    body: "点击屏幕左上角  苹果图标 →「系统设置」→ 左侧「隐私与安全性」，\n往下滚动到最底部，找到「已阻止使用 NotchIsland」，点击右侧「仍要打开」并验证开机密码或指纹即可！",
    calloutText: "✓ 仅首次安装需要操作一次，完成后永久正常打开，无需重复设置。",
    calloutFill: nsColor(0.92, 0.99, 0.95),
    calloutBorder: nsColor(0.62, 0.88, 0.74),
    calloutTextColor: nsColor(0.10, 0.48, 0.28)
)

// Quick Terminal One-liner Card
let cmdY: CGFloat = 602
let cmdRect = CGRect(x: 32, y: cmdY, width: pageWidth - 64, height: 102)
fillRoundedRect(cmdRect, radius: 14, fill: nsColor(0.08, 0.10, 0.15))

drawText(
    "懒人一键快捷法（可选 · 适合习惯用终端的用户）",
    in: CGRect(x: 50, y: cmdY + 14, width: pageWidth - 100, height: 20),
    font: .systemFont(ofSize: 12.5, weight: .bold),
    color: .white
)

drawText(
    "将软件拖入 Applications 后，按 ⌘ + 空格 搜索打开「终端」，粘贴下面这一行按回车即可一键放行并启动：",
    in: CGRect(x: 50, y: cmdY + 37, width: pageWidth - 100, height: 18),
    font: .systemFont(ofSize: 10, weight: .regular),
    color: nsColor(0.74, 0.79, 0.88)
)

fillRoundedRect(CGRect(x: 50, y: cmdY + 60, width: pageWidth - 100, height: 28), radius: 8, fill: nsColor(0.14, 0.17, 0.25), stroke: nsColor(0.28, 0.34, 0.48), lineWidth: 0.8)
drawText(
    "xattr -cr /Applications/NotchIsland.app && open /Applications/NotchIsland.app",
    in: CGRect(x: 60, y: cmdY + 67, width: pageWidth - 120, height: 18),
    font: .monospacedSystemFont(ofSize: 10.5, weight: .semibold),
    color: nsColor(0.42, 0.92, 0.68)
)

// Quick Usage Tips Footer Card
let tipY: CGFloat = 720
let tipRect = CGRect(x: 32, y: tipY, width: pageWidth - 64, height: 92)
fillRoundedRect(tipRect, radius: 14, fill: .white, stroke: nsColor(0.88, 0.90, 0.94), lineWidth: 1)

drawText(
    "上手小贴士",
    in: CGRect(x: 50, y: tipY + 12, width: pageWidth - 100, height: 18),
    font: .systemFont(ofSize: 12, weight: .bold),
    color: nsColor(0.10, 0.13, 0.20)
)

drawText(
    "• 呼出方式：鼠标移至顶部刘海处自动展开，或使用全局快捷键 ⌃⌥Space（展开/收起）、⇧⌥V（剪贴板）、⇧⌥N（便签）、⇧⌥A（AGY）。\n• Antigravity 联动：在 AGY 页面或菜单栏点「一键配置 Antigravity 实时 Hook」即可开启刘海流光进度环与任务提醒。\n• 系统要求：macOS 14.0+（Apple Silicon M 系列芯片） · GitHub: github.com/16655355004/NotchIsland",
    in: CGRect(x: 50, y: tipY + 34, width: pageWidth - 100, height: 52),
    font: .systemFont(ofSize: 9.8, weight: .regular),
    color: nsColor(0.32, 0.36, 0.44),
    lineSpacing: 3.5
)

NSGraphicsContext.restoreGraphicsState()
ctx.endPDFPage()
ctx.closePDF()

print("Generated PDF install guide at: \(outputPath)")
