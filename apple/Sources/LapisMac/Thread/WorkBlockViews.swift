import AppKit
import LapisKit
import SwiftUI

// MARK: - Finished Work Block Folding & Step Rows

struct WorkBlockFoldView: View {
    let group: WorkBlockGroup
    let isExpanded: Bool
    @Binding var expandedSteps: Set<String>
    let onToggle: () -> Void

    private var headerTitle: String {
        if group.totalDurationMs > 0 {
            return "Worked for \(formatDurationMs(group.totalDurationMs))"
        }
        return "Worked"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onToggle) {
                HStack(spacing: 8) {
                    Text(headerTitle)
                        .font(LapisTheme.readingFont(size: LapisTheme.store.workTitleSize, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(LapisTheme.textPrimary.opacity(0.9))
                        .layoutPriority(1)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 11.5, weight: .medium))
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(LapisTheme.textSecondary)

                    if !group.summary.isEmpty {
                        Text(group.summary)
                            .font(LapisTheme.readingFont(size: LapisTheme.store.workDetailSize, weight: .regular))
                            .foregroundStyle(LapisTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(group.steps) { step in
                        StepRowView(
                            item: step,
                            isExpanded: expandedSteps.contains(step.id),
                            onToggle: {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    if expandedSteps.contains(step.id) {
                                        expandedSteps.remove(step.id)
                                    } else {
                                        expandedSteps.insert(step.id)
                                    }
                                }
                            }
                        )
                    }
                }
                .padding(.leading, 4)
                .transition(.opacity)
            }
        }
    }
}

struct StepRowView: View {
    let item: TranscriptItem
    let isExpanded: Bool
    let onToggle: () -> Void

    private var category: StepCategory {
        classifyStep(item)
    }

    private var verb: String {
        switch category {
        case .thinking: return "Thought"
        case .command: return "Ran"
        case .edit: return "Edited"
        case .read: return "Read"
        case .search: return "Searched"
        case .web: return "Fetched"
        case .subagent: return "Subagent"
        case .tool:
            let name = item.toolName.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "Tool" : name
        }
    }

    private var targetText: String {
        let rawTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawTitle.isEmpty {
            return rawTitle
        }
        let firstLine = item.text
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return firstLine
    }

    private var hasDetail: Bool {
        !item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !item.diffPreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button {
                if hasDetail {
                    onToggle()
                }
            } label: {
                HStack(spacing: 8) {
                    StepKindMark(category: category)
                        .frame(width: 11, height: 11)

                    Text(verb)
                        .font(LapisTheme.readingFont(size: max(15, LapisTheme.store.effectiveReadingSize - 2.5), weight: .medium))
                        .foregroundStyle(LapisTheme.textSecondary)

                    if !targetText.isEmpty && targetText.lowercased() != verb.lowercased() {
                        Text(targetText)
                            .font(LapisTheme.codeFont(size: max(14, LapisTheme.store.effectiveReadingSize - 3.5), weight: .regular))
                            .foregroundStyle(LapisTheme.textPrimary.opacity(0.88))
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    if item.addedLines > 0 {
                        Text("+\(item.addedLines)")
                            .font(LapisTheme.codeFont(size: 13.5, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(LapisTheme.added)
                    }

                    if item.removedLines > 0 {
                        Text("−\(item.removedLines)")
                            .font(LapisTheme.codeFont(size: 13.5, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(LapisTheme.removed)
                    }

                    Spacer(minLength: 6)

                    if item.durationMs > 0 {
                        Text(formatDurationMs(item.durationMs))
                            .font(LapisTheme.codeFont(size: 13.5, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(LapisTheme.textSecondary)
                    }

                    if hasDetail {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .foregroundStyle(LapisTheme.textTertiary)
                    }
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded && hasDetail {
                StepDetailView(item: item)
                    .padding(.leading, 14)
                    .padding(.bottom, 4)
                    .transition(.opacity)
            }
        }
    }
}

struct StepKindMark: View {
    let category: StepCategory

    var body: some View {
        switch category {
        case .thinking:
            Circle()
                .stroke(LapisTheme.textTertiary, lineWidth: 1.2)
                .frame(width: 6, height: 6)
        case .edit:
            RoundedRectangle(cornerRadius: 1.5)
                .fill(LapisTheme.accent.opacity(0.85))
                .frame(width: 6, height: 6)
        case .subagent:
            Rectangle()
                .fill(LapisTheme.activity)
                .frame(width: 5, height: 5)
                .rotationEffect(.degrees(45))
        case .command, .read, .search, .web, .tool:
            Circle()
                .fill(LapisTheme.textTertiary)
                .frame(width: 5, height: 5)
        }
    }
}

struct StepDetailView: View {
    let item: TranscriptItem

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle()
                .fill(LapisTheme.hairline)
                .frame(width: 1)

            Group {
                if !item.diffPreview.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    UnifiedDiffPreview(diff: item.diffPreview)
                } else if item.kind == .thinking {
                    Text(item.text)
                        .font(LapisTheme.readingFont(size: 14.5, weight: .regular))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView(.horizontal, showsIndicators: true) {
                        Text(item.text)
                            .font(LapisTheme.codeFont(size: 13.5, weight: .regular))
                            .foregroundStyle(LapisTheme.textSecondary)
                            .lineSpacing(3.5)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .quietScrollbars()
                    }
                }
            }
        }
    }
}

struct UnifiedDiffPreview: View {
    let diff: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(diff.split(separator: "\n", omittingEmptySubsequences: false).enumerated()), id: \.offset) { _, rawLine in
                    let line = String(rawLine)
                    Text(line.isEmpty ? " " : line)
                        .font(LapisTheme.codeFont(size: 13.5, weight: .regular))
                        .foregroundStyle(lineColor(for: line))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(lineBackground(for: line))
                }
            }
            .textSelection(.enabled)
            .quietScrollbars()
        }
        .padding(.vertical, 4)
        .background(LapisTheme.codeBg)
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }

    private func lineColor(for line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") {
            return LapisTheme.added
        }
        if line.hasPrefix("-") && !line.hasPrefix("---") {
            return LapisTheme.removed
        }
        if line.hasPrefix("@@") {
            return LapisTheme.accent.opacity(0.85)
        }
        return LapisTheme.textSecondary
    }

    private func lineBackground(for line: String) -> Color {
        if line.hasPrefix("+") && !line.hasPrefix("+++") {
            return LapisTheme.added.opacity(0.08)
        }
        if line.hasPrefix("-") && !line.hasPrefix("---") {
            return LapisTheme.removed.opacity(0.08)
        }
        return .clear
    }
}
