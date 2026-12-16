import SwiftUI

struct SetupStage {
    let title: String
    let detail: String
    var skipped = false
}

/// The first-run window and the SwiftMesh sheet share a fixed progress column
/// and action bar. Only the current step's fields scroll.
struct SetupPanel<Sidebar: View, Content: View, Actions: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    let stages: [SetupStage]
    let current: Int
    let error: String?
    @ViewBuilder var sidebar: Sidebar
    @ViewBuilder var content: Content
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 10) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 48, height: 48)
                        .accessibilityHidden(true)
                    Text(title).font(.title.weight(.bold))
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(stages.indices, id: \.self) { index in
                        progressRow(index)
                        if index + 1 < stages.count {
                            Rectangle()
                                .fill(.separator)
                                .frame(width: 1, height: 18)
                                .padding(.leading, 12)
                                .padding(.vertical, 5)
                                .accessibilityHidden(true)
                        }
                    }
                }
                Spacer(minLength: 0)
                if ScreenshotDemo.isEnabled {
                    Label("Demo · Sample data", systemImage: "play.circle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                sidebar
            }
            .padding(28)
            .frame(width: 244)
            .background(.thinMaterial)
            Divider()
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) { content }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 36)
                        .padding(.vertical, 32)
                }
                .id(current)
                VStack(alignment: .leading, spacing: 14) {
                    if let error {
                        Label(error, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Divider()
                    HStack(spacing: 10) { actions }
                        .controlSize(.large)
                        .buttonStyle(.glass)
                }
                .padding(.horizontal, 36)
                .padding(.bottom, 26)
            }
        }
        .frame(maxWidth: 860, maxHeight: 540)
        .clipShape(.rect(cornerRadius: 20))
        .consoleSurface()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: current)
    }

    private func progressRow(_ index: Int) -> some View {
        let item = stages[index]
        let selected = current == index
        let done = index < current
        let symbol = done ? (item.skipped ? "minus.circle" : "checkmark.circle.fill")
            : "\(index + 1).circle\(selected ? ".fill" : "")"
        return HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.title2.weight(.medium))
                .foregroundStyle(selected ? Color.accentColor : done && !item.skipped ? .green : .secondary)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.headline)
                Text(item.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(index + 1) of \(stages.count), \(item.title), \(item.detail)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct SetupGuideRow: View {
    let number: Int
    let text: LocalizedStringKey

    init(_ number: Int, _ text: LocalizedStringKey) {
        self.number = number
        self.text = text
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number)")
                .font(.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Each group starts with a user action. Finishing setup hands off to Web
/// Interface, which owns the live tunnel status.
enum CloudflareSetupStage: Int {
    case token, domains
    case address, tunnel, routing, dns, save

    var isCheckingAccess: Bool { self == .token || self == .domains }

    var steps: [Self] {
        isCheckingAccess ? [.token, .domains] : [.address, .tunnel, .routing, .dns, .save]
    }

    var title: String {
        switch self {
        case .token: "Verify API token"
        case .domains: "Load available domains"
        case .address: "Check address availability"
        case .tunnel: "Find or create the tunnel"
        case .routing: "Route requests to this Mac"
        case .dns: "Configure the DNS record"
        case .save: "Save SwiftBot settings"
        }
    }

    var symbol: String {
        switch self {
        case .token: "key.fill"
        case .domains: "globe"
        case .address: "magnifyingglass"
        case .tunnel: "cloud.fill"
        case .routing: "arrow.triangle.branch"
        case .dns: "network"
        case .save: "internaldrive.fill"
        }
    }

    static func next(for event: InternetAccessSetupEvent) -> Self? {
        switch event {
        case .creatingTunnel: .tunnel
        case .tunnelCreated, .tunnelDetected: .routing
        case .creatingTunnelDNSRecord: .dns
        case .tunnelDNSRecordCreated: .save
        default: nil
        }
    }
}

struct CloudflareSetupProgress: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let stage: CloudflareSetupStage
    let hostname: String?

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: stage.symbol)
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: stage)
                .frame(width: 58, height: 58)
                .background(Color.accentColor.opacity(0.10), in: .circle)
                .accessibilityHidden(true)
            ConsolePageHeader(
                title: stage.isCheckingAccess ? "Checking Cloudflare access" : "Setting up Cloudflare",
                subtitle: hostname ?? "Checking the token and domains without making changes."
            )
        }
        VStack(alignment: .leading, spacing: 0) {
            ForEach(stage.steps, id: \.self) { item in
                let current = stage == item
                let complete = item.rawValue < stage.rawValue
                HStack(spacing: 12) {
                    Image(systemName: complete ? "checkmark.circle.fill" : current ? "circle.inset.filled" : "circle")
                        .font(.title3)
                        .foregroundStyle(complete ? Color.green : current ? Color.accentColor : Color.secondary.opacity(0.5))
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .frame(width: 22)
                    Text(item.title)
                        .fontWeight(current ? .semibold : .regular)
                        .foregroundStyle(current ? .primary : .secondary)
                    Spacer()
                    if current {
                        Text("In progress").font(.callout).foregroundStyle(Color.accentColor)
                    }
                }
                .padding(.vertical, 10)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.title)
                .accessibilityValue(complete ? "Complete" : current ? "In progress" : "Pending")
                if item != stage.steps.last { Divider().padding(.leading, 34) }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: stage)
        .onChange(of: stage, initial: true) { _, next in
            AccessibilityNotification.Announcement(next.title).post()
        }
    }
}
