import SwiftUI
import UIKit
import SkiCore

/// Full-screen "on the mountain" mode: big next-step card, map following you, checklist of steps.
struct FollowView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: FollowSession
    @State private var showSteps = false
    @State private var confirmEnd = false
    @State private var followUser = true
    @State private var focus: FocusRequest?

    init(request: FollowRequest) {
        // Settings live in the environment, so they're applied in .task.
        _session = State(initialValue: FollowSession(request: request, notifySteps: false))
        _focus = State(initialValue: Self.routeFocus(request.steps))
    }

    private static func routeFocus(_ steps: [RouteStep]) -> FocusRequest? {
        BoundingBox(covering: steps.flatMap(\.geometry)).map { FocusRequest(bounds: $0) }
    }

    var body: some View {
        ZStack(alignment: .top) {
            SkiMapView(network: model.network, styleURL: model.settings.styleURL, overlay: mapOverlay)
                .ignoresSafeArea()

            VStack(spacing: 10) {
                NextStepCard(session: session)
                if session.state.isOffRoute {
                    Label("You seem to be off the route. Head back to the highlighted line or tap Next if you're on track.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.orange.gradient, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                }
                if model.location.authorizationDenied {
                    Label("Location access is off, so steps won't tick off automatically. Use Next, or enable location in Settings.",
                          systemImage: "location.slash")
                        .font(.footnote)
                        .padding(10)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                }
                Spacer()
                controls
            }
            .padding(12)
        }
        .sensoryFeedback(.impact(weight: .heavy), trigger: session.stepChangeCount)
        .sheet(isPresented: $showSteps) {
            NavigationStack {
                StepList(steps: session.steps, currentIndex: session.state.isFinished ? session.steps.count : session.state.currentStepIndex)
                    .navigationTitle(session.request.name)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showSteps = false } } }
            }
            .presentationDetents([.medium, .large])
        }
        .confirmationDialog("End this route?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End route", role: .destructive) { dismiss() }
        }
        .task {
            session.notifySteps = model.settings.notifyStepChanges
            if model.settings.notifyStepChanges { await FollowSession.requestNotificationPermission() }
            UIApplication.shared.isIdleTimerDisabled = model.settings.keepScreenAwake
            let session = session
            model.location.start(background: model.settings.followInBackground) { location in
                session.handle(location)
            }
        }
        .onDisappear {
            model.location.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            session.isAppActive = phase == .active
        }
    }

    private var mapOverlay: MapOverlay {
        MapOverlay(
            routeCoordinates: session.steps.flatMap(\.geometry),
            highlightCoordinates: session.state.isFinished ? [] : (session.current?.geometry ?? []),
            followUser: followUser,
            focus: focus
        )
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button { session.previousStep() } label: {
                Image(systemName: "chevron.backward").frame(width: 44, height: 44)
            }
            .accessibilityLabel("Previous step")
            .disabled(session.state.currentStepIndex == 0 && !session.state.isFinished)

            Button { showSteps = true } label: {
                Label("Steps", systemImage: "list.number").frame(maxWidth: .infinity, minHeight: 44)
            }

            Button {
                followUser.toggle()
                if !followUser { focus = Self.routeFocus(session.steps) }
            } label: {
                Image(systemName: followUser ? "location.north.line.fill" : "location.north.line")
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel(followUser ? "Stop following my position" : "Follow my position")

            Button { session.nextStep() } label: {
                Label("Next", systemImage: "chevron.forward").frame(minWidth: 70, minHeight: 44)
            }
            .disabled(session.state.isFinished)

            Button(role: .destructive) { confirmEnd = true } label: {
                Image(systemName: "xmark").frame(width: 44, height: 44)
            }
            .accessibilityLabel("End route")
        }
        .buttonStyle(.bordered)
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct NextStepCard: View {
    let session: FollowSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if session.state.isFinished {
                HStack(spacing: 12) {
                    Image(systemName: "flag.checkered").font(.largeTitle)
                    VStack(alignment: .leading) {
                        Text("Route complete").font(.title2.bold())
                        Text(session.request.name).foregroundStyle(.secondary)
                    }
                }
            } else if let step = session.current {
                HStack(alignment: .top, spacing: 12) {
                    StepIcon(kind: step.kind, difficulty: step.difficulty, size: 52)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(step.instruction)
                            .font(.title3.bold())
                            .fixedSize(horizontal: false, vertical: true)
                        Text(step.detail).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                ProgressView(value: session.state.progressInStep)
                    .tint(Color(uiColor: PisteColors.route))
                HStack {
                    Text("Step \(step.id + 1) of \(session.steps.count)")
                    Spacer()
                    Text("\(RouteFormatting.duration(session.state.remainingSeconds)) left")
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                if let next = session.next {
                    Divider()
                    Label("Then: \(next.instruction)", systemImage: next.kind.symbol)
                        .font(.subheadline)
                        .lineLimit(2)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
