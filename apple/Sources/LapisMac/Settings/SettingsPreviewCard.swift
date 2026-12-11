import AppKit
import LapisKit
import SwiftUI

extension SettingsModalView {
    // MARK: - Live Preview Card

    struct SettingsPreviewCard: View {
        let windowTheme: WindowThemeSpec
        let threadTheme: ThreadThemeSpec
        let readingFont: String
        let codeFont: String
        let readingSize: Int

        private var sansFont: Font {
            let clamped = CGFloat(min(16, max(11, readingSize)))
            switch readingFont {
            case "serif":
                return .system(size: clamped, design: .serif)
            case "avenir":
                return .custom("Avenir Next", size: clamped)
            case "helvetica":
                return .custom("Helvetica Neue", size: clamped)
            default:
                return .system(size: clamped)
            }
        }

        private var monoFont: Font {
            let clamped = CGFloat(max(10, Int((Double(min(16, max(11, readingSize))) * 0.86).rounded())))
            switch codeFont {
            case "menlo":
                return .custom("Menlo", size: clamped)
            case "terminal":
                let tf = LapisThemeStore.shared.terminalFontFamily.trimmingCharacters(in: .whitespacesAndNewlines)
                if tf.isEmpty || tf.caseInsensitiveCompare("SF Mono") == .orderedSame || tf.caseInsensitiveCompare("system") == .orderedSame {
                    return .system(size: clamped, design: .monospaced)
                }
                return .custom(tf, size: clamped)
            default:
                return .system(size: clamped, design: .monospaced)
            }
        }

        var body: some View {
            HStack(spacing: 0) {
                // Mini sidebar in window theme
                VStack(alignment: .leading, spacing: 6) {
                    Text("LAPIS")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(LapisTheme.color(hex: windowTheme.mutedText))
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(LapisTheme.color(hex: windowTheme.card))
                        .frame(height: 18)
                        .overlay(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .stroke(LapisTheme.color(hex: windowTheme.focusedBorder), lineWidth: 1)
                        )
                        .overlay(alignment: .leading) {
                            Text("kernel-gate")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(LapisTheme.color(hex: windowTheme.text))
                                .padding(.leading, 6)
                        }
                    Text("api-server")
                        .font(.system(size: 9.5))
                        .foregroundStyle(LapisTheme.color(hex: windowTheme.mutedText))
                        .padding(.leading, 6)
                    Spacer(minLength: 0)
                }
                .padding(9)
                .frame(width: 112)
                .background(LapisTheme.color(hex: windowTheme.surface))

                Rectangle()
                    .fill(LapisTheme.color(hex: windowTheme.border))
                    .frame(width: 1)

                // Mini thread in thread theme
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Spacer()
                        Text("Is the build green?")
                            .font(sansFont)
                            .foregroundStyle(LapisTheme.color(hex: threadTheme.text))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(LapisTheme.color(hex: threadTheme.raised))
                            )
                    }

                    Text("Yes. All 43 checks pass; run ")
                        .font(sansFont)
                        .foregroundStyle(LapisTheme.color(hex: threadTheme.text))
                        + Text("ctest")
                        .font(monoFont)
                        .foregroundStyle(LapisTheme.color(hex: threadTheme.accent))
                        + Text(" again after the next edit.")
                        .font(sansFont)
                        .foregroundStyle(LapisTheme.color(hex: threadTheme.text))

                    Text("ctest --test-dir build -j 4")
                        .font(monoFont)
                        .foregroundStyle(LapisTheme.color(hex: threadTheme.accent))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(LapisTheme.color(hex: threadTheme.code))
                        )
                }
                .padding(11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LapisTheme.color(hex: threadTheme.background))
            }
            .frame(height: 122)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(LapisTheme.color(hex: windowTheme.border), lineWidth: 1)
            )
        }
    }
}
