import RealityKit
import SwiftUI

struct ReagentInspection: View {
    let reagent: Reagent
    let entry: Int?
    private static let experiments = (try? CatalogLoader.experiments().experiments) ?? []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.s3) {
                VStack(alignment: .leading, spacing: DS.Space.s1) {
                    Text(entry.map { "시약 도감  /  No. \($0.formatted(.number.precision(.integerLength(2))))" }
                         ?? "시약 도감")
                        .dsFont(DS.TypeScale.caption)
                        .foregroundStyle(DS.Palette.accent700)
                    Text(reagent.nameKo)
                        .dsFont(DS.TypeScale.h2)
                        .accessibilityAddTraits(.isHeader)
                    if let formula = reagent.displayFormula {
                        Text(formula).dsFont(DS.TypeScale.h5)
                    }
                }
                ReagentBottlePreview(reagent: reagent)
                if let cas = reagent.cas {
                    Text("CAS \(cas)").dsFont(DS.TypeScale.body)
                }
                let experimentNames = Self.experiments.filter { experiment in
                    reagent.usages.contains { $0.week == experiment.week }
                }.map(\.title)
                if !experimentNames.isEmpty {
                    Label(experimentNames.joined(separator: " · "), image: "book-open")
                        .dsFont(DS.TypeScale.caption)
                }
                if reagent.requiresConfirmation {
                    Text("확인 필요").dsFont(DS.TypeScale.caption)
                        .foregroundStyle(DS.Palette.accent800)
                        .padding(DS.Space.s1)
                        .background(DS.Palette.accent100, in: RoundedRectangle(cornerRadius: DS.Radius.md))
                }
                NavigationLink {
                    ReagentDetail(reagent: reagent, entry: entry)
                } label: {
                    Label("자세히", image: "book-open")
                        .dsFont(DS.TypeScale.button)
                        .frame(maxWidth: .infinity, minHeight: DS.Layout.minimumTarget)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("reagent-inspection-detail")
            }
            .frame(maxWidth: DS.Layout.cabinetColumn * 5, alignment: .leading)
            .padding(DS.Space.s3)
            .frame(maxWidth: .infinity)
        }
        .background(DS.Palette.bg)
        .navigationTitle("시약 살펴보기")
        .accessibilityIdentifier("reagent-inspection")
    }

}

struct ReagentBottlePreview: View {
    let reagent: Reagent
    @State private var bottle: Entity?
    @State private var modelFailed = false
    @State private var angle = 0.0
    @GestureState private var dragAngle = 0.0

    private var imageName: String { ReagentList.bottleImageName(for: reagent) }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s2) {
            viewer
            if bottle != nil {
                HStack(spacing: DS.Space.s2) {
                    rotationButton("왼쪽으로 회전", icon: "rotate-ccw-square", delta: -45)
                    rotationButton("오른쪽으로 회전", icon: "rotate-cw-square", delta: 45)
                    Button { angle = 0 } label: {
                        Label("정면", image: "scan").labelStyle(.iconOnly)
                            .frame(minWidth: DS.Layout.minimumTarget, minHeight: DS.Layout.minimumTarget)
                    }
                    .accessibilityLabel("정면으로 돌리기")
                }
                .buttonStyle(.bordered)
                Text("병을 좌우로 드래그하거나 회전 버튼을 사용하세요.")
                    .dsFont(DS.TypeScale.caption)
                    .foregroundStyle(DS.Palette.textLabel)
            }
            if modelFailed {
                Text("3D 미리보기를 열지 못해 용기 그림을 표시합니다.")
                    .dsFont(DS.TypeScale.caption)
                    .foregroundStyle(DS.Palette.textLabel)
            }
        }
    }

    private var viewer: some View {
        RealityView { content in
            content.camera = .virtual
            do {
                let model = try await ReagentBottleModel.make(imageName: imageName, reagent: reagent)
                guard !Task.isCancelled else { return }
                content.add(model)
                content.cameraTarget = model
                for (position, strength) in [
                    (SIMD3<Float>(-2, 3, 4), Float(1450)), (SIMD3<Float>(2, 1, -3), Float(950))
                ] {
                    let light = DirectionalLight()
                    light.light.intensity = strength
                    light.look(at: .zero, from: position, relativeTo: nil)
                    content.add(light)
                }
                bottle = model
            } catch {
                guard !Task.isCancelled else { return }
                modelFailed = true
            }
        } update: { _ in
            bottle?.orientation = simd_quatf(angle: Float((angle + dragAngle) * .pi / 180), axis: [0, 1, 0])
        }
        .frame(height: DS.Layout.cabinetImage * 2)
        .frame(maxWidth: .infinity)
        .background {
            RadialGradient(colors: [DS.Palette.neutral300, DS.Palette.surface],
                           center: .center, startRadius: 0, endRadius: DS.Layout.cabinetImage * 2)
        }
        .overlay {
            if bottle == nil {
                Image(imageName).resizable().scaledToFit()
                    .opacity(modelFailed ? 1 : 0.4)
                if !modelFailed { ProgressView("시약병 준비 중") }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.lg))
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 12)
            .updating($dragAngle) { gesture, state, _ in
                if abs(gesture.translation.width) > abs(gesture.translation.height) {
                    state = Double(gesture.translation.width) * 1.3
                }
            }
            .onEnded { gesture in
                if abs(gesture.translation.width) > abs(gesture.translation.height) {
                    angle = (angle + Double(gesture.translation.width) * 1.3).truncatingRemainder(dividingBy: 360)
                }
            }, isEnabled: bottle != nil)
        .accessibilityHidden(true)
    }

    private func rotationButton(_ title: String, icon: String, delta: Double) -> some View {
        Button {
            // The user controls the angle directly, including when Reduce Motion is enabled.
            angle = (angle + delta).truncatingRemainder(dividingBy: 360)
        } label: {
            Label(title, image: icon).labelStyle(.iconOnly)
                .frame(minWidth: DS.Layout.minimumTarget, minHeight: DS.Layout.minimumTarget)
        }
        .accessibilityLabel(title)
    }
}
