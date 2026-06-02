import SwiftUI
import AppKit
import Combine
import GhosttyClaudeBarCore

/// The native report window — a dark "mission control" surface listing every
/// live Claude Code session, grouped by state, over an ambient glow that tracks
/// the most urgent state. Bundled type (Martian Mono / IBM Plex Mono), animated.
struct ReportView: View {
    @ObservedObject var monitor: SessionMonitor
    var onFocus: (String) -> Void
    var onClose: (String) -> Void
    var onForceClose: (String) -> Void
    var onNewSession: () -> Void
    var onFixName: (TabRow) -> Void
    var onReply: (String, String) -> Void

    private var dominant: Color {
        StateStyle.dominantColor(for: monitor.rows.map(\.state))
    }
    private var animationKey: [String] {
        monitor.rows.map { "\($0.id):\($0.state.rawValue)" }
    }

    var body: some View {
        ZStack(alignment: .top) {
            AmbientBackground(accent: dominant)
            VStack(spacing: 0) {
                HeaderView(monitor: monitor, onNewSession: onNewSession)
                Rectangle().fill(Theme.hairline).frame(height: 1)
                content
            }
        }
        .frame(minWidth: 600, minHeight: 460)
        .preferredColorScheme(.dark)
        .tint(dominant)
    }

    @ViewBuilder private var content: some View {
        if monitor.rows.isEmpty {
            EmptyStateView(state: monitor.dependencyState).frame(maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    ForEach(monitor.grouped(), id: \.state) { group in
                        VStack(alignment: .leading, spacing: 7) {
                            SectionHeaderView(state: group.state, count: group.rows.count)
                            ForEach(group.rows) { row in
                                SessionRowView(row: row, onFocus: onFocus, onClose: onClose,
                                               onForceClose: onForceClose, onFixName: onFixName, onReply: onReply)
                                    .transition(.asymmetric(
                                        insertion: .opacity.combined(with: .move(edge: .top)),
                                        removal: .opacity))
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 16)
                .padding(.bottom, 20)
                .animation(.smooth(duration: 0.4), value: animationKey)
            }
            .scrollContentBackground(.hidden)
        }
    }
}

// MARK: - Header

private struct HeaderView: View {
    @ObservedObject var monitor: SessionMonitor
    @State private var now = Date()

    private var accent: Color { StateStyle.dominantColor(for: monitor.rows.map(\.state)) }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 9) {
                    Image(systemName: "macwindow.on.rectangle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(accent)
                        .shadow(color: accent.opacity(0.6), radius: 5)
                    Text("CLAUDE CODE SESSIONS")
                        .font(Theme.display(13, .semibold))
                        .tracking(0.5)
                        .foregroundStyle(Theme.textPrimary)
                }
                StatusStrip(monitor: monitor)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 8) {
                    HeaderButton(systemName: "plus", help: "New Claude session…", action: onNewSession)
                    RefreshButton { monitor.refreshAsync() }
                }
                Text(updatedText)
                    .font(Theme.mono(11))
                    .foregroundStyle(Theme.textTertiary)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 30)
        .padding(.bottom, 16)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now = $0 }
    }

    var onNewSession: () -> Void = {}

    private var updatedText: String {
        guard monitor.lastUpdated != .distantPast else { return "—" }
        let secs = max(0, Int(now.timeIntervalSince(monitor.lastUpdated)))
        if secs < 2 { return "updated just now" }
        if secs < 60 { return "updated \(secs)s ago" }
        return "updated \(secs / 60)m ago"
    }
}

/// One compact line: per-state session counts.
private struct StatusStrip: View {
    @ObservedObject var monitor: SessionMonitor

    /// When there are no rows, say *why* — a missing dependency reads differently
    /// from a genuinely idle "no live sessions".
    private var emptyLabel: String {
        switch monitor.dependencyState {
        case .noGhostty:    return "Ghostty not installed"
        case .noClaudeCode: return "Claude Code not installed"
        case .neither:      return "not set up"
        case .ready:        return "no live sessions"
        }
    }

    var body: some View {
        HStack(spacing: 9) {
            if monitor.rows.isEmpty {
                Text(emptyLabel).font(Theme.mono(12)).foregroundStyle(Theme.textTertiary)
            } else {
                ForEach(monitor.grouped(), id: \.state) { group in
                    let style = StateStyle.of(group.state)
                    HStack(spacing: 5) {
                        StatusDot(style: style, size: 7)
                        Text("\(group.rows.count)")
                            .font(Theme.mono(12, .medium))
                            .foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
    }
}

private struct HeaderButton: View {
    let systemName: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(hovering ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Theme.card))
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

private struct RefreshButton: View {
    let action: () -> Void
    @State private var hovering = false
    @State private var spin = false

    var body: some View {
        Button {
            spin.toggle(); action()
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(hovering ? Theme.textPrimary : Theme.textSecondary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Theme.card))
                .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 1))
                .rotationEffect(.degrees(spin ? 360 : 0))
                .animation(.easeInOut(duration: 0.6), value: spin)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Refresh now")
    }
}

// MARK: - Section header

private struct SectionHeaderView: View {
    let state: SessionState
    let count: Int

    var body: some View {
        let style = StateStyle.of(state)
        HStack(spacing: 8) {
            Image(systemName: style.symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(style.color)
            Text(style.label.uppercased())
                .font(Theme.display(11, .semibold))
                .tracking(1.0)
                .foregroundStyle(Theme.textSecondary)
            Text("\(count)")
                .font(Theme.mono(10.5, .medium))
                .foregroundStyle(Theme.textTertiary)
            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.leading, 4)
        }
        .padding(.bottom, 1)
    }
}

// MARK: - Row

private struct SessionRowView: View {
    let row: TabRow
    var onFocus: (String) -> Void
    var onClose: (String) -> Void
    var onForceClose: (String) -> Void
    var onFixName: (TabRow) -> Void
    var onReply: (String, String) -> Void

    @State private var hovering = false
    @State private var replyText = ""
    @State private var showReply = false
    @FocusState private var replyFocused: Bool

    private var style: StateStyle { StateStyle.of(row.state) }
    private var prominent: Bool { row.state == .working }
    /// Confident, actionable window match — required for the destructive / reply
    /// actions (a guessed match could hit the wrong session).
    private var confident: Bool { row.terminalID != nil && !row.isGuessed }
    private var canReply: Bool { row.state == .needsReply && confident }

    var body: some View {
        // Tapping the info area focuses the window. The reply action lives in a
        // popover (off this gesture), so opening it doesn't yank focus to Ghostty.
        HStack(alignment: .top, spacing: 13) {
            AccentEdge(color: style.color, live: style.isLive)
            // Nudged down so the dot sits level with the title's first line
            // (top-aligned + manual offset keeps the row height = details height,
            // which a center-aligned HStack broke against the flexible AccentEdge).
            StatusDot(style: style, size: 9).padding(.top, prominent ? 8 : 7)
            details
            actions
        }
        .contentShape(Rectangle())
        .onTapGesture { if let id = row.terminalID { onFocus(id) } }
        .help(focusHelp)
        .padding(.leading, 0)
        .padding(.trailing, 14)
        .padding(.vertical, prominent ? 12 : 10)
        .background(rowBackground)
        .overlay(rowBorder)
        .clipShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
        .shadow(color: .black.opacity(hovering ? 0.35 : 0), radius: hovering ? 10 : 0, y: hovering ? 4 : 0)
        .onHover { hovering = $0 }
    }

    private var focusHelp: String {
        guard row.terminalID != nil else { return "No matching window to focus" }
        return row.isGuessed
            ? "Focus (window match uncertain — close/reply disabled)"
            : "Click to focus this Ghostty window"
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 5) {
            titleRow
            metaRow
            if let reason = row.reason {
                Text(reason)
                    .font(Theme.mono(12, .medium))
                    .foregroundStyle(style.color)
                    .lineLimit(1)
            }
            // The actual question / next step. Given more room on needs-reply rows
            // (this is the thing you have to act on) and a louder color there.
            if let last = row.lastMessage, !last.isEmpty {
                Text(last)
                    .font(Theme.text(row.state == .needsReply ? 12.5 : 11.5))
                    .foregroundStyle(row.state == .needsReply ? Theme.textSecondary : Theme.textTertiary)
                    .lineLimit(row.state == .needsReply ? 3 : (prominent ? 2 : 1))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 1)
            }
        }
        .padding(.vertical, 2)
    }

    /// Reply popover: type → it's typed into that Ghostty window + Enter, so you can
    /// answer a waiting session without switching to it. Lives in a popover off a
    /// small button so it doesn't claim a permanent row of vertical space.
    private var replyPopover: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Reply to \(row.title)")
                .font(Theme.mono(11, .semibold))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            HStack(spacing: 8) {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(style.color.opacity(0.8))
                TextField("Type your reply…", text: $replyText)
                    .textFieldStyle(.plain)
                    .font(Theme.mono(12))
                    .foregroundStyle(Theme.textPrimary)
                    .focused($replyFocused)
                    .onSubmit(send)
                    .frame(width: 260)
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 17))
                        .foregroundStyle(replyDisabled ? Theme.textTertiary.opacity(0.5) : style.color)
                }
                .buttonStyle(.plain)
                .disabled(replyDisabled)
                .help("Send reply to this session")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.cardRaised))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(replyFocused ? style.color.opacity(0.5) : Theme.hairline, lineWidth: 1))
        }
        .padding(14)
        .frame(width: 340)
        .background(Theme.card)
        .onAppear { DispatchQueue.main.async { replyFocused = true } }
    }

    private var replyDisabled: Bool {
        replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let id = row.terminalID else { return }
        onReply(id, text)
        replyText = ""
        replyFocused = false
        showReply = false
    }

    private var titleRow: some View {
        // Center alignment so the folder badge (and age pill) sit on the title's
        // vertical midline — baseline alignment drops the small pill below the
        // big title's baseline.
        HStack(alignment: .center, spacing: 8) {
            Text(row.title)
                .font(Theme.mono(prominent ? 14.5 : 13.5, .semibold))
                .foregroundStyle(prominent ? Theme.textPrimary : Theme.textPrimary.opacity(0.92))
                .lineLimit(1)
                .layoutPriority(1)
            // Folder badge, right after the window name — color-coded per folder
            // so you can scan the list and spot the one you're after at a glance.
            if let folder = folderName {
                FolderBadge(folder: folder)
            }
            Spacer(minLength: 8)
            if let age = row.ageText {
                Text(age)
                    .font(Theme.mono(11, .medium))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.horizontal, 7).padding(.vertical, 2.5)
                    .background(Capsule().fill(Theme.cardRaised))
                    // Pinned: at min width the title (and, if needed, the folder
                    // badge) truncate first — the age pill never compresses or
                    // clips against the trailing edge.
                    .fixedSize()
                    .layoutPriority(1)
            }
        }
    }

    /// Leaf folder name for the badge (last path component of the cwd).
    private var folderName: String? {
        guard let cwd = row.cwd, !cwd.isEmpty else { return nil }
        let leaf = (cwd as NSString).lastPathComponent
        return leaf.isEmpty ? nil : leaf
    }

    /// Parent path for the dim meta line — the badge carries the leaf, so the
    /// meta line shows only the parent (e.g. `~/GitHub`). Together they
    /// reconstruct the full path without showing the folder name twice.
    private var parentPath: String? {
        guard let cwd = row.cwd, !cwd.isEmpty else { return nil }
        let parent = (cwd as NSString).deletingLastPathComponent
        return (parent.isEmpty || parent == folderName) ? nil : parent
    }

    @ViewBuilder private var metaRow: some View {
        HStack(spacing: 8) {
            if let parent = parentPath {
                HStack(spacing: 4) {
                    Image(systemName: "folder").font(.system(size: 10))
                    Text(parent).font(Theme.mono(11.5))
                }
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
            }
            if let win = row.windowLabel, win != "—" {
                Text(win).font(Theme.mono(10.5, .medium)).foregroundStyle(Theme.textTertiary)
            }
        }
    }

    @ViewBuilder private var actions: some View {
        HStack(spacing: 11) {
            // Reply — the primary action on a needs-reply row. Always visible (so
            // it's discoverable) and opens a popover, keeping the row compact.
            if canReply {
                Button { showReply = true } label: {
                    Image(systemName: "arrowshape.turn.up.left.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(style.color)
                }
                .buttonStyle(.plain)
                .help("Reply to this session")
                .popover(isPresented: $showReply, arrowEdge: .bottom) { replyPopover }
            }
            // Only for a CONFIDENT, matched window — a guessed match (Matcher
            // elimination round) could target the wrong session. Focus (the row
            // tap) stays available regardless; these don't.
            if hovering, let id = row.terminalID, !row.isGuessed {
                // Fix-name + graceful /close make sense once a turn has settled.
                if row.state != .working {
                    Button { onFixName(row) } label: {
                        Image(systemName: "sparkles")
                            .font(.system(size: 13))
                            .foregroundStyle(Color(hex: 0x9B8CFF))
                    }
                    .buttonStyle(.plain)
                    .help("Fix name — let Claude pick a title that fits and /rename to it")

                    Button { onClose(id) } label: {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(Color(hex: 0x5FD08A))
                    }
                    .buttonStyle(.plain)
                    .help("Wrap up & close — run /close in this session")
                }
                // Force-close: kill this Ghostty surface now, no wrap-up. Available
                // in any state (incl. a runaway working session).
                Button { onForceClose(id) } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Color(hex: 0xE5484D))
                }
                .buttonStyle(.plain)
                .help("Close this Ghostty window now (no wrap-up)")
            }
        }
        .padding(.top, 2)
    }

    private var rowBackground: some View {
        RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
            .fill(hovering ? style.color.opacity(0.10) : (prominent ? Theme.cardRaised : Theme.card))
    }

    private var rowBorder: some View {
        RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
            .strokeBorder(hovering ? style.color.opacity(0.4) : Theme.hairline, lineWidth: 1)
    }
}

/// A compact, color-coded folder pill placed after the window name. The color is
/// a stable function of the folder name (`Theme.folderColor`), so the same folder
/// always wears the same hue — making it easy to scan the list by color and find
/// the session you want.
private struct FolderBadge: View {
    let folder: String

    var body: some View {
        let c = Theme.folderColor(for: folder)
        HStack(spacing: 4) {
            Image(systemName: "folder.fill")
                .font(.system(size: 8.5))
            Text(folder)
                .font(Theme.mono(10.5, .semibold))
                .lineLimit(1)
        }
        .foregroundStyle(c)
        .padding(.horizontal, 7)
        .padding(.vertical, 2.5)
        .background(Capsule().fill(c.opacity(0.16)))
        .overlay(Capsule().strokeBorder(c.opacity(0.4), lineWidth: 1))
        // Not fixedSize: under a narrow window the badge ellipsizes (inner Text is
        // lineLimit 1) rather than forcing its full width and clipping the trailing
        // age pill. Given room it still renders at full ideal width.
        .help("Folder: \(folder)")
    }
}

/// The left accent bar — with a vertical shimmer when the state is "live" (working).
private struct AccentEdge: View {
    let color: Color
    let live: Bool
    @State private var phase = false

    var body: some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(color)
            .frame(width: 3)
            .overlay(shimmer)
            .shadow(color: color.opacity(0.6), radius: 2)
            .padding(.vertical, 5)
    }

    @ViewBuilder private var shimmer: some View {
        if live {
            GeometryReader { geo in
                LinearGradient(colors: [.clear, .white.opacity(0.85), .clear],
                               startPoint: .top, endPoint: .bottom)
                    .frame(height: geo.size.height * 0.45)
                    .offset(y: phase ? geo.size.height : -geo.size.height * 0.5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 2))
            .onAppear {
                withAnimation(.easeInOut(duration: 1.8).repeatForever(autoreverses: false)) {
                    phase = true
                }
            }
        }
    }
}

// MARK: - Empty state

/// Shown when there are no rows. Branches on which dependency (if any) is missing
/// so a fresh machine gets an actionable message + install link, instead of the
/// same blank "no sessions" copy that a genuinely idle machine sees.
private struct EmptyStateView: View {
    let state: DependencyState

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 42, weight: .ultraLight))
                .foregroundStyle(Theme.textTertiary)
            Text(title)
                .font(Theme.display(13, .semibold))
                .foregroundStyle(Theme.textSecondary)
            Text(subtitle)
                .font(Theme.text(11))
                .foregroundStyle(Theme.textTertiary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if !links.isEmpty {
                HStack(spacing: 10) {
                    ForEach(links, id: \.label) { link in
                        InstallLinkButton(label: link.label, url: link.url)
                    }
                }
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(40)
    }

    private var icon: String {
        switch state {
        case .ready:        return "macwindow.on.rectangle"
        case .noGhostty:    return "terminal"
        case .noClaudeCode: return "sparkles"
        case .neither:      return "arrow.down.circle"
        }
    }

    private var title: String {
        switch state {
        case .ready:        return "No live Claude sessions"
        case .noGhostty:    return "Ghostty isn't installed"
        case .noClaudeCode: return "Claude Code isn't installed"
        case .neither:      return "Set up Claude Code and Ghostty"
        }
    }

    private var subtitle: String {
        switch state {
        case .ready:
            return "Start Claude Code in a Ghostty window\nand it'll show up here."
        case .noGhostty:
            return "This app shows your live Claude Code sessions\nrunning in Ghostty. Install Ghostty, then\nreopen this window."
        case .noClaudeCode:
            return "Once you've run Claude Code at least once,\nyour sessions will appear here."
        case .neither:
            return "This app shows your live Claude Code sessions\nrunning in the Ghostty terminal.\nInstall both to get started."
        }
    }

    private var links: [(label: String, url: URL)] {
        let ghostty = (label: "Install Ghostty", url: URL(string: "https://ghostty.org/download")!)
        let claude  = (label: "Get Claude Code", url: URL(string: "https://docs.claude.com/en/docs/claude-code/setup")!)
        switch state {
        case .ready:        return []
        case .noGhostty:    return [ghostty]
        case .noClaudeCode: return [claude]
        case .neither:      return [ghostty, claude]
        }
    }
}

/// A small pill that opens an install/setup page in the default browser. Matches
/// the header buttons' card+hairline idiom.
private struct InstallLinkButton: View {
    let label: String
    let url: URL
    @State private var hovering = false

    var body: some View {
        Button {
            NSWorkspace.shared.open(url)
        } label: {
            HStack(spacing: 5) {
                Text(label)
                Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold))
            }
            .font(Theme.text(11, .medium))
            .foregroundStyle(hovering ? Theme.textPrimary : Theme.textSecondary)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(Capsule().fill(hovering ? Theme.cardRaised : Theme.card))
            .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
