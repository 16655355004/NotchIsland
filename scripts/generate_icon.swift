#!/usr/bin/env swift
import AppKit
import SwiftUI

struct GeminiSparkleShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let cx = rect.midX
        let cy = rect.midY
        let pull: CGFloat = 0.085

        var path = Path()
        path.move(to: CGPoint(x: cx, y: rect.minY))
        path.addCurve(
            to: CGPoint(x: rect.maxX, y: cy),
            control1: CGPoint(x: cx + w * pull, y: cy - h * pull),
            control2: CGPoint(x: cx + w * pull, y: cy - h * pull)
        )
        path.addCurve(
            to: CGPoint(x: cx, y: rect.maxY),
            control1: CGPoint(x: cx + w * pull, y: cy + h * pull),
            control2: CGPoint(x: cx + w * pull, y: cy + h * pull)
        )
        path.addCurve(
            to: CGPoint(x: rect.minX, y: cy),
            control1: CGPoint(x: cx - w * pull, y: cy + h * pull),
            control2: CGPoint(x: cx - w * pull, y: cy + h * pull)
        )
        path.addCurve(
            to: CGPoint(x: cx, y: rect.minY),
            control1: CGPoint(x: cx - w * pull, y: cy - h * pull),
            control2: CGPoint(x: cx - w * pull, y: cy - h * pull)
        )
        path.closeSubpath()
        return path
    }
}

struct NotchIslandAppIconView: View {
    private let gRed = Color(red: 0.95, green: 0.27, blue: 0.22)
    private let gBlue = Color(red: 0.18, green: 0.51, blue: 1.00)
    private let gGreen = Color(red: 0.14, green: 0.74, blue: 0.34)
    private let gYellow = Color(red: 1.00, green: 0.77, blue: 0.04)

    var body: some View {
        let iconSize: CGFloat = 824
        let sparkleSize: CGFloat = 530

        ZStack {
            // macOS standard icon outer transparent margin (100px each side inside 1024x1024 canvas)
            Color.clear

            // Sleek obsidian macOS squircle tile
            ZStack {
                RoundedRectangle(cornerRadius: 186, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.08, green: 0.09, blue: 0.13),
                                Color(red: 0.02, green: 0.025, blue: 0.04),
                                Color.black
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )

                // Subtle Dynamic Island top bezel hint
                VStack {
                    Capsule()
                        .fill(Color.white.opacity(0.08))
                        .frame(width: 220, height: 22)
                        .padding(.top, 52)
                    Spacer()
                }

                // Soft 4-color luminous ambient glow behind sparkle
                GeminiSparkleShape()
                    .fill(
                        AngularGradient(
                            colors: [gBlue, gGreen, gYellow, gRed, gBlue],
                            center: .center
                        )
                    )
                    .frame(width: sparkleSize + 56, height: sparkleSize + 56)
                    .blur(radius: 54)
                    .opacity(0.42)
                    .offset(y: 16)

                // Crisp 4-color Gemini Sparkle matching our NotchIsland logo
                ZStack {
                    gBlue

                    RadialGradient(
                        colors: [gRed, gRed.opacity(0.68), .clear],
                        center: UnitPoint(x: 0.48, y: 0.05),
                        startRadius: 0,
                        endRadius: sparkleSize * 0.62
                    )

                    RadialGradient(
                        colors: [gYellow, gYellow.opacity(0.68), .clear],
                        center: UnitPoint(x: 0.05, y: 0.50),
                        startRadius: 0,
                        endRadius: sparkleSize * 0.58
                    )

                    RadialGradient(
                        colors: [gGreen, gGreen.opacity(0.62), .clear],
                        center: UnitPoint(x: 0.50, y: 0.96),
                        startRadius: 0,
                        endRadius: sparkleSize * 0.58
                    )

                    RadialGradient(
                        colors: [gBlue, gBlue.opacity(0.55), .clear],
                        center: UnitPoint(x: 0.92, y: 0.50),
                        startRadius: 0,
                        endRadius: sparkleSize * 0.55
                    )
                }
                .frame(width: sparkleSize, height: sparkleSize)
                .clipShape(GeminiSparkleShape())
                .shadow(color: Color.black.opacity(0.45), radius: 24, x: 0, y: 12)
                .offset(y: 16)

                // Subtle luminous glass rim highlight
                RoundedRectangle(cornerRadius: 186, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [Color.white.opacity(0.24), Color.white.opacity(0.05), Color.white.opacity(0.10)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 5
                    )
            }
            .frame(width: iconSize, height: iconSize)
            .shadow(color: Color.black.opacity(0.42), radius: 32, x: 0, y: 18)
        }
        .frame(width: 1024, height: 1024)
    }
}

@MainActor
func generateIcon() {
    let args = CommandLine.arguments
    let outputPath = args.count > 1 ? args[1] : "./Assets/AppIcon-1024.png"
    let outputURL = URL(fileURLWithPath: outputPath)
    try? FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

    let renderer = ImageRenderer(content: NotchIslandAppIconView())
    renderer.scale = 1.0
    renderer.proposedSize = ProposedViewSize(width: 1024, height: 1024)

    guard let cgImage = renderer.cgImage else {
        fputs("Error: failed to render CGImage\n", stderr)
        exit(1)
    }

    let rep = NSBitmapImageRep(cgImage: cgImage)
    rep.size = NSSize(width: 1024, height: 1024)
    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fputs("Error: failed to encode PNG\n", stderr)
        exit(1)
    }

    do {
        try pngData.write(to: outputURL)
        print("Rendered 1024x1024 icon to \(outputURL.path)")
    } catch {
        fputs("Error writing PNG: \(error)\n", stderr)
        exit(1)
    }
}

_ = NSApplication.shared
MainActor.assumeIsolated {
    generateIcon()
}
