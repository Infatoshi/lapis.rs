import AppKit
import LapisKit
import SwiftUI

// MARK: - Live Working Header & Subagent Strip

struct LiveWorkingSection: View {
    let isWorking: Bool
    let workStartedAtMs: UInt64
    let activeStepCount: UInt32
    let liveThought: String
    let trailingSteps: [TranscriptItem]
    let runningTasks: [RunningTaskInfo]
    @Binding var isWorkExpanded: Bool
    @Binding var isTasksExpanded: Bool
    @Binding var expandedSteps: Set<String>
    @Binding var expandedTaskIds: Set<String>

    @Environment(\.controlActiveState) private var windowState

    private var stepTotal: Int {
        max(Int(activeStepCount), trailingSteps.count)
    }

    private var trimmedThought: String {
        liveThought.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canExpandWork: Bool {
        !trailingSteps.isEmpty || !trimmedThought.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if isWorking || !trailingSteps.isEmpty || !trimmedThought.isEmpty {
                TimelineView(.animation(minimumInterval: 1, paused: !isWorking || workStartedAtMs == 0 || windowState == .inactive)) { context in
                    let elapsedSec = elapsedSeconds(sinceMs: workStartedAtMs, now: context.date)
                    Button {
                        if canExpandWork {
                            withAnimation(.easeOut(duration: 0.16)) {
                                isWorkExpanded.toggle()
                            }
                        }
                    } label: {
                        HStack(spacing: 10) {
                            PulsingActivityDot(color: LapisTheme.activity, active: isWorking)

                            Text(workingHeadline(elapsedSec: elapsedSec, steps: stepTotal))
                                .font(LapisTheme.readingFont(size: LapisTheme.store.workTitleSize, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(LapisTheme.textPrimary.opacity(0.88))

                            if canExpandWork {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .rotationEffect(.degrees(isWorkExpanded ? 90 : 0))
                                    .foregroundStyle(LapisTheme.textSecondary)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                if !isWorkExpanded && !trimmedThought.isEmpty {
                    Text(trimmedThought)
                        .font(LapisTheme.readingFont(size: LapisTheme.store.workDetailSize, weight: .regular))
                        .foregroundStyle(LapisTheme.textSecondary)
                        .lineLimit(2)
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 18)
                }

                if isWorkExpanded {
                    VStack(alignment: .leading, spacing: 6) {
                        if !trimmedThought.isEmpty && !trailingSteps.contains(where: { $0.kind == .thinking }) {
                            HStack(alignment: .top, spacing: 8) {
                                StepKindMark(category: .thinking)
                                    .frame(width: 10, height: 10)
                                    .padding(.top, 5)
                                Text(trimmedThought)
                                    .font(LapisTheme.readingFont(size: 14.5, weight: .regular))
                                    .foregroundStyle(LapisTheme.textSecondary)
                                    .lineSpacing(3.5)
                                    .textSelection(.enabled)
                            }
                            .padding(.vertical, 2)
                        }

                        ForEach(trailingSteps) { step in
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
                }
            }

            if !runningTasks.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if runningTasks.count > 4 && !isTasksExpanded {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                isTasksExpanded = true
                            }
                        } label: {
                            HStack(spacing: 7) {
                                PulsingActivityDot(color: LapisTheme.activity, active: true)
                                Text("\(runningTasks.count) subagents running")
                                    .font(LapisTheme.readingFont(size: 14.5, weight: .regular))
                                    .foregroundStyle(LapisTheme.textSecondary)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(LapisTheme.textTertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    } else {
                        if runningTasks.count > 4 {
                            Button {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    isTasksExpanded = false
                                }
                            } label: {
                                HStack(spacing: 7) {
                                    PulsingActivityDot(color: LapisTheme.activity, active: true)
                                    Text("\(runningTasks.count) subagents running")
                                        .font(LapisTheme.readingFont(size: 14.5, weight: .regular))
                                        .foregroundStyle(LapisTheme.textSecondary)
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(LapisTheme.textTertiary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }

                        ForEach(runningTasks) { task in
                            RunningTaskStripRow(
                                task: task,
                                isExpanded: expandedTaskIds.contains(task.id),
                                onToggle: {
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        if expandedTaskIds.contains(task.id) {
                                            expandedTaskIds.remove(task.id)
                                        } else {
                                            expandedTaskIds.insert(task.id)
                                        }
                                    }
                                }
                            )
                            .padding(.leading, runningTasks.count > 4 ? 12 : 0)
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 2)
    }

    private func workingHeadline(elapsedSec: Int?, steps: Int) -> String {
        var parts: [String] = [isWorking ? "Working" : "Worked"]
        if let elapsedSec {
            parts.append(formatDurationSeconds(elapsedSec))
        }
        if steps > 0 {
            parts.append("\(steps) \(steps == 1 ? "step" : "steps")")
        }
        return parts.joined(separator: " · ")
    }
}

struct RunningTaskStripRow: View {
    let task: RunningTaskInfo
    let isExpanded: Bool
    let onToggle: () -> Void

    @Environment(\.controlActiveState) private var windowState

    private var kindLabel: String {
        switch task.kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "subagent": return "Subagent"
        case "monitor": return "Monitor"
        case "background": return "Background"
        case "": return "Task"
        default: return task.kind.capitalized
        }
    }

    private var hasDetail: Bool {
        !task.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !task.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            TimelineView(.animation(minimumInterval: 1, paused: task.startedAtMs == 0 || windowState == .inactive)) { context in
                let elapsedSec = elapsedSeconds(sinceMs: task.startedAtMs, now: context.date)
                Button {
                    if hasDetail {
                        onToggle()
                    }
                } label: {
                    HStack(spacing: 7) {
                        PulsingActivityDot(
                            color: LapisTheme.activity,
                            active: task.status.lowercased() == "running"
                        )

                        Text(taskSummaryText(elapsedSec: elapsedSec))
                            .font(LapisTheme.readingFont(size: 14.5, weight: .regular))
                            .monospacedDigit()
                            .foregroundStyle(LapisTheme.textSecondary)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if hasDetail {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                                .foregroundStyle(LapisTheme.textTertiary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if isExpanded && hasDetail {
                HStack(alignment: .top, spacing: 10) {
                    Rectangle()
                        .fill(LapisTheme.hairline)
                        .frame(width: 1)

                    VStack(alignment: .leading, spacing: 2) {
                        if !task.model.isEmpty {
                            Text(task.model)
                                .font(LapisTheme.codeFont(size: 13, weight: .regular))
                                .foregroundStyle(LapisTheme.textTertiary)
                        }
                        if !task.subtitle.isEmpty {
                            Text(task.subtitle)
                                .font(LapisTheme.readingFont(size: 14, weight: .regular))
                                .foregroundStyle(LapisTheme.textSecondary)
                                .lineLimit(4)
                        }
                    }
                }
                .padding(.leading, 12)
            }
        }
    }

    private func taskSummaryText(elapsedSec: Int?) -> String {
        var parts: [String] = [kindLabel]
        let cleanTitle = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty {
            parts.append(cleanTitle)
        }
        if task.stepCount > 0 {
            parts.append("\(task.stepCount) \(task.stepCount == 1 ? "step" : "steps")")
        }
        if let elapsedSec {
            parts.append(formatDurationSeconds(elapsedSec))
        }
        return parts.joined(separator: " · ")
    }
}

struct PulsingActivityDot: View {
    let color: Color
    let active: Bool

    @Environment(\.controlActiveState) private var windowState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let paused = !active || reduceMotion || windowState == .inactive
        TimelineView(.animation(minimumInterval: 1.0 / 12, paused: paused)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate * .pi
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .opacity(paused ? (active ? 1 : 0.7) : 0.84 + 0.16 * sin(phase))
        }
    }
}

// MARK: - Fault / Terminal Error Callout

struct FaultCalloutBar: View {
    let title: String?
    let message: String
    let onDismiss: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle()
                .fill(LapisTheme.fault)
                .frame(width: 2)

            VStack(alignment: .leading, spacing: 3) {
                if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(title)
                        .font(LapisTheme.codeFont(size: 14, weight: .semibold))
                        .foregroundStyle(LapisTheme.fault)
                }

                Text(message)
                    .font(LapisTheme.codeFont(size: 14, weight: .regular))
                    .foregroundStyle(LapisTheme.textPrimary)
                    .lineSpacing(3.5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(LapisTheme.textTertiary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help("Dismiss error")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(LapisTheme.fault.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}
