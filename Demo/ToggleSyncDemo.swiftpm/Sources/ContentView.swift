import SwiftUI
import ToggleSync

struct ContentView: View {
    @Environment(DemoModel.self) private var model
    @State private var showsChaos = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    RequestCounts()
                }
                Section("Feed") {
                    ForEach(model.posts) { post in
                        NavigationLink(value: post) {
                            PostRow(post: post, state: model.likes[post.id])
                        }
                    }
                }
            }
            .navigationTitle("ToggleSync")
            .navigationDestination(for: Post.self) { post in
                PostDetail(post: post, state: model.likes[post.id])
            }
            .refreshable { await model.refresh() }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Network", systemImage: "wifi.exclamationmark") { showsChaos = true }
                }
            }
            .sheet(isPresented: $showsChaos) {
                ChaosPanel()
                    .presentationDetents([.medium, .large])
            }
            .overlay(alignment: .bottom) {
                if let message = model.message {
                    Text(message)
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(.thinMaterial, in: Capsule())
                        .padding(.bottom, 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(duration: 0.3), value: model.message)
        }
    }
}

/// How many requests each side has sent. The naive heart sends one per tap.
struct RequestCounts: View {
    @Environment(DemoModel.self) private var model

    var body: some View {
        HStack {
            if model.showsNaive {
                Label("Naive: \(model.serverState.naiveRequests)", systemImage: "arrow.up.circle")
                    .foregroundStyle(.secondary)
                Spacer()
            }
            Label("ToggleSync: \(model.serverState.requests)", systemImage: "arrow.up.circle.fill")
                .foregroundStyle(.pink)
            if !model.showsNaive { Spacer() }
            if model.isRefreshing {
                ProgressView().padding(.leading, 8)
            }
        }
        .font(.subheadline.monospacedDigit())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Requests sent")
    }
}

struct PostRow: View {
    @Environment(DemoModel.self) private var model
    let post: Post
    let state: ToggleState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(post.title).font(.headline)
                Text(post.author).font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(alignment: .top) {
                if model.showsNaive {
                    HeartColumn(
                        title: "Naive",
                        isOn: model.naive[post.id]?.liked ?? false,
                        count: model.naive[post.id]?.likes,
                        serverIsOn: model.serverState.naiveLiked[post.id] ?? false,
                        tint: .gray,
                        isPending: model.naiveInFlight[post.id, default: 0] > 0
                    ) { model.toggleNaive(post.id) }
                    Spacer()
                }
                HeartColumn(
                    title: "ToggleSync",
                    isOn: state.isOn,
                    count: state.count,
                    serverIsOn: model.serverState.liked[post.id] ?? false,
                    tint: .pink,
                    isDimmed: state.isUncertain,
                    isPending: state.isPending
                ) { model.likes.toggle(post.id) }
                .accessibilityValue(state.accessibilityValue)
                if !model.showsNaive { Spacer() }
            }
        }
        .padding(.vertical, 4)
    }
}

/// A heart, its count, and what the server really holds underneath.
struct HeartColumn: View {
    let title: String
    let isOn: Bool
    let count: Int?
    let serverIsOn: Bool
    let tint: Color
    var isDimmed = false
    var isPending = false
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Button(action: action) {
                HStack(spacing: 6) {
                    Image(systemName: isOn ? "heart.fill" : "heart")
                        .contentTransition(.symbolEffect(.replace))
                    Text(count.map(String.init) ?? "–").monospacedDigit()
                }
                .font(.title3)
                .foregroundStyle(isOn ? tint : .primary)
                .opacity(isDimmed ? 0.4 : 1)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(title) like")
            HStack(spacing: 4) {
                Text("server: \(serverIsOn ? "♥" : "♡")")
                if isOn != serverIsOn && !isPending && !isDimmed {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .font(.caption2.monospaced())
            .foregroundStyle(.secondary)
        }
        .frame(minWidth: 110, alignment: .leading)
    }
}

struct PostDetail: View {
    @Environment(DemoModel.self) private var model
    let post: Post
    let state: ToggleState

    var body: some View {
        VStack(spacing: 24) {
            Text(post.title).font(.largeTitle.bold()).multilineTextAlignment(.center)
            Text("by \(post.author)").foregroundStyle(.secondary)
            Button { model.likes.toggle(post.id) } label: {
                Label("\(state.count ?? 0)", systemImage: state.isOn ? "heart.fill" : "heart")
                    .font(.system(size: 44))
                    .foregroundStyle(state.isOn ? .pink : .primary)
                    .opacity(state.isUncertain ? 0.4 : 1)
            }
            .accessibilityValue(state.accessibilityValue)
            Text("Same store as the feed: like here, go back, and the feed already shows it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding()
    }
}

struct ChaosPanel: View {
    @Environment(DemoModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section("Network") {
                    slider("Latency", value: $model.chaos.latency, in: 0...3, unit: "s")
                    slider("Jitter (reorders replies)", value: $model.chaos.jitter, in: 0...2, unit: "s")
                    slider("Feed refresh delay", value: $model.chaos.feedDelay, in: 0...5, unit: "s")
                }
                Section("Faults") {
                    slider("Failure rate", value: $model.chaos.failureRate, in: 0...1, unit: "%")
                    slider("Timeout rate", value: $model.chaos.timeoutRate, in: 0...1, unit: "%")
                }
                Section {
                    Toggle("Show the naive heart", isOn: $model.showsNaive)
                } footer: {
                    Text(
                        "The naive heart flips locally, calls a flip endpoint, and shows whatever each reply says. "
                            + "Tap both hearts quickly with jitter on, then compare them with the server."
                    )
                }
            }
            .navigationTitle("Network chaos")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, unit: String) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Text(title)
                Spacer()
                Text(unit == "%" ? "\(Int(value.wrappedValue * 100))%" : String(format: "%.1f s", value.wrappedValue))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
        }
    }
}
