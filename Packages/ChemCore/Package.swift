// swift-tools-version: 6.2
// ChemCore — 창의화학실험 계산 엔진. UI 의존성 없는 순수 Swift 패키지입니다.

import PackageDescription

let package = Package(
    name: "ChemCore",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "ChemCore", targets: ["ChemCore"]),
    ],
    targets: [
        .target(name: "ChemCore"),
        .testTarget(name: "ChemCoreTests", dependencies: ["ChemCore"]),
    ]
)
