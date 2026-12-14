import ChemCore
import RealityKit
import SwiftUI

enum ReagentBottleModel {
    struct Mesh {
        let positions: [SIMD3<Float>]
        let normals: [SIMD3<Float>]
        let uv: [SIMD2<Float>]
        let triangles: [UInt32]
    }

    static func surface(_ profile: [SIMD2<Float>], segments: Int) -> Mesh {
        precondition(profile.count >= 2 && segments >= 3)
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uv: [SIMD2<Float>] = []
        var triangles: [UInt32] = []

        for (ring, point) in profile.enumerated() {
            let lower = profile[max(0, ring - 1)]
            let upper = profile[min(ring + 1, profile.count - 1)]
            let tangent = simd_normalize(upper - lower)
            for step in 0...segments {
                let u = Float(step) / Float(segments)
                let angle = (u * 2 - 1) * .pi
                let x = sin(angle), z = cos(angle)
                positions.append([point.x * x, point.y, point.x * z])
                normals.append([tangent.y * x, -tangent.x, tangent.y * z])
                uv.append([u, (point.y - profile[0].y) / (profile[profile.count - 1].y - profile[0].y)])
                if ring + 1 < profile.count && step < segments {
                    let a = UInt32(ring * (segments + 1) + step)
                    let b = a + UInt32(segments + 1)
                    triangles += [a, a + 1, b, a + 1, b + 1, b]
                }
            }
        }
        return Mesh(positions: positions, normals: normals, uv: uv, triangles: triangles)
    }

    static func make(imageName: String, reagent: Reagent) async throws -> Entity {
        let amber = ["CabinetBottleAmber", "CabinetBottleMethylOrange", "CabinetBottleAceticAcid"].contains(imageName)
        let wideCap = ["CabinetBottleSodiumHydroxide", "CabinetBottleSodiumAcetate"].contains(imageName)
        let radius: Float = wideCap ? 0.43 : 0.38
        let cap: Float = wideCap ? 0.34 : 0.19
        let capColor: SIMD3<Double> = switch imageName {
        case "CabinetBottleMethylOrange": [0.11, 0.55, 0.65]
        case "CabinetBottleAceticAcid": [0.85, 0.74, 0.54]
        case "CabinetBottleOxalate", "CabinetBottlePhenolphthalein": [0.88, 0.89, 0.82]
        case "CabinetBottleGeneral": [0.30, 0.44, 0.47]
        default: [0.12, 0.23, 0.68]
        }
        let tint: SIMD3<Double> = amber ? [0.34, 0.14, 0.057] :
            imageName == "CabinetBottleGeneral" ? [0.68, 0.79, 0.77] : [0.91, 0.89, 0.83]

        let root = Entity()
        root.addChild(try part("몸체", profile: [
            [0.001, -0.70], [radius * 0.85, -0.70], [radius * 0.98, -0.65], [radius, -0.56],
            [radius, 0.19], [radius * 0.98, 0.26], [radius * 0.89, 0.34],
            [cap * 0.93, 0.48], [cap * 0.93, 0.58], [0.001, 0.58]
        ], material: material(tint, roughness: amber ? 0.22 : 0.48)))

        root.addChild(try part("뚜껑", profile: [
            [0.001, 0.51], [cap, 0.51], [cap * 1.04, 0.53], [cap, 0.56], [cap, 0.72],
            [cap * 0.95, 0.75], [0.001, 0.75]
        ], material: material(capColor, roughness: 0.34)))
        let ridge = MeshResource.generateBox(size: [0.012, 0.13, 0.012], cornerRadius: 0.004)
        let ridgeMaterial = material(capColor * 1.18, roughness: 0.44)
        for index in 0..<32 {
            let angle = Float(index) * 2 * .pi / 32
            let grip = ModelEntity(mesh: ridge, materials: [ridgeMaterial])
            grip.position = [cap * sin(angle), 0.635, cap * cos(angle)]
            root.addChild(grip)
        }

        let artwork = ImageRenderer(content: label(reagent, imageName: imageName))
        artwork.scale = 2
        var paper = material([0.96, 0.94, 0.87], roughness: 0.76)
        if let image = artwork.cgImage,
           let texture = try? await TextureResource(image: image, options: .init(semantic: .color)) {
            paper.baseColor = .init(tint: .white, texture: .init(texture))
        }
        root.addChild(try part("감싸는 라벨", profile: [[radius + 0.002, -0.49], [radius + 0.002, 0.04]], material: paper))
        return root
    }

    private static func part(_ name: String, profile: [SIMD2<Float>], material: PhysicallyBasedMaterial) throws -> ModelEntity {
        let mesh = surface(profile, segments: 64)
        var descriptor = MeshDescriptor(name: name)
        descriptor.positions = MeshBuffer(mesh.positions)
        descriptor.normals = MeshBuffer(mesh.normals)
        descriptor.textureCoordinates = MeshBuffer(mesh.uv)
        descriptor.primitives = .triangles(mesh.triangles)
        return ModelEntity(mesh: try MeshResource.generate(from: [descriptor]), materials: [material])
    }

    private static func material(_ color: SIMD3<Double>, roughness: Float) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: benchColor(IndicatorColor(red: color.x, green: color.y, blue: color.z)))
        material.roughness = .init(floatLiteral: roughness)
        return material
    }

    private static func label(_ reagent: Reagent, imageName: String) -> some View {
        let stripe: Color = switch imageName {
        case "CabinetBottleMethylOrange": .blue
        case "CabinetBottlePhenolphthalein": Color(red: 0.44, green: 0.60, blue: 0.10)
        case "CabinetBottleGeneral": Color(red: 0.36, green: 0.49, blue: 0.48)
        default: Color(red: 0.12, green: 0.44, blue: 0.26)
        }
        return VStack(spacing: 0) {
            stripe.frame(height: DS.Space.s3)
            HStack(spacing: 0) {
                Text("시약 도감").frame(width: 140)
                VStack(spacing: DS.Space.s1) {
                    Text(reagent.nameKo).dsFont(DS.TypeScale.h4, scales: false)
                    if let formula = reagent.displayFormula {
                        Text(formula).dsFont(DS.TypeScale.body, scales: false)
                    }
                }
                .frame(width: 230)
                Text(reagent.cas.map { "CAS \($0)" } ?? "LabSimulator").frame(width: 140)
            }
            .font(.system(size: 12))
            .foregroundStyle(DS.Palette.neutral900)
            .frame(maxHeight: .infinity)
        }
        .frame(width: 510, height: 116)
        .background(Color(red: 0.96, green: 0.94, blue: 0.87))
    }
}
