import AppKit
import LapisKit
import SwiftUI

extension SettingsModalView {
    // MARK: - Swatches & Controls

    var activeWindowThemeSpec: WindowThemeSpec {
        Self.windowThemes.first(where: { $0.id == draft.windowTheme }) ?? Self.windowThemes[0]
    }

    var activeThreadThemeSpec: ThreadThemeSpec {
        Self.threadThemes.first(where: { $0.id == draft.visualTheme }) ?? Self.threadThemes[0]
    }

    func windowThemeSwatch(_ theme: WindowThemeSpec) -> some View {
        let selected = draft.windowTheme == theme.id
        return Button {
            commit { cfg in
                cfg.windowTheme = theme.id
                if theme.isLight && cfg.appearance == "dark" {
                    cfg.appearance = "light"
                    cfg.visualTheme = cfg.lightVisualTheme
                } else if !theme.isLight && cfg.appearance == "light" {
                    cfg.appearance = "dark"
                    cfg.visualTheme = cfg.darkVisualTheme
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                VStack(spacing: 5) {
                    HStack(spacing: 3) {
                        Circle().fill(LapisTheme.color(hex: theme.fault)).frame(width: 5, height: 5)
                        Circle().fill(LapisTheme.color(hex: theme.attention)).frame(width: 5, height: 5)
                        Circle().fill(LapisTheme.color(hex: theme.activity)).frame(width: 5, height: 5)
                        Spacer()
                    }
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(LapisTheme.color(hex: theme.surface))
                            .frame(width: 24, height: 22)
                        VStack(alignment: .leading, spacing: 3) {
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(LapisTheme.color(hex: theme.text).opacity(0.85))
                                .frame(height: 4)
                            RoundedRectangle(cornerRadius: 1.5)
                                .fill(LapisTheme.color(hex: theme.mutedText).opacity(0.65))
                                .frame(width: 54, height: 3)
                            HStack(spacing: 3) {
                                ForEach(
                                    [theme.focusedBorder, theme.activity, theme.attention, theme.fault],
                                    id: \.self
                                ) { hex in
                                    RoundedRectangle(cornerRadius: 1.5)
                                        .fill(LapisTheme.color(hex: hex))
                                        .frame(width: 14, height: 5)
                                }
                            }
                        }
                    }
                }
                .padding(7)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LapisTheme.color(hex: theme.card))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(
                            selected ? LapisTheme.accent : LapisTheme.color(hex: theme.border),
                            lineWidth: selected ? 2 : 1
                        )
                )

                Text(theme.label)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    func threadThemeSwatch(_ theme: ThreadThemeSpec) -> some View {
        let selected = draft.visualTheme == theme.id
        return Button {
            commit { cfg in
                cfg.visualTheme = theme.id
                if theme.isDark {
                    cfg.darkVisualTheme = theme.id
                    if cfg.appearance == "light" {
                        cfg.appearance = "dark"
                        if cfg.windowTheme == "daylight" {
                            cfg.windowTheme = "lapis"
                        }
                    }
                } else {
                    cfg.lightVisualTheme = theme.id
                    if cfg.appearance == "dark" {
                        cfg.appearance = "light"
                        cfg.windowTheme = "daylight"
                    }
                }
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Spacer()
                        RoundedRectangle(cornerRadius: 3)
                            .fill(LapisTheme.color(hex: theme.raised))
                            .frame(width: 56, height: 8)
                    }
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(LapisTheme.color(hex: theme.text).opacity(0.85))
                        .frame(width: 96, height: 4)
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(LapisTheme.color(hex: theme.muted).opacity(0.75))
                        .frame(width: 72, height: 3)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(LapisTheme.color(hex: theme.code))
                        .frame(height: 10)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 1)
                                .fill(LapisTheme.color(hex: theme.accent))
                                .frame(width: 28, height: 3)
                                .padding(.leading, 5)
                        }
                }
                .padding(7)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LapisTheme.color(hex: theme.background))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(
                            selected ? LapisTheme.accent : LapisTheme.color(hex: theme.border),
                            lineWidth: selected ? 2 : 1
                        )
                )

                Text(theme.label)
                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }

    func sectionSearchHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            .foregroundStyle(LapisTheme.textTertiary)
            .padding(.top, 4)
    }

    func settingCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(LapisTheme.cardBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(LapisTheme.hairline, lineWidth: 1)
            )
    }

    func toggleRow(title: String, detail: String, isOn: Binding<Bool>) -> some View {
        settingCard {
            HStack(spacing: 12) {
                rowLabels(title, detail: detail)
                Spacer()
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }
        }
    }

    func rowLabels(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(LapisTheme.textPrimary)
            Text(detail)
                .font(.system(size: 11.5))
                .foregroundStyle(LapisTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    func segmentedRow(
        options: [(id: String, label: String)],
        selected: String,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.id) { opt in
                let active = opt.id == selected
                Button {
                    onSelect(opt.id)
                } label: {
                    Text(opt.label)
                        .font(.system(size: 11.5, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? LapisTheme.textPrimary : LapisTheme.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(active ? LapisTheme.cardElevated : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .stroke(active ? LapisTheme.hairlineBright : Color.clear, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(LapisTheme.stageBg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(LapisTheme.hairline, lineWidth: 1)
        )
    }

    func stepperControl(
        valueText: String,
        canDecrement: Bool,
        canIncrement: Bool,
        onDecrement: @escaping () -> Void,
        onIncrement: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 6) {
            actionButton("-", enabled: canDecrement, action: onDecrement)
            readoutBadge(valueText)
            actionButton("+", enabled: canIncrement, action: onIncrement)
        }
    }

    func actionButton(_ label: String, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(enabled ? LapisTheme.textPrimary : LapisTheme.textTertiary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(LapisTheme.stageBg)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(LapisTheme.hairline, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    func readoutBadge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
            .foregroundStyle(LapisTheme.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(LapisTheme.stageBg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(LapisTheme.hairline, lineWidth: 1)
            )
    }

}
